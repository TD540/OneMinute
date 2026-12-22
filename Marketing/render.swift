// Renders the App Store product page header, search results and universal artwork for One Minute.
//
//   swiftc -O Marketing/render.swift -o /tmp/render-marketing
//   /tmp/render-marketing png <header|search|universal> <out.png>
//   /tmp/render-marketing video <header|search> | ffmpeg -f rawvideo -pix_fmt rgb0 -s WxH -r 30 -i - …
//
// Layout is defined in each template's own pixels; the output may be rendered at another size
// of the same aspect ratio.

import AppKit
import CoreText
import ImageIO
import UniformTypeIdentifiers

// MARK: - Templates

struct Template {
    /// Template size in pixels.
    var size: CGSize
    /// Art safe area in template pixels, from the top left.
    var safe: CGRect
    /// Size actually rendered.
    var output: CGSize
}

let templates: [String: Template] = [
    "header": Template(
        size: CGSize(width: 3840, height: 1646),
        safe: CGRect(x: 1097, y: 493, width: 1646, height: 661),
        output: CGSize(width: 3840, height: 1646)
    ),
    "search": Template(
        size: CGSize(width: 3840, height: 2560),
        safe: CGRect(x: 836, y: 765, width: 2168, height: 1030),
        output: CGSize(width: 3840, height: 2560)
    ),
    // 3:2 within the accepted range, at a size H.264 level 5.1 can carry.
    "search-video": Template(
        size: CGSize(width: 3840, height: 2560),
        safe: CGRect(x: 836, y: 765, width: 2168, height: 1030),
        output: CGSize(width: 3072, height: 2048)
    ),
    "universal": Template(
        size: CGSize(width: 5244, height: 2950),
        safe: CGRect(x: 1921, y: 660, width: 1402, height: 962),
        output: CGSize(width: 5244, height: 2950)
    ),
]

// MARK: - Look

/// The app's green: systemGreen in light mode.
let green = CGColor(srgbRed: 52 / 255, green: 199 / 255, blue: 89 / 255, alpha: 1)
let white = CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)

func black(_ alpha: CGFloat) -> CGColor { CGColor(srgbRed: 0, green: 0, blue: 0, alpha: alpha) }

/// SF Pro Rounded Semibold with fixed-width digits, as in the app.
func roundedFont(_ size: CGFloat) -> CTFont {
    let base = NSFont.monospacedDigitSystemFont(ofSize: size, weight: .semibold)
    let descriptor = base.fontDescriptor.withDesign(.rounded) ?? base.fontDescriptor
    return (NSFont(descriptor: descriptor, size: size) ?? base) as CTFont
}

func line(_ text: String, _ font: CTFont, _ color: CGColor) -> CTLine {
    let attributed = NSAttributedString(string: text, attributes: [
        NSAttributedString.Key(kCTFontAttributeName as String): font,
        NSAttributedString.Key(kCTForegroundColorAttributeName as String): color,
    ])
    return CTLineCreateWithAttributedString(attributed)
}

/// Ink bounds of `text`, which is what gets centered, like the app's counter.
func inkBounds(_ text: String, _ font: CTFont) -> CGRect {
    CTLineGetBoundsWithOptions(line(text, font, black(1)), .useGlyphPathBounds)
}

// MARK: - State

/// Everything that changes over the video.
struct Frame {
    /// 0: all white, 1: green covers the canvas.
    var flood: CGFloat = 0
    /// Opacity of "start" versus the counter.
    var startOpacity: CGFloat = 1
    /// The number rolling out, the number rolling in, and how far the roll is (0...1).
    var from = 0
    var to = 0
    var roll: CGFloat = 1
    /// How filled in each tick is, for ticks 1...60.
    var ticks = [CGFloat](repeating: 0, count: 61)
}

func clamp(_ x: CGFloat, _ lo: CGFloat = 0, _ hi: CGFloat = 1) -> CGFloat { min(max(x, lo), hi) }
func easeInOut(_ x: CGFloat) -> CGFloat { let x = clamp(x); return x * x * (3 - 2 * x) }

// Timeline, in seconds. Ends exactly as it starts, so it loops seamlessly.
let tapTime: CGFloat = 1.5          // "start" is tapped
let floodDuration: CGFloat = 0.8
let tickInterval: CGFloat = 0.4     // 4x real time, so a whole minute fits
let rollDuration: CGFloat = 0.28
let lastTickTime = tapTime + 60 * tickInterval
let stopTime = lastTickTime + 1.0   // 60 stays up for a moment, as in the app
let drainDuration: CGFloat = 0.8
let videoDuration: CGFloat = 29.5

