//
//  RollingNumber.swift
//  OneMinute
//

import CoreText
import SwiftUI

/// A number drawn as large as its frame allows and centered on its ink rather than its type box:
/// the space beside the digits' shapes is the same left and right, and above and below their
/// figure height. The digits keep the font's own spacing and kerning.
///
/// Each changing digit rolls on a drum: the old one tips back over the top into the shade while
/// the new one comes up from underneath, stretched by its speed, and settles with a bounce.
/// Decreasing values roll the other way, carries cascade from right to left, and digits that stay
/// the same glide to their new place.
///
/// The font comes from the environment, as with `Text`; its size doesn't matter.
struct RollingNumber: View {
    var value: Int
    /// Every value the number may show. Values with as many digits are drawn at the same size,
    /// the largest at which the widest of them fits, so the size only changes with the count.
    var range: ClosedRange<Int> = 0...99
    /// Delay in seconds between neighboring digits, so carries cascade from right to left.
    var stagger = 0.06

    @Environment(\.font) private var font
    @Environment(\.fontResolutionContext) private var fontContext
    @State private var size = CGSize.zero
    /// The value rolled from.
    @State private var previous: Int
    /// How many rolls have started. Animated toward it, the renderer works out how far along
    /// the latest roll is.
    @State private var rolls = 0

    init(value: Int, range: ClosedRange<Int> = 0...99, stagger: Double = 0.06) {
        self.value = value
        self.range = range
        self.stagger = stagger
        _previous = State(initialValue: value)
    }

    var body: some View {
        Color.clear
            .onGeometryChange(for: CGSize.self, of: \.size) { size = $0 }
            .overlay(alignment: .topLeading) {
                if let (font, metrics) = fitted() {
                    // The old value on a second line, for the digits rolling away. Laid out at its
                    // natural size from the top-leading corner; the renderer moves it into place.
                    Text(verbatim: "\(value.magnitude)\n\(previous.magnitude)")
                        .font(font)
                        .lineLimit(nil)
                        .minimumScaleFactor(1)
                        .fixedSize()
                        .textRenderer(DrumRenderer(
                            rolls: Double(rolls),
                            target: rolls,
                            value: value,
                            previous: previous,
                            metrics: metrics,
                            size: size,
                            stagger: stagger,
                            duration: rollDuration
                        ))
                }
            }
            .onChange(of: value) { old, _ in
                previous = old
                withAnimation(.linear(duration: rollDuration)) { rolls += 1 }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(String(value))
    }

    /// From the first digit starting to roll until the last one has settled.
    private var rollDuration: Double {
        let places = String(max(range.lowerBound.magnitude, range.upperBound.magnitude)).count
        return DrumRenderer.spring.settlingDuration + Double(places - 1) * stagger
    }

    /// The environment's font at the size of the largest digits shown, and the digits' metrics
    /// in it; `nil` until there's room to draw. Measured once at whatever size the font has to
    /// find that size, then again at it, since the font's shapes vary with its size.
    private func fitted() -> (Font, DigitMetrics)? {
        guard size.width > 0, size.height > 0 else { return nil }
        let font = font ?? .body
        let reference = font.resolve(in: fontContext).ctFont
        let scale = DigitMetrics(font: reference, range: range, fitting: size).largestScale
        guard scale > 0 else { return nil }
        let fitted = font.pointSize(CTFontGetSize(reference) * scale)
        return (fitted, DigitMetrics(font: fitted.resolve(in: fontContext).ctFont, range: range, fitting: size))
    }
}

/// The shapes of the digits in a font, and how much to scale them to fit a size.
nonisolated private struct DigitMetrics: Equatable {
    /// Each digit's ink, relative to its origin on the baseline, with y going up as in Core Text.
    var inks: [CGRect]
    /// The height of the flat-topped digits, like 1, 4 and 7; round ones overshoot it a little.
    var figureHeight: CGFloat
    /// For each count of digits, the scale at which the widest value with that many fits.
    var scales: [Int: CGFloat]

    var largestScale: CGFloat { scales.values.max() ?? 0 }

    init(font: CTFont, range: ClosedRange<Int>, fitting size: CGSize) {
        let characters = Array("0123456789".utf16)
        var glyphs = [CGGlyph](repeating: 0, count: 10)
        CTFontGetGlyphsForCharacters(font, characters, &glyphs, 10)
        var inks = [CGRect](repeating: .zero, count: 10)
        CTFontGetBoundingRectsForGlyphs(font, .horizontal, glyphs, &inks, 10)
        self.inks = inks
        figureHeight = CTFontGetCapHeight(font)

        // Centered on half the figure height, the room needed for the furthest any digit reaches.
        let middle = figureHeight / 2
        let halfHeight = inks.map { max($0.maxY - middle, middle - $0.minY) }.max() ?? 0
        var widths: [Int: CGFloat] = [:]
        for value in range {
            let digits = String(value.magnitude)
            let string = NSAttributedString(
                string: digits,
                attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font]
            )
            let ink = CTLineGetBoundsWithOptions(CTLineCreateWithAttributedString(string), .useGlyphPathBounds)
            widths[digits.count] = max(widths[digits.count] ?? 0, ink.width)
        }
        scales = widths.compactMapValues { width in
            guard width > 0, halfHeight > 0 else { return nil }
            return min(size.width / width, size.height / (2 * halfHeight))
        }
    }

