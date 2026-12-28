import SwiftUI

/// Where servers are on the console.
private struct ConsolePath: View {
    private static let steps = ["Play", "Worlds"]

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) { items }
            VStack(alignment: .leading, spacing: 4) { items }
        }
        .foregroundStyle(Color.ink)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Self.steps.joined(separator: ", "))
    }

    private var items: some View {
        ForEach(Self.steps, id: \.self) { step in
            HStack(spacing: 8) {
                if step != Self.steps.first { LineIcon.forward.foregroundStyle(Color.mark) }
                Text(step).geist(.semibold, 17, lineHeight: 1.3, tracking: -0.02).fixedSize()
            }
        }
    }
}

private struct LabelNote: View {
    var body: some View {
        Text("Servers have a blue “LAN world” label.").geist(.regular, 15).foregroundStyle(Color.muted)
    }
}

/// A sheet as high as its content, or as the screen. It scrolls if there is more.
private struct SheetPage<Content: View>: View {
    @ViewBuilder let content: Content
    @State private var height: CGFloat = 400

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) { content }
                .padding(.horizontal, 24)
                .padding(.top, 24)
                .padding(.bottom, 12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .onGeometryChange(for: CGFloat.self) {
                    $0.size.height
                } action: {
                    height = $0
                }
        }
        .scrollBounceBehavior(.basedOnSize)
        .presentationDetents([.height(height)])
        .presentationDragIndicator(.hidden)
        .presentationBackground(Color.page)
    }
}

private struct SheetTitle: View {
    let text: String

    var body: some View {
        Text(text)
            .geist(.bold, 24, lineHeight: 1.2, tracking: -0.03)
            .foregroundStyle(Color.ink)
            .accessibilityAddTraits(.isHeader)
    }
}

/// Shown once, after the first server.
struct NextStepView: View {
    let serverName: String
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        SheetPage {
            ConsolePicture(serverName: serverName)
            SheetTitle(text: "Your server is on the console").padding(.top, 20)
            Text("In Minecraft, open Play and pick it in Worlds.")
                .geist(.regular, 16, lineHeight: 1.4)
                .foregroundStyle(Color.muted)
                .padding(.top, 8)
            PrimaryButton(title: "Done") { dismiss() }.padding(.top, 24)
        }
    }
}

struct HelpView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var showsLicenses = false

    private static let notThere = [
        "Use the same Wi-Fi for the iPhone and the console. Guest Wi-Fi won’t work.",
        "Leave the Worlds tab and open it again.",
        "Close Minecraft on the console and reopen it.",
    ]

    var body: some View {
        SheetPage {
            HStack(spacing: 0) {
                SheetTitle(text: "Help")
                Spacer(minLength: 0)
                IconButton(icon: .close, label: "Close", systemImage: "xmark") { dismiss() }
                    .padding(.vertical, -8)
                    .padding(.trailing, -12)
            }
            heading("Find the server on the console")
            ConsolePath().padding(.top, 8)
            LabelNote().padding(.top, 8)
            heading("Not there?")
            VStack(alignment: .leading, spacing: 6) {
                ForEach(Self.notThere, id: \.self) { item in
                    HStack(alignment: .firstTextBaseline, spacing: 0) {
                        Text("•").frame(width: 18, alignment: .leading).accessibilityHidden(true)
                        Text(item)
                    }
                }
            }
            .geist(.regular, 15)
            .foregroundStyle(Color.muted)
            .padding(.top, 8)
            heading("Which servers work?")
            Text("Any server that takes Bedrock players. Java servers need Geyser.")
                .geist(.regular, 15)
                .foregroundStyle(Color.muted)
                .padding(.top, 8)
            Rule().padding(.top, 24).padding(.bottom, 8)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 24) { links }
                VStack(alignment: .leading, spacing: 0) { links }
            }
            Text("Not an official Minecraft product. Not approved by or associated with Mojang or Microsoft.")
                .geist(.regular, 13)
                .foregroundStyle(Color.muted)
                .padding(.top, 4)
        }
        .sheet(isPresented: $showsLicenses) { LicensesView() }
    }

    private func heading(_ text: String) -> some View {
        Text(text)
            .geist(.semibold, 17, lineHeight: 1.3, tracking: -0.02)
            .foregroundStyle(Color.ink)
            .accessibilityAddTraits(.isHeader)
            .padding(.top, 24)
    }

    @ViewBuilder private var links: some View {
        link("Privacy", to: "https://mcbi.ai/privacy")
        link("Terms", to: "https://mcbi.ai/terms")
        Button {
            showsLicenses = true
        } label: {
            label("Licenses")
        }.buttonStyle(PlainButton())
        link("mcbi.ai", to: "https://mcbi.ai").accessibilityLabel("MCBI website")
    }

    @ViewBuilder private func link(_ title: String, to address: String) -> some View {
        if let url = URL(string: address) {
            Link(destination: url) { label(title) }
        }
    }

    private func label(_ title: String) -> some View {
        Text(title).geist(.semibold, 14).foregroundStyle(Color.ink).fixedSize().frame(minHeight: 44)
    }
}
