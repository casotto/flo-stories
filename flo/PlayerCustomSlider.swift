//
//  CustomSlider.swift
//  flo
//
//  Created by rizaldy on 05/06/24.
//

import SwiftUI

struct PlayerCustomSlider: View {
  var isMediaLoading: Bool = false

  @Binding var isSeeking: Bool
  @Binding var value: Double

  @State private var tempValue: Double = 0.0

  var range: ClosedRange<Double>
  var onEnded: (Double) -> Void

  var body: some View {
    GeometryReader { geometry in
      let clampedValue = min(max(self.value, self.range.lowerBound), self.range.upperBound)
      let span = self.range.upperBound - self.range.lowerBound
      let normalized: CGFloat = {
        guard span.isFinite, span != 0 else { return 0 }
        let v = (clampedValue - self.range.lowerBound) / span
        guard v.isFinite else { return 0 }
        return CGFloat(min(max(v, 0), 1))
      }()
      let safeWidth: CGFloat = (geometry.size.width.isFinite && geometry.size.width > 0) ? geometry.size.width : 0
      let clampedTemp = min(max(self.tempValue, self.range.lowerBound), self.range.upperBound)
      let normalizedSeeking: CGFloat = {
        guard span.isFinite, span != 0 else { return 0 }
        let v = (clampedTemp - self.range.lowerBound) / span
        guard v.isFinite else { return 0 }
        return CGFloat(min(max(v, 0), 1))
      }()
      let shown = isSeeking ? normalizedSeeking : normalized
      // The bar is drawn thin, but the touch area is the whole 44 pt row (Apple's
      // minimum target): it was 20 pt and hard to catch with a thumb.
      ZStack(alignment: .leading) {
        Capsule()
          .foregroundColor(Color.gray.opacity(0.8))
          .frame(height: isSeeking ? 10 : 5)

        Capsule()
          .foregroundColor(Color.white)
          .frame(width: shown * safeWidth, height: isSeeking ? 10 : 5)
          .opacity(isMediaLoading ? 0 : 1)

        // A thumb while dragging shows exactly where the seek will land.
        Circle()
          .foregroundColor(.white)
          .frame(width: 18, height: 18)
          .shadow(color: .black.opacity(0.25), radius: 2, y: 1)
          .offset(x: shown * safeWidth - 9)
          .opacity(isSeeking && !isMediaLoading ? 1 : 0)
      }
      .frame(maxHeight: .infinity)
      .animation(.easeOut(duration: 0.12), value: isSeeking)
      .contentShape(Rectangle())
      // High priority: the player's swipe-down-to-close drag must not steal a seek that
      // starts on the bar. minimumDistance 0: a tap seeks too.
      .highPriorityGesture(
        DragGesture(minimumDistance: 0)
          .onChanged { gesture in
            guard safeWidth > 0 else { return }
            let raw = Double(gesture.location.x / safeWidth)
            guard raw.isFinite else { return }
            let newValue = self.range.lowerBound + raw * span
            let clamped = min(max(newValue, self.range.lowerBound), self.range.upperBound)
            guard clamped.isFinite else { return }
            self.tempValue = clamped
            self.isSeeking = true
          }.onEnded { gesture in
            guard safeWidth > 0 else { self.isSeeking = false; return }
            let raw = Double(gesture.location.x / safeWidth)
            guard raw.isFinite else { self.isSeeking = false; return }
            var newValue = self.range.lowerBound + raw * span
            newValue = min(max(newValue, self.range.lowerBound), self.range.upperBound)
            guard newValue.isFinite else { self.isSeeking = false; return }
            onEnded(newValue)
            self.isSeeking = false
          }
      )
      .accessibilityElement()
      .accessibilityIdentifier("player.seekBar")
      .accessibilityLabel("Position")
      .accessibilityValue("\(Int((normalized * 100).rounded())) percent")
      .accessibilityAdjustableAction { direction in
        let step = span / 20
        let next = direction == .increment ? clampedValue + step : clampedValue - step
        onEnded(min(max(next, range.lowerBound), range.upperBound))
      }
    }
    .frame(height: 44)
  }
}

struct CustomSliders_Previews: PreviewProvider {
  static var previews: some View {
    PreviewWrapper()
  }

  struct PreviewWrapper: View {
    @State private var value: Double = 0.30
    @State private var isSeeking: Bool = false

    var body: some View {
      ZStack {
        Color.accent
        HStack {
          PlayerCustomSlider(isSeeking: $isSeeking, value: $value, range: 0...1) { value in
            self.value = value
          }
        }.padding()
      }.ignoresSafeArea()
    }
  }
}
