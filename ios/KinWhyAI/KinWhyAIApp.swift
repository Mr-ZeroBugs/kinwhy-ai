import SwiftUI

@main
struct KinWhyAIApp: App {
    @StateObject private var store = AppStore()

    var body: some Scene {
        WindowGroup {
            RootTabView()
                .environmentObject(store)
                .preferredColorScheme(store.themeMode.colorScheme)
                .onAppear {
                    store.applyThemeToWindows()
                }
        }
    }
}
