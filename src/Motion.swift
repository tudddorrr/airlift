import SwiftUI

let feedbackEnterAnimation = Animation.easeOut(duration: 0.16)
let feedbackExitAnimation = Animation.easeIn(duration: 0.12)
let deviceRowDuration: TimeInterval = 0.2
let deviceRowAnimation = Animation.easeInOut(duration: deviceRowDuration)

struct ShortcutFeedback: Equatable {
    let text: String
    let shortcut: String
}

private struct FeedbackOffset: ViewModifier, Animatable {
    var x: CGFloat
    var y: CGFloat
    var opacity: Double

    var animatableData: AnimatablePair<AnimatablePair<CGFloat, CGFloat>, Double> {
        get { AnimatablePair(AnimatablePair(x, y), opacity) }
        set {
            x = newValue.first.first
            y = newValue.first.second
            opacity = newValue.second
        }
    }

    func body(content: Content) -> some View {
        content
            .offset(x: x, y: y)
            .opacity(opacity)
    }
}

private struct CollapseRow: ViewModifier, Animatable {
    var height: CGFloat
    var opacity: Double

    var animatableData: AnimatablePair<CGFloat, Double> {
        get { AnimatablePair(height, opacity) }
        set {
            height = newValue.first
            opacity = newValue.second
        }
    }

    func body(content: Content) -> some View {
        content
            .frame(height: max(0, height))
            .opacity(opacity)
            .clipped()
    }
}

func feedbackTransition(reduceMotion: Bool) -> AnyTransition {
    if reduceMotion { return .opacity }
    return .modifier(
        active: FeedbackOffset(x: 6, y: 0, opacity: 0),
        identity: FeedbackOffset(x: 0, y: 0, opacity: 1)
    )
}

func rowTransition(reduceMotion: Bool, rowHeight: CGFloat) -> AnyTransition {
    if reduceMotion { return .identity }
    return .modifier(
        active: CollapseRow(height: 0, opacity: 0),
        identity: CollapseRow(height: rowHeight, opacity: 1)
    )
}

struct PressButtonStyle: ButtonStyle {
    let enabled: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && enabled ? 0.985 : 1)
            .brightness(configuration.isPressed && enabled ? -0.04 : 0)
            .animation(.easeOut(duration: 0.08), value: configuration.isPressed)
    }
}

struct ShortcutFlashLabel: View {
    let feedback: ShortcutFeedback

    var body: some View {
        HStack(spacing: 6) {
            Text(feedback.text)
                .font(FontRamp.caption(.semibold))
                .foregroundColor(Palette.accentText)
            Text(feedback.shortcut)
                .font(FontRamp.caption())
                .foregroundColor(Palette.inkMuted)
        }
        .lineLimit(1)
        .fixedSize(horizontal: true, vertical: false)
        .padding(.horizontal, 8)
        .frame(height: 22)
        .background(RoundedRectangle(cornerRadius: 6).fill(Palette.accentSoft))
        .accessibilityElement(children: .combine)
    }
}
