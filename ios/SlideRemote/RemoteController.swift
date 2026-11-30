import Foundation
import SwiftUI
import UIKit

@MainActor
final class RemoteController: ObservableObject {
    enum Status: Equatable {
        case disconnected
        case connecting
        case connected
        case reconnecting
        case failed(String)
    }

    // Connexion (mémorisée)
    @Published var host: String { didSet { UserDefaults.standard.set(host, forKey: "host") } }
    @Published var port: Int { didSet { UserDefaults.standard.set(port, forKey: "port") } }
    @Published var pin: String { didSet { UserDefaults.standard.set(pin, forKey: "pin") } }

    // État
    @Published var status: Status = .disconnected
    @Published var showRemote = false
    @Published private(set) var powerpointRunning = false
    @Published private(set) var presentation: PresentationState?
    @Published private(set) var slides: [SlideInfo] = []
    @Published private(set) var images: [Int: UIImage] = [:]
    @Published var transientError: String?

    // Chronomètre
    @Published var timerStart: Date?

    // Recherche réseau
    @Published private(set) var isScanning = false
    @Published private(set) var foundServers: [FoundServer] = []
    @Published private(set) var scanMessage: String?

    let notes: NotesStore
    private var pollTask: Task<Void, Never>?
    private var loadingImages = Set<Int>()
    private var lastSignature: String?
    private var slidesLoading = false
    private var commandInFlight = 0

    static let imageWidth = 960

    init(notes: NotesStore) {
        self.notes = notes
        let defaults = UserDefaults.standard
        host = defaults.string(forKey: "host") ?? ""
        let savedPort = defaults.integer(forKey: "port")
        port = savedPort > 0 ? savedPort : 8765
        pin = defaults.string(forKey: "pin") ?? ""
    }

    var client: APIClient { APIClient(host: host, port: port, pin: pin) }

    var presentationName: String? { presentation?.name }

    // MARK: - Connexion

    func connect() async {
        guard !host.trimmingCharacters(in: .whitespaces).isEmpty else {
            status = .failed("Saisissez l'adresse IP du PC.")
            return
        }
        status = .connecting
        do {
            _ = try await client.info()
            let state = try await client.state()
            lastSignature = nil
            apply(state)
            status = .connected
            showRemote = true
            Haptics.success()
            startPolling()
        } catch {
            status = .failed(Self.describe(error))
            Haptics.error()
        }
    }

