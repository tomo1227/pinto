import OSLog
import SwiftUI

/// サポートサイトに置いた最低バージョンと比べ、アップデートが必要かを判定する。
struct AppUpdateCheck {
  static let appStoreURL = URL(string: "https://apps.apple.com/app/id6838287161")!
  static let requirementURL = URL(
    string: "https://tomo1227.github.io/pinto-support/app-version.json")!

  private struct Requirement: Decodable {
    let minimumVersion: String
  }

  var currentVersion =
    Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
  var fetch: (URL) async throws -> Data = Self.download

  func needsUpdate() async throws -> Bool {
    let requirement = try JSONDecoder().decode(
      Requirement.self, from: try await fetch(Self.requirementURL))
    return currentVersion.compare(requirement.minimumVersion, options: .numeric)
      == .orderedAscending
  }

  private static func download(_ url: URL) async throws -> Data {
    #if DEBUG
      if let version = ProcessInfo.processInfo.environment["PINTO_MINIMUM_VERSION_UI_TEST"] {
        return try JSONEncoder().encode(["minimumVersion": version])
      }
    #endif
    let (data, response) = try await URLSession.shared.data(
      for: URLRequest(url: url, timeoutInterval: 10))
    guard (response as? HTTPURLResponse)?.statusCode == 200 else {
      throw URLError(.badServerResponse)
    }
    return data
  }
}

extension View {
  /// `isAllowed` が false の間は表示を待ち、ほかの画面やアラートと重ならないようにする。
  func appUpdatePrompt(isAllowed: Bool) -> some View {
    modifier(AppUpdatePrompt(isAllowed: isAllowed))
  }
}

private struct AppUpdatePrompt: ViewModifier {
  private static let logger = Logger(subsystem: "com.tomokiota.pinto", category: "AppUpdate")

  let isAllowed: Bool
  @Environment(\.openURL) private var openURL
  @Environment(\.scenePhase) private var scenePhase
  @State private var needsUpdate = false
  /// 一度閉じたら、次に起動するまで表示しない。
  @State private var dismissed = false

  private var isPresented: Binding<Bool> {
    Binding(
      get: { needsUpdate && !dismissed && isAllowed },
      set: { if !$0 { dismissed = true } })
  }

  func body(content: Content) -> some View {
    content
      .alert("アップデートしてください", isPresented: isPresented) {
        Button("App Storeを開く") { openURL(AppUpdateCheck.appStoreURL) }
        Button("あとで", role: .cancel) {}
      } message: {
        Text("お使いのバージョンは古くなっています。App Storeで最新版に更新してください。")
      }
      .task(id: scenePhase) { await check() }
  }

  private func check() async {
    guard scenePhase == .active, !dismissed else { return }
    do {
      needsUpdate = try await AppUpdateCheck().needsUpdate()
    } catch {
      // 圏外でも使えるアプリなので、確認できないときは何も表示しない。
      guard !Task.isCancelled else { return }
      Self.logger.notice("Update check failed: \(error.localizedDescription, privacy: .public)")
    }
  }
}
