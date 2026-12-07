import SwiftUI
import TsumigeyaCore

@main
struct TsumigeyaIOSApp: App {
    @State private var store = IOSAppStore()

    var body: some Scene {
        WindowGroup {
            RootTabView(store: store)
                .environment(\.locale, store.interfaceLanguage.locale)
                .tint(IOSTheme.accent)
                .task {
                    await store.bootstrap()
                }
                .fullScreenCover(item: $store.activeSession) { session in
                    GamePlayerView(store: store, session: session)
                }
        }
    }
}
