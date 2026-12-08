import SwiftUI

@main
struct KinWhyAIApp: App {
    @StateObject private var store = AppStore()

    var body: some Scene {
        WindowGroup {
            RootTabView()
                .environmentObject(store)
                .dynamicTypeSize(...DynamicTypeSize.accessibility2)
                .preferredColorScheme(store.themeMode.colorScheme)
                .onAppear {
                    store.applyThemeToWindows()
                }
        }
    }
}
