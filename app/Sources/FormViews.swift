import SwiftUI

struct AddView: View {
    let model: AppModel
    @State private var address = ""
    @State private var port = Address.defaultPort

    var body: some View {
        Page {
            MainHeader(model: model)
        } top: {
        } content: {
            Title(text: "Join a server")
            AddressFields(
                model: model, hint: "Both are on the server’s site or Discord.",
                address: $address, port: $port, submit: submit
            )
            .padding(.top, 28)
            PrimaryButton(title: model.isChecking ? "Checking" : "Add server", action: submit)
                .padding(.top, 20)
            if !model.servers.isEmpty {
                TextButton(title: "Cancel", color: .ink, action: model.closeForm)
                    .padding(.top, 8)
            }
        }
        #if DEBUG
        .onAppear { if let typed = TestSupport.typedAddress { address = typed } }
        #endif
    }

    private func submit() {
        if let clean = Address(address: address, port: port) {
            address = clean.host
            port = String(clean.port)
        }
        Task { await model.add(address: address, port: port) }
    }
}

struct EditView: View {
    let model: AppModel
    let server: Server
    @State private var name: String
    @State private var address: String
    @State private var port: String
    @State private var asksToRemove = false

    init(model: AppModel, server: Server) {
        self.model = model
        self.server = server
        _name = State(initialValue: server.name)
        _address = State(initialValue: server.host)
        _port = State(initialValue: String(server.port))
    }

    var body: some View {
        Page {
            IconButton(icon: .back, label: "Back to servers", systemImage: "chevron.backward", action: model.closeForm)
                .frame(maxWidth: .infinity, alignment: .leading)
                .offset(x: -12)
        } top: {
        } content: {
            Title(text: "Edit server")
            Field(label: "Name", text: $name)
                .onChange(of: name) { _, new in
                    if new.count > Server.maxNameLength { name = String(new.prefix(Server.maxNameLength)) }
                }
                .padding(.top, 28)
            AddressFields(model: model, address: $address, port: $port, submit: submit)
                .padding(.top, 20)
            PrimaryButton(title: model.isChecking ? "Checking" : "Save", action: submit)
                .padding(.top, 24)
            Spacer(minLength: 24)
            TextButton(title: "Remove server", color: .bad) { asksToRemove = true }
        }
        .alert("Remove \(server.name)?", isPresented: $asksToRemove) {
            Button("Remove", role: .destructive) { model.remove(server) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("It stops showing on the console.")
        }
        #if DEBUG
        .onAppear { asksToRemove = TestSupport.preview?.screen == "remove" }
        #endif
    }

    private func submit() {
        if let clean = Address(address: address, port: port) {
            address = clean.host
            port = String(clean.port)
        }
        Task { await model.save(server, name: name, address: address, port: port) }
    }
}

extension AppModel.FormError {
    var text: String {
        switch self {
        case .noAnswer: "No answer from that server. Check the address and the port."
        case .notForwarded: "Servers can't be added right now. Try again later."
        }
    }
}

/// The address and the port side by side, and the error or the hint below them.
struct AddressFields: View {
    let model: AppModel
    var hint: String?
    @Binding var address: String
    @Binding var port: String
    let submit: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .body) private var portWidth: CGFloat = 84

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            let layout =
                typeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 16))
                : AnyLayout(HStackLayout(alignment: .top, spacing: 8))
            layout {
                Field(
                    label: "Server address", text: $address, prompt: "play.example.com", growsWithText: true,
                    hasError: model.error == .noAnswer
                )
                .keyboardType(.URL)
                .textContentType(.URL)
                .submitLabel(.go)
                Field(label: "Port", text: $port, isPort: true, hasError: model.error == .noAnswer)
                    .keyboardType(.numberPad)
                    .frame(width: typeSize.isAccessibilitySize ? nil : portWidth)
            }
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .onChange(of: address, addressChanged)
            .onChange(of: port) { model.clearError() }
            if let error = model.error {
                Text(error.text).geist(.regular, 14).foregroundStyle(Color.bad)
            } else if let hint {
                Text(hint).geist(.regular, 14).foregroundStyle(Color.muted)
            }
        }
    }

    /// In a field that can have several lines, iOS types a line break for the Go key.
    private func addressChanged(from old: String, to new: String) {
        guard new.contains(where: \.isNewline) else {
            // Taking a line break out changes nothing for the player.
            if !old.contains(where: \.isNewline) { model.clearError() }
            return
        }
        if Address.isGoKey(from: old, to: new) {
            address = old
            submit()
        } else {
            address = new.filter { !$0.isNewline }
            model.clearError()
        }
    }
}

private struct Field: View {
    let label: String
    @Binding var text: String
    var prompt = ""
    var isPort = false
    var growsWithText = false
    var hasError = false
    /// From the canvas.
    private static let minHeight: CGFloat = 52
    /// From the canvas, for text of 16 points.
    @ScaledMetric(relativeTo: .body) private var lineHeight: CGFloat = 22
    /// The line of a field that stays on one line, for text of 16 points. Chosen: 1.5 times the text, as in other text.
    @ScaledMetric(relativeTo: .body) private var singleLineHeight: CGFloat = 24
    /// Puts the text where the other fields have it. Measured on iOS 27, at the standard text size.
    private static let offset: CGFloat = 2 / 3
    private var boxHeight: CGFloat { max(Self.minHeight, growsWithText ? lineHeight : singleLineHeight) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(label).geist(.semibold, 14).foregroundStyle(Color.ink).accessibilityHidden(true)
            // The clear prompt is only for VoiceOver.
            field($text, prompt: Text(prompt).foregroundStyle(.clear))
                .foregroundStyle(Color.ink)
                .tint(Color.action)
                .background(alignment: .topLeading) { if text.isEmpty, !prompt.isEmpty { example } }
                .offset(y: growsWithText ? Self.offset : 0)
                .accessibilityLabel(label)
                // iOS 18 gives an empty field another height than one line of text.
                .frame(height: growsWithText && text.isEmpty ? lineHeight : nil, alignment: .top)
                .padding(.horizontal, isPort ? 12 : 14)
                .padding(.vertical, growsWithText ? max(0, (Self.minHeight - lineHeight) / 2) : 0)
                // Before iOS 26 a line is shorter than lineHeight, so a centered first line would move when a second
                // one comes.
                .frame(
                    minHeight: boxHeight, maxHeight: growsWithText ? nil : boxHeight,
                    alignment: growsWithText ? .top : .center
                )
                .overlay {
                    RoundedRectangle(cornerRadius: 10).strokeBorder(hasError ? Color.bad : Color.edge, lineWidth: 1)
                        .allowsHitTesting(false)
                }
        }
    }

    /// iOS draws a prompt at another height than typed text, and the difference changes with the text size. A field
    /// that holds the prompt as its text has it where the typed text will be.
    private var example: some View {
        field(.constant(prompt), prompt: Text(""))
            .lineLimit(1)
            .foregroundStyle(Color.muted)
            .disabled(true)
            .accessibilityHidden(true)
    }

    private func field(_ text: Binding<String>, prompt: Text) -> some View {
        TextField(label, text: text, prompt: prompt, axis: growsWithText ? .vertical : .horizontal)
            .geist(isPort ? .mono : .medium, 16, lineHeight: growsWithText ? 22 / 16 : 1.5)
    }
}

private struct TextButton: View {
    let title: String
    let color: Color
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title).geist(.semibold, 15).foregroundStyle(color).frame(maxWidth: .infinity, minHeight: 48)
        }
        .buttonStyle(PlainButton())
    }
}
