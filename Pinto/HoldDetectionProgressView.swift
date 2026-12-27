import SwiftUI

struct HoldDetectionProgressView: View {
  let progress: HoldModelProgress

  var body: some View {
    TimelineView(.periodic(from: .now, by: 0.25)) { _ in
      ZStack {
        Color.black.opacity(0.35).ignoresSafeArea()
        VStack(spacing: 16) {
          let phase = progress.phase
          status(phase)
          if phase != nil {
            Button("簡易検出で続ける") { progress.skipWaiting() }
              .buttonStyle(.bordered)
            Text("準備はこのまま続き、完了後は通常の検出に切り替わります。")
              .font(.caption)
              .foregroundStyle(.secondary)
              .multilineTextAlignment(.center)
          }
        }
        .padding(32)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 24))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("hold-detection-progress")
        .padding(.horizontal, 24)
      }
    }
  }

  @ViewBuilder
  private func status(_ phase: HoldModelProgress.Phase?) -> some View {
    switch phase {
    case .downloading(let fraction) where fraction > 0:
      ProgressView(value: fraction) {
        Text("検出用データをダウンロード中…")
      } currentValueLabel: {
        Text(fraction, format: .percent.precision(.fractionLength(0))).monospacedDigit()
      }
      .accessibilityIdentifier("model-download-progress")
    case .downloading:
      ProgressView("ダウンロードの開始を待っています…")
    case .warmingUp:
      ProgressView("検出の準備をしています…")
    case nil:
      ProgressView("処理中…")
      Text("初回は時間がかかる場合があります")
        .font(.footnote)
        .foregroundStyle(.secondary)
        .multilineTextAlignment(.center)
    }
  }
}