    /// The scale for a value with `count` digits.
    func scale(digits count: Int) -> CGFloat {
        scales[count] ?? scales.values.min() ?? 1
    }
}

/// Draws a `RollingNumber`'s two lines, the new value over the old one, as one number rolling
/// from the old value to the new one, centered in `size`.
nonisolated private struct DrumRenderer: TextRenderer, Animatable {
    /// Animated toward `target`: how much of the latest roll is still to come.
    var rolls: Double
    var target: Int
    /// The values on the first and second line.
    var value: Int
    var previous: Int
    var metrics: DigitMetrics
    var size: CGSize
    var stagger: Double
    var duration: Double

    var animatableData: Double {
        get { rolls }
        set { rolls = newValue }
    }

    /// Each digit's roll, from one face to the next: a quick start, a little overshoot.
    static let spring = Spring(duration: 0.4, bounce: 0.25)

    var displayPadding: EdgeInsets {
        // The number is drawn in the middle of `size`, which may reach past the text's own frame.
        EdgeInsets(top: size.height, leading: size.width, bottom: size.height, trailing: size.width)
    }

    func draw(layout: Text.Layout, in context: inout GraphicsContext) {
        guard layout.count == 2,
              let new = Row(layout[0], value: value, metrics: metrics, center: center),
              let old = Row(layout[1], value: previous, metrics: metrics, center: center)
        else {
            // Not the two lines of digits expected; draw the text as laid out.
            for line in layout { context.draw(line) }
            return
        }

        let remaining = min(max(Double(target) - rolls, 0), 1)
        let elapsed = (1 - remaining) * duration
        let direction: Double = value >= previous ? 1 : -1

        for place in 0..<max(new.glyphs.count, old.glyphs.count) {
            let newGlyph = new.glyph(at: place), oldGlyph = old.glyph(at: place)
            // Digits further left start later, so carries cascade.
            let time = elapsed - Double(place) * stagger
            let progress = remaining == 0 ? 1 : time <= 0 ? 0 : Self.spring.value(target: 1.0, initialVelocity: 0, time: time)
            let speed = remaining == 0 || time <= 0 ? 0 : Self.spring.velocity(target: 1.0, initialVelocity: 0, time: time)

            // The place glides from where it was in the old number to where it is in the new one,
            // growing or shrinking with the count of digits.
            let from = oldGlyph.map { old.position(of: $0) } ?? newGlyph.map { new.position(of: $0) } ?? center
            let to = newGlyph.map { new.position(of: $0) } ?? from
            let position = CGPoint(x: from.x + (to.x - from.x) * progress, y: from.y + (to.y - from.y) * progress)
            let scale = old.scale + (new.scale - old.scale) * progress

            if let newGlyph, let oldGlyph, newGlyph.digit == oldGlyph.digit {
                drawFace(newGlyph, at: position, scale: scale, turn: 0, speed: 0, in: context)
            } else {
                // The old face turns away and the new one comes to the front, a quarter turn apart.
                if let oldGlyph {
                    drawFace(oldGlyph, at: position, scale: scale, turn: -direction * progress, speed: speed, in: context)
                }
                if let newGlyph {
                    drawFace(newGlyph, at: position, scale: scale, turn: direction * (1 - progress), speed: speed, in: context)
                }
            }
        }
    }

    private var center: CGPoint { CGPoint(x: size.width / 2, y: size.height / 2) }

    /// Draws a glyph centered on `position`, on a drum turned `turn` quarter turns away from the
    /// front, downward when positive. Turning away, a face moves toward the drum's top or bottom,
    /// flattens, narrows with distance and darkens into the shade, gone at a quarter turn. Moving
    /// fast, it stretches along the drum like a blur.
    private func drawFace(
        _ glyph: Row.Glyph, at position: CGPoint, scale: CGFloat, turn: Double, speed: Double,
        in context: GraphicsContext
    ) {
        let angle = min(max(turn, -1), 1) * .pi / 2
        let facing = cos(angle)
        guard facing > 0.001 else { return }
        let radius = metrics.figureHeight * 0.8 * scale
        // Up to about a fifth longer at the spring's top speed.
        let stretch = 1 + 0.035 * abs(speed)

        var context = context
        context.opacity *= facing
        context.translateBy(x: position.x, y: position.y + sin(angle) * radius)
        context.scaleBy(
            x: scale * (1 - 0.2 * (1 - facing)) / stretch.squareRoot(),
            y: scale * facing * stretch
        )
        context.translateBy(x: -glyph.center.x, y: -glyph.center.y)
        context.draw(glyph.slice)
    }
}