    /// Lien du QR code affiché par l'app PC : slideremote://connect?host=…&port=…&pin=…
    func handle(url: URL) {
        guard url.scheme?.lowercased() == "slideremote",
              let comps = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return }
        let items = comps.queryItems ?? []
        func value(_ name: String) -> String? { items.first { $0.name == name }?.value }
        guard let newHost = value("host"), !newHost.isEmpty else { return }
        if showRemote { disconnect() }
        host = newHost
        if let p = value("port"), let portNumber = Int(p) { port = portNumber }
        if let newPin = value("pin") { pin = newPin }
        Task { await connect() }
    }

    func disconnect() {
        pollTask?.cancel()
        pollTask = nil
        notes.saveNow()
        status = .disconnected
        showRemote = false
        presentation = nil
        powerpointRunning = false
        slides = []
        images = [:]
        lastSignature = nil
        timerStart = nil
    }

    func pause() {
        pollTask?.cancel()
        pollTask = nil
        notes.saveNow()
    }

    func resume() {
        guard showRemote, pollTask == nil else { return }
        startPolling()
    }

    private func startPolling() {
        pollTask?.cancel()
        pollTask = Task { [weak self] in
            var failures = 0
            while !Task.isCancelled {
                guard let self else { return }
                if self.commandInFlight == 0 {
                    do {
                        let state = try await self.client.state()
                        if Task.isCancelled { return }
                        self.apply(state)
                        failures = 0
                        if self.status != .connected { self.status = .connected }
                    } catch {
                        if Task.isCancelled { return }
                        failures += 1
                        if failures >= 3 { self.status = .reconnecting }
                    }
                }
                try? await Task.sleep(nanoseconds: 700_000_000)
            }
        }
    }

    private func apply(_ state: ServerState) {
        powerpointRunning = state.powerpoint
        let wasInShow = presentation?.inShow ?? false
        if state.presentation != presentation {
            presentation = state.presentation
        }
        guard let p = state.presentation else {
            lastSignature = nil
            return
        }
        if p.inShow && !wasInShow && timerStart == nil {
            timerStart = Date()
        }
        if p.signature != lastSignature {
            lastSignature = p.signature
            Task { await self.loadSlides() }
        }
        prefetchImages(around: p.current)
    }

    // MARK: - Diapositives

    func loadSlides(clearImages: Bool = false) async {
        guard !slidesLoading else { return }
        slidesLoading = true
        defer { slidesLoading = false }
        do {
            let response = try await client.slides()
            if clearImages { images = [:] }
            slides = response.slides
            notes.updateSlides(response.slides, presentation: response.presentation)
            if let p = presentation { prefetchImages(around: p.current) }
        } catch {
            transientError = Self.describe(error)
        }
    }

    func refreshAll() async {
        do {
            let state = try await client.command("refresh")
            images = [:]
            lastSignature = state.presentation?.signature
            apply(state)
            await loadSlides(clearImages: true)
        } catch {
            transientError = Self.describe(error)
        }
    }

    func slide(at index: Int) -> SlideInfo? {
        slides.first { $0.index == index }
    }

    var currentSlide: SlideInfo? {
        guard let p = presentation else { return nil }
        if let id = p.currentId, let s = slides.first(where: { $0.id == id }) { return s }
        return slide(at: p.current)
    }

    /// Prochaine diapositive visible (les diapos masquées sont sautées pendant le diaporama).
    var nextSlide: SlideInfo? {
        guard let p = presentation else { return nil }
        return slides.first { $0.index > p.current && !$0.hidden }
    }

    private func prefetchImages(around index: Int) {
        var targets: [SlideInfo] = []
        if let s = currentSlide { targets.append(s) }
        if let n = nextSlide { targets.append(n) }
        if let prev = slides.last(where: { $0.index < index && !$0.hidden }) { targets.append(prev) }
        targets.forEach(loadImage)
    }

    func loadImage(for slide: SlideInfo) {
        guard images[slide.id] == nil, !loadingImages.contains(slide.id), status != .disconnected else { return }
        loadingImages.insert(slide.id)
        let client = self.client
        Task {
            defer { self.loadingImages.remove(slide.id) }
            if let image = try? await client.image(slideId: slide.id, width: Self.imageWidth) {
                self.images[slide.id] = image
            }
        }
    }

    // MARK: - Commandes

    func send(_ action: String, slide: Int? = nil) {
        switch action {
        case "next", "prev": Haptics.tap()
        default: Haptics.medium()
        }
        commandInFlight += 1
        let client = self.client
        Task {
            defer { self.commandInFlight -= 1 }
            do {
                let state = try await client.command(action, slide: slide)
                self.apply(state)
                if action == "start", self.timerStart == nil { self.timerStart = Date() }
            } catch {
                self.transientError = Self.describe(error)
                Haptics.error()
            }
        }
    }

    func resetTimer() {
        timerStart = Date()
        Haptics.medium()
    }

    // MARK: - Recherche réseau

    func scanNetwork() async {
        guard !isScanning else { return }
        isScanning = true
        scanMessage = nil
        foundServers = []
        let results = await NetworkScanner.scan(port: port)
        foundServers = results
        isScanning = false
        if results.isEmpty {
            scanMessage = NetworkScanner.localIPv4() == nil
                ? "L'iPhone n'est pas connecté à un réseau Wi-Fi."
                : "Aucun PC trouvé. Vérifiez que le serveur tourne, que vous êtes sur le même Wi-Fi et autorisez « Réseau local » pour l'app (Réglages > Confidentialité)."
        } else if results.count == 1 {
            host = results[0].host
            scanMessage = "PC trouvé : \(results[0].name)"
        }
    }

    // MARK: - Utilitaires

    static func describe(_ error: Error) -> String {
        if let api = error as? APIError { return api.localizedDescription }
        let ns = error as NSError
        if ns.domain == NSURLErrorDomain {
            switch ns.code {
            case NSURLErrorTimedOut: return "Le PC ne répond pas (délai dépassé)."
            case NSURLErrorCannotConnectToHost, NSURLErrorCannotFindHost:
                return "Impossible de joindre le PC. Le serveur est-il lancé ?"
            case NSURLErrorNotConnectedToInternet, NSURLErrorNetworkConnectionLost:
                return "Connexion réseau perdue."
            default: break
            }
        }
        return error.localizedDescription
    }
}

@MainActor
enum Haptics {
    static func tap() { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
    static func medium() { UIImpactFeedbackGenerator(style: .medium).impactOccurred() }
    static func success() { UINotificationFeedbackGenerator().notificationOccurred(.success) }
    static func error() { UINotificationFeedbackGenerator().notificationOccurred(.error) }
}
