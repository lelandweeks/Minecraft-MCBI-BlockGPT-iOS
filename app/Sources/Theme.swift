import SwiftUI

extension Color {
    static let page = Color(light: 0xFFFFFF, dark: 0x0D1316)
    static let sub = Color(light: 0xEBEDEF, dark: 0x1C262B)
    static let ink = Color(light: 0x111827, dark: 0xF2F6F7)
    static let muted = Color(light: 0x5F6673, dark: 0x98A8AE)
    static let line = Color(light: 0xE4E6E8, dark: 0x233036)
    static let edge = Color(light: 0x8A929C, dark: 0x6C7D84)
    static let mark = Color(light: 0x0891B2, dark: 0x22D3EE)
    static let action = Color(light: 0x0E7490, dark: 0x22D3EE)
    static let onAction = Color(light: 0xFFFFFF, dark: 0x06202A)
    static let good = Color(light: 0x15803D, dark: 0x4ADE80)
    static let bad = Color(light: 0xB91C1C, dark: 0xF87171)

    private init(light: UInt32, dark: UInt32) {
        self.init(
            uiColor: UIColor { traits in
                let hex = traits.userInterfaceStyle == .dark ? dark : light
                return UIColor(
                    red: CGFloat(hex >> 16) / 255, green: CGFloat(hex >> 8 & 255) / 255,
                    blue: CGFloat(hex & 255) / 255, alpha: 1)
            })
    }
}

enum Geist: String {
    case regular = "Geist-Regular"
    case medium = "Geist-Medium"
    case semibold = "Geist-SemiBold"
    case bold = "Geist-Bold"
    case extrabold = "Geist-ExtraBold"
    case mono = "GeistMono-Medium"
}

extension View {
    /// Sizes are the canvas's, and grow with the player's text size. Tracking is in ems.
    func geist(_ font: Geist, _ size: CGFloat, lineHeight: CGFloat = 1.5, tracking: CGFloat = 0) -> some View {
        modifier(GeistText(font: font, size: size, lineHeight: lineHeight, tracking: tracking))
    }
}

private struct GeistText: ViewModifier {
    let font: Geist
    let lineHeight: CGFloat
    let tracking: CGFloat
    @ScaledMetric private var size: CGFloat

    init(font: Geist, size: CGFloat, lineHeight: CGFloat, tracking: CGFloat) {
        self.font = font
        self.lineHeight = lineHeight
        self.tracking = tracking
        let style: Font.TextStyle = size >= 30 ? .largeTitle : size >= 20 ? .title2 : size >= 16 ? .body : .subheadline
        _size = ScaledMetric(wrappedValue: size, relativeTo: style)
    }

    func body(content: Content) -> some View {
        let text = content.font(.custom(font.rawValue, fixedSize: size)).tracking(tracking * size)
        if #available(iOS 26, *) {
            text.lineHeight(.exact(points: size * lineHeight))
        } else {
            text.lineSpacing(max(0, size * lineHeight - size * 1.3))  // Geist's line is 1.3
        }
    }
}

/// The checker of the MCBI mark, on a 32 by 32 grid.
struct Mark: View {
    private static let opacity: [[Double]] = [
        [1, 0.26, 0.68, 0.38], [0.2, 0.84, 0.32, 0.52], [1, 0.26, 0.68, 0.38], [0.2, 0.84, 0.32, 0.52],
    ]

    var body: some View {
        Canvas { context, size in
            context.scaleBy(x: size.width / 32, y: size.height / 32)
            for (column, values) in Self.opacity.enumerated() {
                for (row, opacity) in values.enumerated() {
                    let cell = CGRect(x: 1 + 8 * column, y: 1 + 8 * row, width: 6, height: 6)
                    context.fill(Path(roundedRect: cell, cornerRadius: 1), with: .color(.mark.opacity(opacity)))
                }
            }
        }
        .frame(width: 26, height: 26)
        .accessibilityHidden(true)
    }
}

/// The canvas's line icons, each on a grid of its size.
struct LineIcon: View {
    enum Kind: CGFloat {  // the size of the grid
        case small = 16
        case close = 20
        case large = 22
    }
    let kind: Kind
    let path: Path
    let size: CGFloat
    let width: CGFloat

    private init(_ kind: Kind, size: CGFloat, width: CGFloat = 2, _ draw: (inout Path) -> Void) {
        self.kind = kind
        self.size = size
        self.width = width
        var path = Path()
        draw(&path)
        self.path = path
    }