func frame(at t: CGFloat) -> Frame {
    var f = Frame()
    let filling = easeInOut((t - tapTime) / floodDuration)
    let draining = easeInOut((t - stopTime) / drainDuration)
    f.flood = t < stopTime ? filling : 1 - draining
    f.startOpacity = t < stopTime ? 1 - clamp((t - tapTime) / 0.35) : clamp((t - stopTime) / 0.35)

    // Seconds counted so far, and how far into the roll to it.
    let elapsed = Int(floor(clamp((t - tapTime) / tickInterval, 0, 60)))
    f.to = elapsed
    f.from = max(elapsed - 1, 0)
    f.roll = elapsed == 0 ? 1 : easeInOut((t - (tapTime + CGFloat(elapsed) * tickInterval)) / rollDuration)

    for i in 1...60 {
        let on = clamp((t - (tapTime + CGFloat(i) * tickInterval)) / 0.15)
        f.ticks[i] = on * (1 - draining)
    }
    return f
}

/// The still artwork, `seconds` into the minute.
func stillFrame(seconds: Int) -> Frame {
    var f = Frame()
    f.flood = 1
    f.startOpacity = 0
    f.from = seconds
    f.to = seconds
    f.roll = 1
    for i in 1...60 where i <= seconds { f.ticks[i] = 1 }
    return f
}

/// The stills show the full minute.
let stillSeconds: [String: Int] = [:]

// MARK: - Drawing

/// Draws in template pixels with the origin at the top left.
func draw(_ f: Frame, _ tpl: Template, in ctx: CGContext) {
    let W = tpl.size.width, H = tpl.size.height
    ctx.saveGState()
    ctx.scaleBy(x: tpl.output.width / W, y: tpl.output.height / H)
    // Flip to top-left coordinates; text is flipped back where it's drawn.
    ctx.translateBy(x: 0, y: H)
    ctx.scaleBy(x: 1, y: -1)

    let safe = tpl.safe
    let center = CGPoint(x: safe.midX, y: safe.midY)
    let unit = min(safe.width, safe.height)

    // Background, with green flooding out from the tap on "start".
    ctx.setFillColor(white)
    ctx.fill(CGRect(x: 0, y: 0, width: W, height: H))
    if f.flood > 0 {
        let corners = [CGPoint(x: 0, y: 0), CGPoint(x: W, y: 0), CGPoint(x: 0, y: H), CGPoint(x: W, y: H)]
        let reach = corners.map { hypot($0.x - center.x, $0.y - center.y) }.max() ?? 0
        let r = reach * f.flood
        ctx.setFillColor(green)
        ctx.fillEllipse(in: CGRect(x: center.x - r, y: center.y - r, width: 2 * r, height: 2 * r))
    }

    // Corner brackets around the safe area, like the app's around the display.
    let lineWidth = unit * 0.016
    drawBrackets(in: safe, lineWidth: lineWidth, ctx: ctx)

    // A timeline of the minute out to both edges: 1–30 on the left, 31–60 on the right.
    drawTicks(f, safe: safe, canvasWidth: W, lineWidth: lineWidth, ctx: ctx)

    // "start", centered on its ink and as wide as the brackets allow.
    let inner = safe.insetBy(dx: unit * 0.09, dy: unit * 0.13)
    if f.startOpacity > 0 {
        let probe = inkBounds("start", roundedFont(100))
        let size = 100 * min(inner.width / probe.width, inner.height * 0.62 / probe.height)
        drawText("start", roundedFont(size), black(f.startOpacity), center: center, ctx: ctx)
    }

    // The counter, rolling on a drum from one second to the next.
    if f.startOpacity < 1 {
        let probe = inkBounds("60", roundedFont(100))
        let size = 100 * min(inner.width * 0.8 / probe.width, inner.height * 0.86 / probe.height)
        let font = roundedFont(size)
        let radius = probe.height * size / 100 * 0.6
        let opacity = 1 - f.startOpacity
        if f.roll < 1 {
            let angle = f.roll * .pi / 2
            drawText("\(f.from)", font, black(opacity * cos(angle)), center: center,
                     offset: -radius * sin(angle), yScale: cos(angle), ctx: ctx)
        }
        let angle = (f.roll - 1) * .pi / 2
        drawText("\(f.to)", font, black(opacity * cos(angle)), center: center,
                 offset: -radius * sin(angle), yScale: cos(angle), ctx: ctx)

        // A hint that tapping again stops, sitting on the bottom brackets' lines.
        let stopFont = roundedFont(unit * 0.055)
        let stop = line("stop", stopFont, black(opacity))
        let width = CTLineGetTypographicBounds(stop, nil, nil, nil)
        drawLine(stop, at: CGPoint(x: safe.midX - width / 2, y: safe.maxY - lineWidth), ctx: ctx)
    }
    ctx.restoreGState()
}

