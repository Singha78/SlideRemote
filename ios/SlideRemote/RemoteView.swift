import SwiftUI
import UIKit

struct RemoteView: View {
    @EnvironmentObject private var controller: RemoteController
    @EnvironmentObject private var notes: NotesStore
    @AppStorage("notesFontSize") private var fontSize: Double = 22

    @State private var editingSlide: SlideInfo?
    @State private var showGrid = false
    @State private var showNotesEditor = false
    @State private var confirmDisconnect = false
    @State private var confirmEndShow = false

    var body: some View {
        ZStack(alignment: .top) {
            Color.black.ignoresSafeArea()

            VStack(spacing: 12) {
                header
                content
            }
            .padding(.horizontal, 16)
            .padding(.top, 6)
            .padding(.bottom, 10)

            if let message = controller.transientError {
                Text(message)
                    .font(.callout.weight(.medium))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(Capsule().fill(Color.red.opacity(0.9)))
                    .padding(.top, 56)
                    .padding(.horizontal, 16)
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .onTapGesture { controller.transientError = nil }
            }
        }
        .animation(.easeInOut(duration: 0.2), value: controller.transientError)
        .preferredColorScheme(.dark)
        .onAppear { UIApplication.shared.isIdleTimerDisabled = true }
        .onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
        .task(id: controller.transientError) {
            guard controller.transientError != nil else { return }
            try? await Task.sleep(nanoseconds: 3_500_000_000)
            if !Task.isCancelled { controller.transientError = nil }
        }
        .sheet(item: $editingSlide) { slide in
            if let name = controller.presentationName {
                NoteEditorSheet(presentation: name, slide: slide)
                    .environmentObject(notes)
                    .environmentObject(controller)
            }
        }
        .sheet(isPresented: $showGrid) {
            SlideGridView()
                .environmentObject(notes)
                .environmentObject(controller)
        }
        .sheet(isPresented: $showNotesEditor) {
            if let name = controller.presentationName {
                NavigationStack {
                    NotesEditorView(presentation: name, showsCloseButton: true)
                }
                .environmentObject(notes)
                .environmentObject(controller)
            }
        }
        .confirmationDialog("Se déconnecter du PC ?", isPresented: $confirmDisconnect, titleVisibility: .visible) {
            Button("Se déconnecter", role: .destructive) { controller.disconnect() }
        }
        .confirmationDialog("Quitter le diaporama ?", isPresented: $confirmEndShow, titleVisibility: .visible) {
            Button("Quitter le diaporama", role: .destructive) { controller.send("end") }
        }
    }

    // MARK: - En-tête

