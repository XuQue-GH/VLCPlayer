import SwiftUI
import UniformTypeIdentifiers

@main
struct VLCPlayerApp: App {
    @StateObject private var library = LibraryStore()

    var body: some Scene {
        WindowGroup {
            HomeView()
                .environmentObject(library)
                .preferredColorScheme(.dark)
        }
    }
}