func drawBrackets(in rect: CGRect, lineWidth: CGFloat, ctx: CGContext) {
    let r = rect.insetBy(dx: lineWidth / 2, dy: lineWidth / 2)
    let armX = min(r.width * 0.17, r.height * 0.42)
    let armY = r.height * 0.3
    let radius = lineWidth * 2.5
    let path = CGMutablePath()
    for (cx, cy, sx, sy) in [(r.minX, r.minY, 1.0, 1.0), (r.maxX, r.minY, -1.0, 1.0),
                             (r.minX, r.maxY, 1.0, -1.0), (r.maxX, r.maxY, -1.0, -1.0)] {
        path.move(to: CGPoint(x: cx, y: cy + sy * armY))
        path.addArc(tangent1End: CGPoint(x: cx, y: cy), tangent2End: CGPoint(x: cx + sx * armX, y: cy),
                    radius: radius)
        path.addLine(to: CGPoint(x: cx + sx * armX, y: cy))
    }
    ctx.addPath(path)
    ctx.setStrokeColor(black(1))
    ctx.setLineWidth(lineWidth)
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)
    ctx.strokePath()
}

func drawTicks(_ f: Frame, safe: CGRect, canvasWidth: CGFloat, lineWidth: CGFloat, ctx: CGContext) {
    let unit = min(safe.width, safe.height)
    let gap = unit * 0.12
    let leftSpan = safe.minX - gap
    let rightSpan = canvasWidth - safe.maxX - gap
    let spacing = min(leftSpan, rightSpan) / 30
    let width = min(lineWidth * 0.8, spacing * 0.35)
    ctx.setLineCap(.round)
    ctx.setLineWidth(width)
    for i in 1...60 {
        // Tick 1 at the far left; tick 31 just right of the brackets.
        let x = i <= 30
            ? safe.minX - gap - (CGFloat(30 - i) + 0.5) * spacing
            : safe.maxX + gap + (CGFloat(i - 31) + 0.5) * spacing
        let height = unit * (i % 5 == 0 ? 0.18 : 0.09)
        ctx.setStrokeColor(black(0.14 + 0.86 * f.ticks[i]))
        ctx.move(to: CGPoint(x: x, y: safe.midY - height / 2))
        ctx.addLine(to: CGPoint(x: x, y: safe.midY + height / 2))
        ctx.strokePath()
    }
}

/// Draws `text` centered on its ink at `center`, moved down by `offset` and squashed vertically
/// by `yScale` for the drum.
func drawText(_ text: String, _ font: CTFont, _ color: CGColor, center: CGPoint,
              offset: CGFloat = 0, yScale: CGFloat = 1, ctx: CGContext) {
    guard yScale > 0.001 else { return }
    let l = line(text, font, color)
    let ink = CTLineGetBoundsWithOptions(l, .useGlyphPathBounds)
    ctx.saveGState()
    ctx.translateBy(x: center.x, y: center.y + offset)
    ctx.scaleBy(x: 1, y: -yScale)
    ctx.textPosition = CGPoint(x: -ink.midX, y: -ink.midY)
    CTLineDraw(l, ctx)
    ctx.restoreGState()
}

/// Draws a line with its baseline at `point`, in top-left coordinates.
func drawLine(_ l: CTLine, at point: CGPoint, ctx: CGContext) {
    ctx.saveGState()
    ctx.translateBy(x: point.x, y: point.y)
    ctx.scaleBy(x: 1, y: -1)
    ctx.textPosition = .zero
    CTLineDraw(l, ctx)
    ctx.restoreGState()
}

// MARK: - Output

func makeContext(_ size: CGSize) -> CGContext {
    // No alpha channel: the App Store rejects transparency.
    let ctx = CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8,
                        bytesPerRow: Int(size.width) * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                        bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    ctx.setShouldSmoothFonts(false)
    ctx.interpolationQuality = .high
    return ctx
}

let args = CommandLine.arguments
guard args.count >= 3, let tpl = templates[args[2]] else {
    FileHandle.standardError.write("usage: render png|video header|search|search-video|universal [out.png]\n".data(using: .utf8)!)
    exit(1)
}

switch args[1] {
case "png":
    let ctx = makeContext(tpl.output)
    draw(stillFrame(seconds: stillSeconds[args[2]] ?? 60), tpl, in: ctx)
    let url = URL(fileURLWithPath: args[3]) as CFURL
    let dest = CGImageDestinationCreateWithURL(url, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(dest, ctx.makeImage()!, nil)
    CGImageDestinationFinalize(dest)
case "video":
    // Raw RGBX frames at 30 fps on stdout, top row first.
    let fps: CGFloat = 30
    let count = Int((videoDuration * fps).rounded())
    let ctx = makeContext(tpl.output)
    let bytes = ctx.bytesPerRow * ctx.height
    for i in 0..<count {
        draw(frame(at: CGFloat(i) / fps), tpl, in: ctx)
        FileHandle.standardOutput.write(Data(bytesNoCopy: ctx.data!, count: bytes, deallocator: .none))
    }
default:
    exit(1)
}
