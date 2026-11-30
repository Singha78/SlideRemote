import SwiftUI

@main
struct SlideRemoteApp: App {
    @StateObject private var notes: NotesStore
    @StateObject private var controller: RemoteController
    @Environment(\.scenePhase) private var scenePhase

    init() {
        let store = NotesStore()
        _notes = StateObject(wrappedValue: store)
        _controller = StateObject(wrappedValue: RemoteController(notes: store))
    }

    var body: some Scene {
        WindowGroup {
            HomeView()
                .environmentObject(notes)
                .environmentObject(controller)
                .onOpenURL { url in controller.handle(url: url) }
                .fullScreenCover(isPresented: $controller.showRemote) {
                    RemoteView()
                        .environmentObject(notes)
                        .environmentObject(controller)
                }
        }
        .onChange(of: scenePhase) { phase in
            switch phase {
            case .active: controller.resume()
            case .background: controller.pause()
            default: break
            }
        }
    }
}
