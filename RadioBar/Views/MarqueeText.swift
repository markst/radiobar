import SwiftUI

/// A single line of text that scrolls when it is too wide for its space, and sits still when it fits.
/// Reads the font and colour from the environment, like `Text`.
struct MarqueeText: View {
    let text: String
    /// Distance between the end of one pass and the start of the next.
    var gap: CGFloat = 36
    /// Scroll speed in points per second.
    var speed: CGFloat = 32
    /// How long the start of the text rests before each pass.
    var pause: TimeInterval = 1.5

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var textWidth: CGFloat = 0
    @State private var epoch = Date()

    // MARK: - Body

    var body: some View {
        // Sizes the view to one line of text without letting it demand the text's full width.
        Text(text)
            .lineLimit(1)
            .opacity(0)
            .frame(maxWidth: .infinity, alignment: .leading)
            .overlay(alignment: .leading) {
                GeometryReader { proxy in
                    content(width: proxy.size.width)
                }
            }
            .background(alignment: .leading) { measurement }
            .clipped()
            .onChange(of: text) { epoch = Date() }
    }

    // MARK: - Subviews

    @ViewBuilder
    private func content(width: CGFloat) -> some View {
        if textWidth <= width || reduceMotion {
            Text(text)
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(width: width, alignment: .leading)
        } else {
            TimelineView(.animation) { context in
                HStack(spacing: gap) {
                    Text(text)
                    Text(text)
                }
                .lineLimit(1)
                .fixedSize()
                .offset(x: -offset(at: context.date))
            }
            .frame(width: width, alignment: .leading)
            .mask(fade)
        }
    }

    /// The text at its natural width, hidden, so we know whether it overflows.
    private var measurement: some View {
        Text(text)
            .lineLimit(1)
            .fixedSize()
            .hidden()
            .background {
                GeometryReader { proxy in
                    Color.clear
                        .onAppear { textWidth = proxy.size.width }
                        .onChange(of: proxy.size.width) { textWidth = proxy.size.width }
                }
            }
    }

    private var fade: some View {
        LinearGradient(stops: [.init(color: .black, location: 0), .init(color: .black, location: 0.94),
                               .init(color: .clear, location: 1)],
                       startPoint: .leading, endPoint: .trailing)
    }

    // MARK: - Motion

    /// Rests at the start, then scrolls one full text-plus-gap and repeats.
    private func offset(at date: Date) -> CGFloat {
        let travel = textWidth + gap
        let cycle = pause + TimeInterval(travel / speed)
        let t = date.timeIntervalSince(epoch).truncatingRemainder(dividingBy: cycle)
        return t < pause ? 0 : CGFloat(t - pause) * speed
    }
}
