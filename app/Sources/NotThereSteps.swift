import SwiftUI

/// What to try when the console does not show the server: three pictures with a few words each.
struct NotThereSteps: View {
    /// "Minecraft" is 182 points wide at the largest text size, measured. The picture leaves room for it.
    private static let longestWord: CGFloat = 190
    private static let gap: CGFloat = 12
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        if typeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 16) {
                ForEach(Step.allCases, id: \.self) { step in
                    HStack(spacing: Self.gap) {
                        picture(step).containerRelativeFrame(.horizontal) { width, _ in
                            min(104, width - 2 * SheetPage<EmptyView>.margin - Self.gap - Self.longestWord)
                        }
                        words(step)
                    }
                }
            }
        } else {
            HStack(alignment: .top, spacing: 10) {
                ForEach(Step.allCases, id: \.self) { step in
                    VStack(spacing: 8) {
                        picture(step)
                        words(step).multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity)
                }
            }
        }
    }

    private func picture(_ step: Step) -> some View {
        Canvas { context, size in
            context.scaleBy(x: size.width / Step.grid.width, y: size.height / Step.grid.height)
            step.draw(in: context)
        }
        .aspectRatio(Step.grid, contentMode: .fit)
        .frame(maxWidth: Step.grid.width)
        .frame(maxWidth: .infinity, minHeight: 80, maxHeight: 80)
        .background(Color.sub, in: .rect(cornerRadius: 12))
        .accessibilityHidden(true)
    }

    private func words(_ step: Step) -> some View {
        Text(step.words)
            .geist(.medium, 14, lineHeight: 1.35)
            .foregroundStyle(Color.ink)
            .fixedSize(horizontal: false, vertical: true)
    }
}

private enum Step: CaseIterable {
    case sameWiFi, comeBack, restart

    /// The canvas's grid for these pictures.
    static let grid = CGSize(width: 96, height: 64)

    var words: String {
        switch self {
        case .sameWiFi: "Use the same Wi-Fi, not guest"
        case .comeBack: "Leave Worlds and come back"
        case .restart: "Restart Minecraft"
        }
    }

    func draw(in context: GraphicsContext) {
        switch self {
        case .sameWiFi: drawSameWiFi(in: context)
        case .comeBack: drawComeBack(in: context)
        case .restart: drawRestart(in: context)
        }
    }

    /// An iPhone and a console's screen, with Wi-Fi between them.
    private func drawSameWiFi(in context: GraphicsContext) {
        context.drawOutline { path in
            path.addBox(x: 10, y: 24, width: 18, height: 32, radius: 4)
            path.addLines([CGPoint(x: 17, y: 51), CGPoint(x: 21, y: 51)])
            path.addBox(x: 46, y: 28, width: 42, height: 26, radius: 3)
            path.addLines([CGPoint(x: 60, y: 59), CGPoint(x: 74, y: 59)])
        }
        context.drawHighlight { path in
            path.addArc(
                center: CGPoint(x: 38, y: 25), radius: 17, startAngle: .degrees(225), endAngle: .degrees(315),
                clockwise: false)
        }
        context.drawHighlight { path in
            path.addArc(
                center: CGPoint(x: 38, y: 25.1), radius: 10, startAngle: .degrees(225.6), endAngle: .degrees(314.4),
                clockwise: false)
        }
        context.fill(Path(ellipseIn: CGRect(x: 36.2, y: 21.2, width: 3.6, height: 3.6)), with: .color(.mark))
    }

    /// Three tabs, with an arrow from the second back to the first.
    private func drawComeBack(in context: GraphicsContext) {
        var otherTabs = Path()
        otherTabs.addBox(x: 37, y: 32, width: 24, height: 18, radius: 4)
        otherTabs.addBox(x: 66, y: 32, width: 24, height: 18, radius: 4)
        context.fill(otherTabs, with: .color(.edge.opacity(0.35)))
        context.drawOutline { path in
            path.addLines([CGPoint(x: 13, y: 41), CGPoint(x: 25, y: 41)])
        }
        context.drawHighlight { path in
            path.addBox(x: 6, y: 32, width: 26, height: 18, radius: 4)
            path.move(to: CGPoint(x: 49, y: 25))
            path.addCurve(
                to: CGPoint(x: 19, y: 24), control1: CGPoint(x: 46, y: 12), control2: CGPoint(x: 24, y: 11))
            path.addLines([CGPoint(x: 13.5, y: 18.5), CGPoint(x: 18.6, y: 25), CGPoint(x: 25.2, y: 20.4)])
        }
    }

    /// A console's screen with a round arrow.
    private func drawRestart(in context: GraphicsContext) {
        context.drawOutline { path in
            path.addBox(x: 16, y: 6, width: 64, height: 42, radius: 4)
            path.addLines([CGPoint(x: 36, y: 57), CGPoint(x: 60, y: 57)])
        }
        context.drawHighlight { path in
            path.addArc(
                center: CGPoint(x: 48, y: 28.1), radius: 10.5, startAngle: .degrees(-25.7), endAngle: .degrees(5.1),
                clockwise: true)
        }
        context.drawHighlight { path in
            path.addLines([CGPoint(x: 59, y: 16.5), CGPoint(x: 59, y: 24), CGPoint(x: 51.5, y: 24)])
        }
    }
}

extension GraphicsContext {
    fileprivate func drawOutline(_ build: (inout Path) -> Void) { stroke(build, color: .ink, width: 2) }
    fileprivate func drawHighlight(_ build: (inout Path) -> Void) { stroke(build, color: .mark, width: 2.4) }

    private func stroke(_ build: (inout Path) -> Void, color: Color, width: CGFloat) {
        var path = Path()
        build(&path)
        stroke(path, with: .color(color), style: StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round))
    }
}

extension Path {
    fileprivate mutating func addBox(x: CGFloat, y: CGFloat, width: CGFloat, height: CGFloat, radius: CGFloat) {
        addRoundedRect(
            in: CGRect(x: x, y: y, width: width, height: height), cornerSize: CGSize(width: radius, height: radius),
            style: .circular)
    }
}
