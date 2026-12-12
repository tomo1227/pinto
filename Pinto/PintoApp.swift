import SwiftUI

#if DEBUG
  import Darwin
  import OSLog
#endif

@main
@MainActor
struct PintoApp: App {
  @StateObject private var store = WallStore()

  var body: some Scene {
    WindowGroup {
      rootView
        .environmentObject(store)
        .tint(Color.accentColor)
        #if DEBUG
          .overlay(alignment: .topTrailing, content: debugMemoryOverlay)
        #endif
    }
  }

  @ViewBuilder
  private var rootView: some View {
    #if DEBUG
      if ProcessInfo.processInfo.environment["PINTO_IMAGE_EXPORT_UI_TEST"] == "1",
        ProcessInfo.processInfo.environment["PINTO_MODEL_DOWNLOAD_UI_TEST"] == nil
      {
        DebugImageExportScene()
      } else {
        appStartup
      }
    #else
      appStartup
    #endif
  }

  @ViewBuilder
  private var appStartup: some View {
    if #available(iOS 27, *) {
      ModelPreparationView()
    } else {
      StartupView()
    }
  }

  #if DEBUG
    @ViewBuilder
    private func debugMemoryOverlay() -> some View {
      if ProcessInfo.processInfo.arguments.contains("-PintoMemoryCheck") {
        DebugMemoryBadge()
          .padding(8)
          .allowsHitTesting(false)
          .accessibilityHidden(true)
      }
    }
  #endif
}

private struct ModelPreparationActionKey: EnvironmentKey {
  static let defaultValue: (() -> Void)? = nil
}

extension EnvironmentValues {
  var requestModelPreparation: (() -> Void)? {
    get { self[ModelPreparationActionKey.self] }
    set { self[ModelPreparationActionKey.self] = newValue }
  }
}

@available(iOS 27, *)
private struct ModelPreparationView: View {
  @Environment(\.scenePhase) private var scenePhase
  @State private var progress = ProgressManager(totalCount: 100)
  @State private var ready = false
  @State private var error: String?
  @State private var presented = false
  @State private var attempt = 0

  private var showingPreparation: Bool {
    presented && !ready
  }

  var body: some View {
    content
      .environment(
        \.requestModelPreparation,
        {
          if ready {
            ready = false
            attempt += 1
          }
          presented = true
        }
      )
      .allowsHitTesting(!showingPreparation)
      .accessibilityHidden(showingPreparation)
      .overlay {
        if showingPreparation {
          ModelDownloadScreen(
            progress: progress.fractionCompleted, error: error,
            retry: { attempt += 1 }, dismiss: { presented = false })
        }
      }
      .task(id: ModelPreparationTaskID(phase: scenePhase, attempt: attempt)) {
        guard scenePhase == .active else { return }
        await prepare()
      }
  }

  @ViewBuilder
  private var content: some View {
    #if DEBUG
      if ProcessInfo.processInfo.environment["PINTO_IMAGE_EXPORT_UI_TEST"] == "1" {
        DebugImageExportScene()
      } else {
        StartupView()
      }
    #else
      StartupView()
    #endif
  }

  private func prepare() async {
    #if DEBUG
      if let testMode = ProcessInfo.processInfo.environment["PINTO_MODEL_DOWNLOAD_UI_TEST"] {
        progress = ProgressManager(totalCount: 100)
        error = nil
        ready = false
        if testMode == "failure" && attempt == 0 {
          error = "テスト用の接続エラー"
        } else if testMode == "ready" {
          ready = true
          presented = false
        } else {
          progress.complete(count: 42)
          do {
            try await Task.sleep(for: .seconds(60))
          } catch is CancellationError {
          } catch {
            self.error = error.localizedDescription
          }
        }
        return
      }
    #endif
    let request = HoldDetection.assetRequest()
    let status = await request.assetStatus
    guard !Task.isCancelled else { return }
    if status == .ready {
      ready = true
      presented = false
      error = nil
      return
    }
    progress = ProgressManager(totalCount: 100)
    error = nil
    ready = false
    do {
      try await request.downloadAssets(progress: progress.subprogress(assigningCount: 100))
      guard !Task.isCancelled else { return }
      ready = true
      presented = false
    } catch is CancellationError {
    } catch {
      guard !Task.isCancelled else { return }
      ready = false
      self.error = error.localizedDescription
    }
  }
}

