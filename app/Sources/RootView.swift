import SwiftUI

struct RootView: View {
    let model: AppModel

    var body: some View {
        Group {
            switch model.screen {
            case .add: AddView(model: model)
            case .edit(let server): EditView(model: model, server: server)
            case .home: HomeView(model: model)
            }
        }
        .sheet(item: Bindable(model).sheet) { sheet in
            switch sheet {
            case .help: HelpView(serverName: model.servers.first?.name)
            case .nextStep: NextStepView(serverName: model.servers.first?.name)
            }
        }
        .onChange(of: model.screen) { AccessibilityNotification.ScreenChanged().post() }
        .onChange(of: model.error) { _, error in
            if let error { AccessibilityNotification.Announcement(error.text).post() }
        }
    }
}
