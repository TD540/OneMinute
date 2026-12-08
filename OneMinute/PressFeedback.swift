//
//  PressFeedback.swift
//  OneMinute
//

import SwiftUI

extension View {
    /// Feedback for a view that fills the screen and acts as one big button. While pressed, the
    /// view sinks a little and tilts away under the finger, like a card pressed off-center, with
    /// a soft glow at the fingertip.
    ///
    /// - Parameters:
    ///   - press: Where the finger is, in the view's coordinates, or `nil` when not pressed.
    ///   - glow: The color of the light under the finger.
    func pressFeedback(at press: CGPoint?, glow: Color) -> some View {
        modifier(PressFeedback(press: press, glow: glow))
    }
}

private struct PressFeedback: ViewModifier {
    var press: CGPoint?
    var glow: Color

    /// Where the finger was last, so the glow and tilt fade out in place after it lifts.
    @State private var lastPress = CGPoint.zero
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var isPressed: Bool { press != nil }

    func body(content: Content) -> some View {
        content
            .overlay {
                // Light under the fingertip, brightening what's below it.
                Circle()
                    .fill(RadialGradient(colors: [glow.opacity(0.45), glow.opacity(0)], center: .center, startRadius: 0, endRadius: 180))
                    .frame(width: 360, height: 360)
                    .position(lastPress)
                    .opacity(isPressed ? 1 : 0)
                    .blendMode(.plusLighter)
                    .allowsHitTesting(false)
            }
            // Rounded like the display, so the corners show as the view sinks.
            .clipShape(ConcentricRectangle())
            .visualEffect { [lastPress, isPressed, reduceMotion] content, proxy in
                // How far off-center the finger is, from -1 to 1 on each axis; zero once released,
                // so the tilt springs back to flat.
                let pull = isPressed && !reduceMotion ? 1.0 : 0.0
                let x = (lastPress.x / max(proxy.size.width, 1) - 0.5) * 2 * pull
                let y = (lastPress.y / max(proxy.size.height, 1) - 0.5) * 2 * pull
                let maxTilt = 10.0
                return content
                    .scaleEffect(isPressed ? 0.95 : 1)
                    // Tilt the side under the finger away, one axis at a time so both animate smoothly.
                    .rotation3DEffect(.degrees(-y * maxTilt), axis: (x: 1, y: 0, z: 0), perspective: 0.4)
                    .rotation3DEffect(.degrees(x * maxTilt), axis: (x: 0, y: 1, z: 0), perspective: 0.4)
            }
            .animation(.spring(duration: 0.35, bounce: 0.4), value: isPressed)
            .animation(.interactiveSpring, value: lastPress)
            .onChange(of: press, initial: true) {
                if let press { lastPress = press }
            }
            .sensoryFeedback(.impact(flexibility: .soft, intensity: 0.6), trigger: isPressed) { _, pressed in pressed }
    }
}

#Preview("Pressed top right") {
    Text("12")
        .font(.system(size: 200, weight: .semibold))
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.green)
        .pressFeedback(at: CGPoint(x: 330, y: 120), glow: .white)
        .ignoresSafeArea()
}