    private var header: some View {
        HStack(spacing: 12) {
            Button {
                confirmDisconnect = true
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.title2)
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(.secondary)
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(controller.presentationName ?? "SlideRemote")
                    .font(.headline)
                    .lineLimit(1)
                HStack(spacing: 6) {
                    Circle().fill(statusColor).frame(width: 8, height: 8)
                    Text(statusText)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Spacer(minLength: 8)

            ElapsedTimerView(start: controller.timerStart)
                .onTapGesture { controller.resetTimer() }

            Menu {
                Button {
                    Task { await controller.refreshAll() }
                } label: {
                    Label("Actualiser les diapos", systemImage: "arrow.clockwise")
                }
                Button {
                    controller.resetTimer()
                } label: {
                    Label("Remettre le chrono à zéro", systemImage: "timer")
                }
                Divider()
                Button(role: .destructive) {
                    controller.disconnect()
                } label: {
                    Label("Se déconnecter", systemImage: "xmark")
                }
            } label: {
                Image(systemName: "ellipsis.circle")
                    .font(.title2)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var statusColor: Color {
        switch controller.status {
        case .connected: return controller.presentation?.inShow == true ? .green : .blue
        case .reconnecting, .connecting: return .orange
        default: return .red
        }
    }

    private var statusText: String {
        switch controller.status {
        case .connected:
            guard let p = controller.presentation else {
                return controller.powerpointRunning ? "Connecté" : "Connecté · PowerPoint fermé"
            }
            switch p.screen {
            case "edit": return "Connecté · mode édition"
            case "black": return "Diaporama · écran noir"
            case "white": return "Diaporama · écran blanc"
            case "done": return "Diaporama · fin"
            default: return "Diaporama en cours"
            }
        case .reconnecting: return "Reconnexion…"
        case .connecting: return "Connexion…"
        case .failed(let message): return message
        case .disconnected: return "Déconnecté"
        }
    }

    // MARK: - Contenu

    @ViewBuilder
    private var content: some View {
        if !controller.powerpointRunning {
            placeholder(icon: "exclamationmark.triangle",
                        title: "PowerPoint n'est pas ouvert",
                        message: "Ouvrez votre présentation dans PowerPoint sur le PC.")
        } else if let p = controller.presentation {
            presenter(p)
        } else {
            placeholder(icon: "doc.richtext",
                        title: "Aucune présentation",
                        message: "Ouvrez un fichier dans PowerPoint sur le PC.")
        }
    }

    private func placeholder(icon: String, title: String, message: String) -> some View {
        VStack(spacing: 14) {
            Spacer()
            Image(systemName: icon).font(.system(size: 48)).foregroundStyle(.secondary)
            Text(title).font(.title3.bold())
            Text(message).multilineTextAlignment(.center).foregroundStyle(.secondary)
            Spacer()
        }
        .frame(maxWidth: .infinity)
    }

    private func presenter(_ p: PresentationState) -> some View {
        VStack(spacing: 12) {
            slidePreview(p)
            nextSlideStrip(p)
            notesPanel(p)
            secondaryBar(p)
            mainControls(p)
        }
    }

    // MARK: Aperçu de la diapo

    private func slidePreview(_ p: PresentationState) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: 14).fill(Color(white: 0.12))
            if let slide = controller.currentSlide, let image = controller.images[slide.id] {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
            } else if p.screen == "done" {
                Text("Fin du diaporama").foregroundStyle(.secondary)
            } else {
                ProgressView()
            }

            if p.screen == "black" || p.screen == "white" {
                Rectangle().fill(p.screen == "black" ? Color.black.opacity(0.75) : Color.white.opacity(0.75))
                Label(p.screen == "black" ? "Écran noir" : "Écran blanc", systemImage: "eye.slash")
                    .font(.headline)
                    .foregroundStyle(p.screen == "black" ? .white : .black)
            }
        }
        .aspectRatio(16.0 / 9.0, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .overlay(alignment: .bottomTrailing) {
            Text("\(p.current) / \(p.total)")
                .font(.system(.subheadline, design: .rounded).weight(.bold))
                .monospacedDigit()
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(Capsule().fill(Color.black.opacity(0.7)))
                .padding(8)
        }
        .frame(maxHeight: 240)
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 25)
                .onEnded { value in
                    guard abs(value.translation.width) > abs(value.translation.height) else { return }
                    if value.translation.width < -40 { controller.send("next") }
                    else if value.translation.width > 40 { controller.send("prev") }
                }
        )
    }

    private func nextSlideStrip(_ p: PresentationState) -> some View {
        HStack(spacing: 10) {
            if let next = controller.nextSlide {
                SlideThumbnail(slide: next, cornerRadius: 5)
                    .frame(width: 64)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Suivante · \(next.index)")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    Text(next.displayTitle)
                        .font(.subheadline)
                        .lineLimit(1)
                }
            } else {
                Image(systemName: "flag.checkered")
                    .foregroundStyle(.secondary)
                Text("Dernière diapositive")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            Spacer()
        }
        .frame(height: 36)
    }

    // MARK: Notes

    private func notesPanel(_ p: PresentationState) -> some View {
        let slide = controller.currentSlide
        let personal = slide.map { notes.note(presentation: p.name, slideId: $0.id) } ?? ""
        let pptNotes = slide?.pptNotes ?? ""

        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 14) {
                Text(slide.map { "Notes · \($0.displayTitle)" } ?? "Notes")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer()
                Button { fontSize = max(14, fontSize - 2) } label: {
                    Image(systemName: "textformat.size.smaller")
                }
                Button { fontSize = min(44, fontSize + 2) } label: {
                    Image(systemName: "textformat.size.larger")
                }
                Button { editingSlide = slide } label: {
                    Image(systemName: "square.and.pencil")
                }
                .disabled(slide == nil)
            }
            .font(.body)

