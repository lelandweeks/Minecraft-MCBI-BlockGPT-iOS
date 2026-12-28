import SwiftUI

struct HomeView: View {
    let model: AppModel

    var body: some View {
        Page {
            MainHeader(model: model)
        } top: {
            Title(text: "Servers")
            if let problem = model.problem { ProblemCard(problem: problem).padding(.top, 24) }
        } content: {
            VStack(spacing: 0) {
                ForEach(model.servers) { server in
                    if server.id != model.servers.first?.id { Rule() }
                    ServerRow(server: server, status: model.status(of: server)) { model.showEdit(server) }
                }
            }
            .overlay {
                RoundedRectangle(cornerRadius: 14).strokeBorder(Color.line, lineWidth: 1).allowsHitTesting(false)
            }
            .padding(.top, 24)
        }
        .onChange(of: model.problem) { _, problem in
            if let problem { announce("\(problem.title). \(problem.text)") }
        }
        .onChange(of: model.servers.first { model.status(of: $0) == .joining }?.name) { _, name in
            if let name { announce("\(name), \(AppModel.Status.joining.text)") }
        }
    }

    private func announce(_ text: String) {
        AccessibilityNotification.Announcement(text).post()
    }
}

extension AppModel.Problem {
    var title: String {
        switch self {
        case .noWiFi: "No Wi-Fi"
        case .localNetworkOff: "Local Network is off"
        }
    }

    var text: String {
        switch self {
        case .noWiFi: "Connect this iPhone to the same Wi-Fi as the console."
        case .localNetworkOff: "The console can’t see this iPhone without it."
        }
    }
}

extension AppModel.Status {
    var text: String {
        switch self {
        case .ready: "Ready"
        case .joining: "Joining"
        case .waiting: "Waiting"
        case .notAnswering: "Not answering"
        case .cantConnect: "Can’t connect"
        }
    }

    var color: Color {
        switch self {
        case .ready: .good
        case .joining: .action  // the canvas's mark color is too light for small text on white
        case .waiting: .muted
        case .notAnswering, .cantConnect: .bad
        }
    }
}

private struct ProblemCard: View {
    let problem: AppModel.Problem
    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(problem.title).geist(.semibold, 17, lineHeight: 1.3).foregroundStyle(Color.ink)
            Text(problem.text).geist(.regular, 15).foregroundStyle(Color.muted).padding(.top, 4)
            if problem == .localNetworkOff {
                PrimaryButton(title: "Open Settings") {
                    if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                }
                .padding(.top, 16)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.sub, in: .rect(cornerRadius: 14))
    }
}

/// Name, status and arrow on one line. At the largest text sizes the status is below the name,
/// because there is no room for both.
private struct ServerRow: View {
    let server: Server
    let status: AppModel.Status
    let edit: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        Button(action: edit) {
            HStack(spacing: 12) {
                let layout =
                    typeSize.isAccessibilitySize
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2)) : AnyLayout(HStackLayout(spacing: 12))
                layout {
                    Text(server.name)
                        .geist(.semibold, 17, lineHeight: 1.3)
                        .foregroundStyle(Color.ink)
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    HStack(spacing: 7) {
                        Circle().frame(width: 7, height: 7)
                        Text(status.text).geist(.regular, 14).lineLimit(1).fixedSize()
                    }
                    .foregroundStyle(status.color)
                }
                LineIcon.forward.foregroundStyle(Color.muted)
            }
            .padding(.leading, 16)
            .padding(.trailing, 14)
            .padding(.vertical, 8)
            .frame(minHeight: 60)
        }
        .buttonStyle(PlainButton())
        .accessibilityLabel("\(server.name), \(status.text)")
        .accessibilityHint("Edit")
    }
}
