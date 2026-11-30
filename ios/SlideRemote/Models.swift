import Foundation

struct ServerInfo: Decodable {
    let app: String
    let version: String
    let host: String
}

struct PresentationState: Decodable, Equatable {
    let id: String
    let name: String
    let total: Int
    let current: Int
    let currentId: Int?
    let inShow: Bool
    /// "edit", "normal", "black", "white", "paused", "done"
    let screen: String
    let signature: String
}

struct ServerState: Decodable {
    let ok: Bool
    let powerpoint: Bool
    let presentation: PresentationState?
}

struct SlideInfo: Codable, Identifiable, Equatable, Hashable {
    let index: Int
    /// SlideID PowerPoint : stable même si les diapositives sont déplacées.
    let id: Int
    let title: String
    let hidden: Bool
    let pptNotes: String

    var displayTitle: String {
        title.isEmpty ? "Diapositive \(index)" : title
    }
}

struct SlidesResponse: Decodable {
    let ok: Bool
    let presentation: String
    let slides: [SlideInfo]
}

struct ErrorBody: Decodable {
    let error: String
}

struct FoundServer: Identifiable, Hashable {
    let host: String
    let name: String
    var id: String { host }
}