    static let forward = LineIcon(.small, size: 14) {
        $0.addLines([CGPoint(x: 6, y: 3), CGPoint(x: 11, y: 8), CGPoint(x: 6, y: 13)])
    }
    static let back = LineIcon(.large, size: 22) {
        $0.addLines([CGPoint(x: 13.5, y: 4.5), CGPoint(x: 7, y: 11), CGPoint(x: 13.5, y: 17.5)])
    }
    static let plus = LineIcon(.large, size: 22) {
        $0.addLines([CGPoint(x: 11, y: 4), CGPoint(x: 11, y: 18)])
        $0.addLines([CGPoint(x: 4, y: 11), CGPoint(x: 18, y: 11)])
    }
    static let close = LineIcon(.close, size: 20) {
        $0.addLines([CGPoint(x: 4, y: 4), CGPoint(x: 16, y: 16)])
        $0.addLines([CGPoint(x: 16, y: 4), CGPoint(x: 4, y: 16)])
    }
    static let help = LineIcon(.large, size: 22, width: 1.8) {
        $0.addEllipse(in: CGRect(x: 2.4, y: 2.4, width: 17.2, height: 17.2))
        // The canvas's question mark: an arc of radius 2.5 around (11.1, 8.7), then the stem.
        $0.move(to: CGPoint(x: 8.6, y: 8.7))
        $0.addArc(
            center: CGPoint(x: 11.1, y: 8.7), radius: 2.5, startAngle: .degrees(180), endAngle: .degrees(67),
            clockwise: false)
        $0.addCurve(to: CGPoint(x: 11, y: 12.6), control1: CGPoint(x: 11.4, y: 11.3), control2: CGPoint(x: 11, y: 11.8))
        $0.move(to: CGPoint(x: 11, y: 15.4))
        $0.addLine(to: CGPoint(x: 11, y: 15.41))
    }

    var body: some View {
        Canvas { context, _ in
            context.scaleBy(x: size / kind.rawValue, y: size / kind.rawValue)
            context.stroke(
                path, with: .foreground, style: StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round))
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// A button of 44 by 44 points around an icon.
struct IconButton: View {
    let icon: LineIcon
    let label: String
    let systemImage: String  // for the large picture that a long press shows at large text sizes
    let action: () -> Void

    var body: some View {
        Button(action: action) { icon.foregroundStyle(Color.ink).frame(width: 44, height: 44) }
            .buttonStyle(PlainButton())
            .accessibilityLabel(label)
            .accessibilityShowsLargeContentViewer { Label(label, systemImage: systemImage) }
    }
}

struct Rule: View {
    var body: some View { Color.line.frame(height: 1) }
}

/// The whole width of a button takes taps, and nothing moves.
struct PlainButton: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.contentShape(.rect).opacity(configuration.isPressed ? 0.6 : 1)
    }
}

struct PrimaryButton: View {
    let title: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .geist(.semibold, 17)
                .foregroundStyle(Color.onAction)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity, minHeight: 52)
                .background(Color.action, in: .rect(cornerRadius: 10))
        }
        .buttonStyle(PlainButton())
    }
}

/// The title of a screen.
struct Title: View {
    let text: String

    var body: some View {
        Text(text)
            .geist(.bold, 36, lineHeight: 1.05, tracking: -0.04)
            .foregroundStyle(Color.ink)
            .accessibilityAddTraits(.isHeader)
            .padding(.top, 28)
    }
}

/// The header, what stays below it, and the scrolling rest. At the largest text sizes everything
/// scrolls. The rest is at least as high as the screen, so that a Spacer moves what follows down.
struct Page<Header: View, Top: View, Content: View>: View {
    @ViewBuilder let header: Header
    @ViewBuilder let top: Top
    @ViewBuilder let content: Content
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        GeometryReader { geometry in
            let above = VStack(alignment: .leading, spacing: 0) {
                header.frame(maxWidth: .infinity, minHeight: 44).dynamicTypeSize(...DynamicTypeSize.xxLarge)
                top
            }
            .padding(.horizontal, 24)
            .padding(.top, max(0, 60 - geometry.safeAreaInsets.top))
            VStack(spacing: 0) {
                if !typeSize.isAccessibilitySize { above }
                GeometryReader { rest in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 0) {
                            if typeSize.isAccessibilitySize { above }
                            VStack(alignment: .leading, spacing: 0) { content }
                                .padding(.horizontal, 24)
                                .padding(.bottom, max(0, 32 - geometry.safeAreaInsets.bottom))
                                .frame(maxHeight: .infinity, alignment: .top)
                        }
                        .frame(minHeight: rest.size.height, alignment: .top)
                    }
                    .scrollBounceBehavior(.basedOnSize)
                    .scrollDismissesKeyboard(.interactively)
                }
            }
        }
        .background(Color.page.ignoresSafeArea())
    }
}

/// The MCBI mark, Help, and on the list also Add.
struct MainHeader: View {
    let model: AppModel

    var body: some View {
        HStack(spacing: 0) {
            Mark()
            Text("MCBI").geist(.extrabold, 19, lineHeight: 1, tracking: -0.035).foregroundStyle(Color.ink)
                // Half the height of a capital.
                .alignmentGuide(VerticalAlignment.center) { $0[.firstTextBaseline] - 0.355 * 19 }
                .padding(.leading, 10)
            Spacer(minLength: 0)
            Group {
                IconButton(icon: .help, label: "Help", systemImage: "questionmark.circle") { model.sheet = .help }
                if model.screen == .home {
                    IconButton(icon: .plus, label: "Add a server", systemImage: "plus", action: model.showAdd)
                }
            }
            .offset(x: 10)
        }
    }
}