/// One line of digits from a text layout, measured by their ink.
nonisolated private struct Row {
    struct Glyph {
        var slice: Text.Layout.RunSlice
        var digit: Int
        /// The middle of the digit's ink across, and of the figure height up, in the layout.
        var center: CGPoint
    }

    /// Left to right.
    var glyphs: [Glyph]
    /// The middle of all the digits' ink across, and of the figure height up, in the layout.
    var inkCenter: CGPoint
    /// Where `inkCenter` is drawn.
    var center: CGPoint
    var scale: CGFloat

    /// `nil` unless the line has a glyph for each of `value`'s digits.
    init?(_ line: Text.Layout.Line, value: Int, metrics: DigitMetrics, center: CGPoint) {
        let digits = String(value.magnitude).compactMap(\.wholeNumberValue)
        var glyphs: [Glyph] = []
        var left = CGFloat.infinity, right = -CGFloat.infinity
        for run in line {
            for slice in run {
                guard glyphs.count < digits.count else { return nil }
                let digit = digits[glyphs.count]
                let origin = slice.typographicBounds.origin
                let ink = metrics.inks[digit]
                left = min(left, origin.x + ink.minX)
                right = max(right, origin.x + ink.maxX)
                glyphs.append(Glyph(
                    slice: slice,
                    digit: digit,
                    center: CGPoint(x: origin.x + ink.midX, y: origin.y - metrics.figureHeight / 2)
                ))
            }
        }
        guard glyphs.count == digits.count, let first = glyphs.first else { return nil }
        self.glyphs = glyphs
        inkCenter = CGPoint(x: (left + right) / 2, y: first.center.y)
        self.center = center
        scale = metrics.scale(digits: glyphs.count)
    }

    /// The glyph for the ones (0), tens (1), and so on.
    func glyph(at place: Int) -> Glyph? {
        place < glyphs.count ? glyphs[glyphs.count - 1 - place] : nil
    }

    /// Where a glyph's center is drawn.
    func position(of glyph: Glyph) -> CGPoint {
        CGPoint(
            x: center.x + (glyph.center.x - inkCenter.x) * scale,
            y: center.y + (glyph.center.y - inkCenter.y) * scale
        )
    }
}

#Preview {
    @Previewable @State var value = 7

    VStack(spacing: 40) {
        RollingNumber(value: value, range: 0...60)
            .font(.system(size: 100, weight: .semibold, design: .rounded))
            .border(.red)
            .padding(40)
        HStack {
            Button("−1") { value -= 1 }
            Button("+1") { value += 1 }
            Button("+13") { value += 13 }
        }
        .buttonStyle(.bordered)
    }
}
