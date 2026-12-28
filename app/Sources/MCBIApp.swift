import CoreText
import SwiftUI

@main
struct MCBIApp: App {
    @State private var model: AppModel
    @Environment(\.scenePhase) private var scenePhase

    init() {
        for url in Bundle.main.urls(forResourcesWithExtension: "ttf", subdirectory: nil) ?? [] {
            CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
        }
        #if DEBUG
        _model = State(initialValue: TestSupport.model() ?? AppModel())
        #else
        _model = State(initialValue: AppModel())
        #endif
    }

    var body: some Scene {
        WindowGroup {
            RootView(model: model)
        }
        .onChange(of: scenePhase, initial: true) { _, phase in
            switch phase {
            case .active: model.becomeActive()
            // Control Center and permission questions do this. The app is still on screen.
            case .inactive: model.becomeInactive()
            case .background: model.enterBackground()
            @unknown default: break
            }
        }
    }
}
