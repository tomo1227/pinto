import Foundation

/// アップデート後の初回起動時に表示する更新内容。
struct UpdateNotice: Equatable {
  static let releaseNotesURL = URL(
    string: "https://tomo1227.github.io/pinto-support/releases.html")!

  /// バージョンごとの更新内容。リリース時に追記する。記載のないバージョンでは通知しない。
  static let releases: [String: [String]] = [
    "2.4.0": [
      "セパレートスタートを示す「SS」スタンプを追加しました。",
      "スタンプの文字を大きくし、縁取りをなくして読みやすくしました。",
      "グレードのスタンプ（二段・初段・1級〜6級）を一覧の先頭に移し、選びやすくしました。",
      "「Any Feet」スタンプの色を青からピンクに変更しました。",
    ],
    "2.3.2": [
      "ホールドを自動検出の精度を向上させました。",
      "新しいバージョンが公開されたときに、アップデートをお知らせするようにしました。",
    ],
    "2.3.1": [
      "編集画面で写真を拡大したときの引っかかりを減らしました。",
      "ピンチで写真の大きさを変えるときの表示を軽くしました。",
      "スライダーの操作は、ドラッグ1回分を「元に戻す」1回で取り消せるようになりました。",
      "ラクガキを長く描いても重くなりにくくしました。",
      "撮影した写真を登録画面に表示するまでの時間を短くしました。",
      "長辺が4096ピクセルを超える写真は、登録するときに4096ピクセルへ縮小するようになりました。",
    ],
    "2.3.0": [
      "「二段」「初段」「1級」〜「6級」のスタンプを追加しました。",
      "iOS 27以降で、ホールドの自動検出の準備が進まないことがある不具合を修正しました。",
    ],
  ]

  let version: String
  let changes: [String]

  var message: String { changes.map { "・\($0)" }.joined(separator: "\n") }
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