private struct ModelPreparationTaskID: Equatable {
  let phase: ScenePhase
  let attempt: Int
}

private struct ModelDownloadScreen: View {
  let progress: Double
  let error: String?
  let retry: () -> Void
  let dismiss: () -> Void

  var body: some View {
    ZStack {
      Color.black.opacity(0.35).ignoresSafeArea()
      GeometryReader { geometry in
        ScrollView {
          content
            .padding(32)
            .frame(maxWidth: 420)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 24))
            .frame(maxWidth: .infinity, minHeight: max(0, geometry.size.height - 48))
        }
        .scrollBounceBehavior(.basedOnSize)
        .padding(24)
      }
    }
  }

  private var content: some View {
    VStack(spacing: 24) {
      Image(systemName: error == nil ? "arrow.down.circle" : "exclamationmark.triangle")
        .font(.system(size: 48, weight: .light))
        .foregroundStyle(Color.accentColor)
        .accessibilityHidden(true)
      VStack(spacing: 10) {
        Text(error == nil ? "アプリの準備中" : "ダウンロードできませんでした")
          .font(.title2.bold())
        Text(
          error == nil
            ? "必要なデータをダウンロードしています。"
            : "インターネット接続を確認して、もう一度お試しください。"
        )
        .foregroundStyle(.secondary)
        .multilineTextAlignment(.center)
        if let error {
          Text(error)
            .font(.caption)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
        }
      }
      if error == nil {
        VStack(spacing: 8) {
          ProgressView(value: progress)
          Text(progress, format: .percent.precision(.fractionLength(0)))
            .font(.subheadline.monospacedDigit())
            .foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("ダウンロードの進行状況")
        .accessibilityValue(progress.formatted(.percent.precision(.fractionLength(0))))
        .accessibilityIdentifier("model-download-progress")
      } else {
        Button("再試行", action: retry)
          .buttonStyle(.borderedProminent)
      }
      Button("あとで", action: dismiss)
        .font(.subheadline)
      if error == nil {
        Text("「あとで」を押しても、ダウンロードは続きます。")
          .font(.caption)
          .foregroundStyle(.secondary)
          .multilineTextAlignment(.center)
      }
      Text("準備が完了したら、もう一度タップしてください。")
        .font(.caption)
        .foregroundStyle(.secondary)
        .multilineTextAlignment(.center)
    }
  }
}

private struct StartupView: View {
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var finished = false
  @State private var routeDrawn = false

  private var showingIntro: Bool { !reduceMotion && !finished }

  var body: some View {
    LibraryView()
      .allowsHitTesting(!showingIntro)
      .accessibilityHidden(showingIntro)
      .overlay {
        if showingIntro {
          ZStack {
            Color("LaunchBackground")
            Image("PintoWordmark")
              .foregroundStyle(Color(uiColor: .label))
              .accessibilityLabel("Pinto")
            StartupRoute(drawn: routeDrawn)
              .offset(y: 62)
              .accessibilityHidden(true)
          }
          .ignoresSafeArea()
          .transition(.opacity)
        }
      }
      .task(id: reduceMotion) {
        guard !finished else { return }
        if reduceMotion {
          finished = true
          return
        }
        try? await Task.sleep(for: .milliseconds(120))
        guard !Task.isCancelled else { return }
        withAnimation(.easeInOut(duration: 0.65)) { routeDrawn = true }
        try? await Task.sleep(for: .milliseconds(980))
        guard !Task.isCancelled else { return }
        withAnimation(.easeOut(duration: 0.22)) { finished = true }
      }
  }
}

