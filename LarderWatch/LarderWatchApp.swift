import SwiftUI

@main
struct LarderWatchApp: App {
    @State private var model = WatchModel()

    var body: some Scene {
        WindowGroup {
            GlanceView()
                .environment(model)
                .task { model.start() }
        }
    }
}
