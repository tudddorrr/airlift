import SwiftUI

struct MarqueeText: View {
    let text: String
    let font: Font
    let color: Color
    let lineHeight: CGFloat

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var measuredWidth: CGFloat = 0
    @State private var containerWidth: CGFloat = 0
    @State private var offset: CGFloat = 0
    @State private var scrolling = false
    @State private var cycleTask: Task<Void, Never>?

    var body: some View {
        GeometryReader { geo in
            let width = geo.size.width
            ZStack(alignment: .leading) {
                if scrolling {
                    Text(text)
                        .font(font)
                        .foregroundColor(color)
                        .fixedSize(horizontal: true, vertical: false)
                        .offset(x: -offset)
                } else {
                    Text(text)
                        .font(font)
                        .foregroundColor(color)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                Text(text)
                    .font(font)
                    .fixedSize(horizontal: true, vertical: false)
                    .opacity(0)
                    .onGeometryChange(for: CGFloat.self) { proxy in
                        proxy.size.width
                    } action: { value in
                        if abs(value - measuredWidth) > 0.5 {
                            measuredWidth = value
                            updateCycle()
                        }
                    }
            }
            .frame(width: width, alignment: .leading)
            .clipped()
            .onAppear {
                containerWidth = width
                updateCycle()
            }
            .onChange(of: width) { _, newWidth in
                containerWidth = newWidth
                updateCycle()
            }
        }
        .frame(height: lineHeight)
        .onDisappear { cycleTask?.cancel() }
    }

    private func updateCycle() {
        cycleTask?.cancel()
        scrolling = false
        offset = 0

        let overflow = measuredWidth - containerWidth
        guard overflow > 1, !reduceMotion else { return }

        let duration = max(0.9, Double(overflow) / 26.0)
        cycleTask = Task { @MainActor in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 1_200_000_000)
                guard !Task.isCancelled else { return }
                scrolling = true
                withAnimation(.linear(duration: duration)) { offset = overflow }
                try? await Task.sleep(nanoseconds: UInt64((duration + 1.4) * 1_000_000_000))
                guard !Task.isCancelled else { return }
                withAnimation(.easeInOut(duration: 0.35)) { offset = 0 }
                try? await Task.sleep(nanoseconds: 500_000_000)
                guard !Task.isCancelled else { return }
                scrolling = false
            }
        }
    }
}