private struct StartupRoute: View {
  let drawn: Bool
  private let holds = [
    CGPoint(x: 8, y: 29), CGPoint(x: 40, y: 12),
    CGPoint(x: 72, y: 23), CGPoint(x: 108, y: 5),
  ]

  var body: some View {
    ZStack(alignment: .topLeading) {
      Path { path in path.addLines(holds) }
        .trim(from: 0, to: drawn ? 1 : 0)
        .stroke(
          Color.accentColor, style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round)
        )
      ForEach(holds.indices, id: \.self) { index in
        Circle()
          .fill(Color.accentColor)
          .frame(width: 8, height: 8)
          .position(holds[index])
          .opacity(drawn ? 1 : 0)
          .animation(.easeOut(duration: 0.15).delay(Double(index) * 0.17), value: drawn)
      }
    }
    .frame(width: 116, height: 34)
  }
}

#Preview("Pinto") {
  LibraryView().environmentObject(WallStore())
}

#if DEBUG
  struct DebugMemorySample {
    static let budgetMB: UInt64 = 300
    private static let budgetBytes = budgetMB * 1_000_000
    let current: UInt64
    let peak: UInt64

    var exceedsBudget: Bool { peak > Self.budgetBytes }

    static func read() -> Self? {
      var info = task_vm_info_data_t()
      let capacity = MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size
      var count = mach_msg_type_number_t(capacity)
      let result = withUnsafeMutablePointer(to: &info) { pointer in
        pointer.withMemoryRebound(to: integer_t.self, capacity: capacity) {
          task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
        }
      }

      // Older kernels can return a shorter struct; don't treat a missing peak as zero.
      guard result == KERN_SUCCESS,
        let peakOffset = MemoryLayout<task_vm_info_data_t>.offset(
          of: \.ledger_phys_footprint_peak),
        Int(count) * MemoryLayout<integer_t>.size >= peakOffset + MemoryLayout<Int64>.size,
        info.ledger_phys_footprint_peak > 0
      else { return nil }
      return Self(
        current: info.phys_footprint,
        peak: max(info.phys_footprint, UInt64(info.ledger_phys_footprint_peak)))
    }
  }

  private struct DebugMemoryBadge: View {
    private static let logger = Logger(subsystem: "com.tomokiota.pinto", category: "MemoryCheck")
    @State private var sample: DebugMemorySample?
    @State private var didWarn = false

    var body: some View {
      Group {
        if let sample {
          Text(
            "RAM \(megabytes(sample.current)) MB · Peak \(megabytes(sample.peak))"
              + " / \(DebugMemorySample.budgetMB) MB" + (sample.exceedsBudget ? " ⚠" : ""))
        } else {
          Text("RAM: 計測不可")
        }
      }
      .font(.caption2.monospacedDigit())
      .padding(6)
      .foregroundStyle(.white)
      .background(
        sample?.exceedsBudget == true ? Color.red : Color.black.opacity(0.8), in: Capsule()
      )
      .task {
        while !Task.isCancelled {
          sample = DebugMemorySample.read()
          if let sample, sample.exceedsBudget, !didWarn {
            didWarn = true
            Self.logger.warning(
              "Debug memory budget exceeded: peak \(sample.peak, privacy: .public) bytes")
          }
          do {
            try await Task.sleep(for: .seconds(1))
          } catch is CancellationError {
            return
          } catch {
            Self.logger.error(
              "Memory checks stopped: \(error.localizedDescription, privacy: .public)")
            return
          }
        }
      }
    }

    private func megabytes(_ bytes: UInt64) -> String {
      (Double(bytes) / 1_000_000).formatted(.number.precision(.fractionLength(1)))
    }
  }
#endif