            ScrollView {
                Group {
                    if !personal.isEmpty {
                        Text(personal)
                            .foregroundStyle(.white)
                    } else if !pptNotes.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Notes du fichier PowerPoint")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Text(pptNotes)
                                .foregroundStyle(Color(white: 0.75))
                        }
                    } else {
                        Text("Aucune note pour cette diapo.\nTouchez ici pour en écrire une.")
                            .foregroundStyle(.secondary)
                            .onTapGesture { editingSlide = slide }
                    }
                }
                .font(.system(size: fontSize))
                .frame(maxWidth: .infinity, alignment: .leading)
                .textSelection(.enabled)
            }
            .id(slide?.id ?? -1)
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 14).fill(Color(white: 0.09)))
    }

    // MARK: Boutons

    private func secondaryBar(_ p: PresentationState) -> some View {
        HStack(spacing: 8) {
            if p.inShow {
                SmallActionButton(title: "Quitter", icon: "stop.fill") { confirmEndShow = true }
                SmallActionButton(title: p.screen == "black" ? "Rallumer" : "Écran noir",
                                  icon: p.screen == "black" ? "sun.max.fill" : "moon.fill",
                                  highlighted: p.screen == "black") {
                    controller.send("black")
                }
            } else {
                Menu {
                    Button {
                        controller.send("start", slide: 1)
                    } label: {
                        Label("Depuis le début", systemImage: "backward.end.fill")
                    }
                    Button {
                        controller.send("start", slide: p.current)
                    } label: {
                        Label("Depuis la diapo \(p.current)", systemImage: "play.fill")
                    }
                } label: {
                    SmallActionLabel(title: "Diaporama", icon: "play.fill", highlighted: true)
                }
            }
            SmallActionButton(title: "Diapos", icon: "square.grid.2x2") { showGrid = true }
            SmallActionButton(title: "Notes", icon: "note.text") { showNotesEditor = true }
        }
    }

    private func mainControls(_ p: PresentationState) -> some View {
        HStack(spacing: 12) {
            Button {
                controller.send("prev")
            } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 34, weight: .bold))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .buttonStyle(RemoteButtonStyle(fill: Color(white: 0.2)))
            .frame(maxWidth: 120)
            .disabled(p.current <= 1 && p.screen != "done")

            Button {
                controller.send("next")
            } label: {
                HStack(spacing: 10) {
                    Text("Suivante")
                        .font(.title2.weight(.semibold))
                    Image(systemName: "chevron.right")
                        .font(.system(size: 34, weight: .bold))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .buttonStyle(RemoteButtonStyle(fill: .accentColor))
        }
        .frame(height: 110)
    }
}

// MARK: - Composants

struct ElapsedTimerView: View {
    let start: Date?

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            Text(Self.format(start.map { context.date.timeIntervalSince($0) } ?? 0))
                .font(.system(.title3, design: .monospaced).weight(.semibold))
                .foregroundStyle(start == nil ? .secondary : .primary)
        }
    }

    static func format(_ interval: TimeInterval) -> String {
        let total = max(0, Int(interval))
        let h = total / 3600, m = (total % 3600) / 60, s = total % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%02d:%02d", m, s)
    }
}

struct RemoteButtonStyle: ButtonStyle {
    let fill: Color
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(.white)
            .background(
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .fill(fill.opacity(isEnabled ? (configuration.isPressed ? 0.7 : 1) : 0.35))
            )
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

struct SmallActionLabel: View {
    let title: String
    let icon: String
    var highlighted = false

    var body: some View {
        VStack(spacing: 4) {
            Image(systemName: icon).font(.system(size: 17, weight: .semibold))
            Text(title).font(.caption2.weight(.medium)).lineLimit(1)
        }
        .foregroundStyle(highlighted ? Color.accentColor : .white)
        .frame(maxWidth: .infinity)
        .frame(height: 52)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color(white: 0.14)))
    }
}

struct SmallActionButton: View {
    let title: String
    let icon: String
    var highlighted = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            SmallActionLabel(title: title, icon: icon, highlighted: highlighted)
        }
        .buttonStyle(.plain)
    }
}

struct SlideThumbnail: View {
    @EnvironmentObject private var controller: RemoteController
    let slide: SlideInfo
    var cornerRadius: CGFloat = 8
    var loadsImage = true

    var body: some View {
        ZStack {
            Rectangle().fill(Color.gray.opacity(0.22))
            if loadsImage, let image = controller.images[slide.id] {
                Image(uiImage: image).resizable().scaledToFit()
            } else {
                Text("\(slide.index)")
                    .font(.caption.bold())
                    .foregroundStyle(.secondary)
            }
        }
        .aspectRatio(16.0 / 9.0, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius))
        .onAppear { if loadsImage { controller.loadImage(for: slide) } }
    }
}
