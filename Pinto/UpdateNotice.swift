import Foundation

/// アップデート後の初回起動時に表示する更新内容。
struct UpdateNotice: Equatable {
  static let releaseNotesURL = releaseNotesURL(
    localization: Bundle.main.preferredLocalizations.first)

  static func releaseNotesURL(localization: String?) -> URL {
    let page = localization == "ja" ? "releases.html" : "en/releases.html"
    return URL(string: "https://tomo1227.github.io/pinto-support/\(page)")!
  }

  /// バージョンごとの更新内容。リリース時に追記し、英訳も登録する。記載のないバージョンでは通知しない。
  static let releases: [String: [String]] = [
    "2.3.2": [
      String(localized: "ホールドを自動検出の精度を向上させました。"),
      String(localized: "新しいバージョンが公開されたときに、アップデートをお知らせするようにしました。"),
    ],
    "2.3.1": [
      String(localized: "編集画面で写真を拡大したときの引っかかりを減らしました。"),
      String(localized: "ピンチで写真の大きさを変えるときの表示を軽くしました。"),
      String(localized: "スライダーの操作は、ドラッグ1回分を「元に戻す」1回で取り消せるようになりました。"),
      String(localized: "ラクガキを長く描いても重くなりにくくしました。"),
      String(localized: "撮影した写真を登録画面に表示するまでの時間を短くしました。"),
      String(localized: "長辺が4096ピクセルを超える写真は、登録するときに4096ピクセルへ縮小するようになりました。"),
    ],
    "2.3.0": [
      String(localized: "「二段」「初段」「1級」〜「6級」のスタンプを追加しました。"),
      String(localized: "iOS 27以降で、ホールドの自動検出の準備が進まないことがある不具合を修正しました。"),
    ],
  ]

  let version: String
  let changes: [String]

  var message: String { changes.map { String(localized: "・\($0)") }.joined(separator: "\n") }
}

/// 最後に確認したバージョンを記録し、アップデートされたかを判定する。
struct UpdateNoticeStore {
  static let versionKey = "lastSeenVersion"

  var defaults: UserDefaults = .standard
  var currentVersion =
    Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
  var releases = UpdateNotice.releases

  /// 通知すべき更新内容を返す。通知が不要なら、その場で現在のバージョンを記録する。
  ///
  /// バージョンを記録していなかった版からの更新は、`hasExistingData` で新規インストールと区別する。
  func pendingNotice(hasExistingData: Bool) -> UpdateNotice? {
    let updated: Bool
    if let lastSeen = defaults.string(forKey: Self.versionKey) {
      updated = lastSeen.compare(currentVersion, options: .numeric) == .orderedAscending
    } else {
      updated = hasExistingData
    }
    guard updated, let changes = releases[currentVersion] else {
      markSeen()
      return nil
    }
    return UpdateNotice(version: currentVersion, changes: changes)
  }

  func markSeen() {
    defaults.set(currentVersion, forKey: Self.versionKey)
  }
}
