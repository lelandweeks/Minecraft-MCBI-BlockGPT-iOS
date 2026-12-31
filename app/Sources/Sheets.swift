import SwiftUI

/// A sheet as high as its content, or as the screen. It scrolls if there is more.
struct SheetPage<Content: View>: View {
    static var margin: CGFloat { 24 }
    @ViewBuilder let content: Content
    @State private var height: CGFloat = 400

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) { content }
                .padding(.horizontal, Self.margin)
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
    let serverName: String?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        SheetPage {
            ConsolePicture(serverName: serverName)
            SheetTitle(text: "Ready to play").padding(.top, 20)
            Text("Open Minecraft on the console and go to Play, then Worlds.")
                .geist(.regular, 16, lineHeight: 1.4)
                .foregroundStyle(Color.muted)
                .padding(.top, 8)
            PrimaryButton(title: "Done") { dismiss() }.padding(.top, 24)
        }
    }
}

struct HelpView: View {
    let serverName: String?
    @Environment(\.dismiss) private var dismiss
    @State private var showsLicenses = false

    var body: some View {
        SheetPage {
            HStack(spacing: 0) {
                SheetTitle(text: "Help")
                Spacer(minLength: 0)
                IconButton(icon: .close, label: "Close", systemImage: "xmark") { dismiss() }
                    .padding(.vertical, -8)
                    .padding(.trailing, -12)
            }
            heading("On the console").padding(.top, 20)
            Text("Go to Play, then Worlds.")
                .geist(.regular, 15, lineHeight: 1.4)
                .foregroundStyle(Color.muted)
                .padding(.top, 4)
            ConsolePicture(serverName: serverName).padding(.top, 12)
            heading("Not there?").padding(.top, 24)
            NotThereSteps().padding(.top, 12)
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
