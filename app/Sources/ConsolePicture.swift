import SwiftUI

/// A drawing of Minecraft's Worlds tab with the player's server in it. It is a picture, so its text and
/// colors stay the same at every text size, in light and in dark.
struct ConsolePicture: View {
    /// Nil if no server is saved yet.
    let serverName: String?

    var body: some View {
        VStack(spacing: 0) {
            Text("Play")
                .geist(.bold, 12, lineHeight: 1)
                .foregroundStyle(Color.barText)
                .frame(maxWidth: .infinity, minHeight: 26)
                .background(Color.bar)
            VStack(spacing: 8) {
                tabs
                server
                otherWorld(width: 84)
                otherWorld(width: 62)
            }
            .padding(.horizontal, 12)
            .padding(.top, 10)
        }
        .frame(height: 208, alignment: .top)
        .background(Color.console)
        .clipShape(.rect(cornerRadius: 14))
        .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(Color.consoleEdge, lineWidth: 1) }
        .dynamicTypeSize(.large)
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isImage)
        .accessibilityLabel(
            "Minecraft on the console. The Worlds tab is open, and \(serverName ?? "your server") is at the top with a blue LAN world label."
        )
    }

    private var tabs: some View {
        HStack(spacing: 6) {
            Text("Worlds")
                .geist(.semibold, 13, lineHeight: 1)
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity, minHeight: 30)
                .background(Color.openTab, in: .rect(cornerRadius: 6))
                .overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(Color.openTabEdge, lineWidth: 2) }
            otherTab(width: 38)
            otherTab(width: 42)
        }
    }

    private func otherTab(width: CGFloat) -> some View {
        line(width: width, opacity: 0.28)
            .frame(maxWidth: .infinity, minHeight: 30)
            .background(.white.opacity(0.08), in: .rect(cornerRadius: 6))
    }

    private var server: some View {
        HStack(spacing: 10) {
            Landscape().frame(width: 60, height: 40).clipShape(.rect(cornerRadius: 4))
            VStack(alignment: .leading, spacing: 5) {
                Text(serverName ?? "Server name").geist(.semibold, 14, lineHeight: 1.2).foregroundStyle(.white)
                    .lineLimit(1)
                Text("LAN world")
                    .geist(.semibold, 11, lineHeight: 1.3)
                    .foregroundStyle(Color.labelText)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color.label, in: .rect(cornerRadius: 3))
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 8)
        .frame(height: 56)
        .background(Color.firstRow, in: .rect(cornerRadius: 6))
    }

    private func otherWorld(width: CGFloat) -> some View {
        HStack(spacing: 10) {
            RoundedRectangle(cornerRadius: 3).fill(.white.opacity(0.1)).frame(width: 32, height: 20)
            line(width: width, opacity: 0.16)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 8)
        .frame(height: 34)
        .background(.white.opacity(0.05), in: .rect(cornerRadius: 6))
    }

    /// Stands for a text that does not matter.
    private func line(width: CGFloat, opacity: Double) -> some View {
        RoundedRectangle(cornerRadius: 3).fill(.white.opacity(opacity)).frame(width: width, height: 6)
    }
}

/// The world's picture, on the canvas's 60 by 40 grid.
private struct Landscape: View {
    var body: some View {
        Canvas { context, _ in
            context.fill(Path(CGRect(x: 0, y: 0, width: 60, height: 40)), with: .color(.sky))
            context.fill(Path(CGRect(x: 42, y: 6, width: 8, height: 8)), with: .color(.sun))
            var hills = Path()
            hills.addLines([
                CGPoint(x: 0, y: 26), CGPoint(x: 12, y: 26), CGPoint(x: 12, y: 20), CGPoint(x: 26, y: 20),
                CGPoint(x: 26, y: 26), CGPoint(x: 38, y: 26), CGPoint(x: 38, y: 30), CGPoint(x: 60, y: 30),
                CGPoint(x: 60, y: 40), CGPoint(x: 0, y: 40),
            ])
            context.fill(hills, with: .color(.grass))
            context.fill(Path(CGRect(x: 0, y: 34, width: 60, height: 6)), with: .color(.darkGrass))
        }
    }
}

extension Color {
    fileprivate static let bar = Color(hex: 0xE8EBED)
    fileprivate static let barText = Color(hex: 0x111827)
    fileprivate static let console = Color(hex: 0x1A2327)
    fileprivate static let consoleEdge = Color(hex: 0x2C383E)
    fileprivate static let openTab = Color(hex: 0x111A1E)
    fileprivate static let openTabEdge = Color(hex: 0x22D3EE)
    fileprivate static let firstRow = Color(hex: 0x37444A)
    fileprivate static let label = Color(hex: 0x8CB4FF)
    fileprivate static let labelText = Color(hex: 0x0B1B3A)
    fileprivate static let sky = Color(hex: 0x8FD3EA)
    fileprivate static let sun = Color(hex: 0xFFF3C4)
    fileprivate static let grass = Color(hex: 0x4C9A5B)
    fileprivate static let darkGrass = Color(hex: 0x3A7A48)

    private init(hex: UInt32) { self.init(light: hex, dark: hex) }
}
