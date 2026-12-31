import Foundation

struct WallPoint: Codable, Equatable {
  var x: Double
  var y: Double

  func clamped() -> WallPoint {
    WallPoint(x: min(1, max(0, x)), y: min(1, max(0, y)))
  }
}

enum TextFamily: String, Codable, CaseIterable {
  case sans, serif, monospace
  case roundedGothic, condensed, handwritten

  var label: String {
    switch self {
    case .sans: return String(localized: "ゴシック体")
    case .serif: return String(localized: "明朝体")
    case .monospace: return String(localized: "等幅")
    case .roundedGothic: return String(localized: "丸ゴシック")
    case .condensed: return "Avenir Next Condensed"
    case .handwritten: return "Marker Felt"
    }
  }
}

struct MarkStyle: Codable, Equatable {
  static let fontSizeRange: ClosedRange<Double> = 6...240

  var color = "#202522"
  var width = 8.0
  var outlineColor = "#FFFEFA"
  var outlineWidth = 0.0
  var fontSize = 40.0
  var fontWeight = 600
  var fontFamily: TextFamily = .sans
  var fontItalic: Bool? = nil

  var outlinedWidth: Double { width + outlineWidth * 2 }

  var isBold: Bool {
    get { fontWeight >= 700 }
    set { fontWeight = newValue ? 700 : 400 }
  }

  var isItalic: Bool {
    get { fontItalic == true }
    set { fontItalic = newValue }
  }
}

enum HoldShape: String, Codable, CaseIterable {
  case oval, rectangle

  var label: String {
    switch self {
    case .oval: return String(localized: "丸")
    case .rectangle: return String(localized: "四角")
    }
  }
}

struct Hold: Codable, Equatable, Identifiable {
  var id = UUID()
  var position: WallPoint
  // Radii are fractions of the original image, not screen points.
  var radiusX = 0.035
  var radiusY = 0.035
  var style = MarkStyle()
  var shape: HoldShape? = nil
  var rotation: Double? = nil

  var effectiveShape: HoldShape { shape ?? .oval }
  var effectiveRotation: Double { rotation ?? 0 }
}

enum WallStampKind: String, Codable, CaseIterable, Identifiable {
  case gradeNidan, gradeShodan
  case gradeKyu1, gradeKyu2, gradeKyu3, gradeKyu4, gradeKyu5, gradeKyu6
  case englishAnyFeet, japaneseKante, englishSeparateStart
  case mushroom, arrow
  case japaneseStart, japaneseGoal, japaneseCrux
  case englishStart, englishGoal, englishCrux
  case japaneseFight, englishFight
  case japaneseOneShot, japaneseOnSight, japaneseNice

  var id: Self { self }

  var title: String {
    switch self {
    case .japaneseStart: return "スタート"
    case .japaneseGoal: return "ゴール"
    case .japaneseCrux: return "核心"
    case .englishStart: return "Start"
    case .englishGoal: return "Goal"
    case .englishCrux: return "Crux"
    case .japaneseFight: return "がんば！"
    case .englishFight: return "Fight!"
    case .japaneseOneShot: return "一撃!?"
    case .japaneseOnSight: return "オンサイト!!"
    case .japaneseNice: return "ナイス!"
    case .englishAnyFeet: return "Any\nFeet"
    case .japaneseKante: return "カンテ\nあり"
    case .englishSeparateStart: return "SS"
    case .arrow: return "→"
    case .mushroom: return "🍄"
    case .gradeNidan: return "二段"
    case .gradeShodan: return "初段"
    case .gradeKyu1: return "1級"
    case .gradeKyu2: return "2級"
    case .gradeKyu3: return "3級"
    case .gradeKyu4: return "4級"
    case .gradeKyu5: return "5級"
    case .gradeKyu6: return "6級"
    }
  }

  var accessibilityLabel: String {
    switch self {
    case .arrow: return String(localized: "矢印")
    case .mushroom: return String(localized: "きのこ")
    case .englishSeparateStart: return String(localized: "セパレートスタート")
    default: return title
    }
  }

  var design: WallStampDesign {
    switch self {
    case .japaneseStart, .englishStart, .englishSeparateStart: return .pill
    case .japaneseGoal, .englishGoal: return .tag
    case .japaneseCrux, .englishCrux: return .flameFrame
    case .japaneseOneShot: return .burst
    case .japaneseFight, .englishFight: return .speech
    case .japaneseOnSight: return .comicBubble
    case .japaneseNice: return .ovalBubble
    case .englishAnyFeet: return .tag
    case .japaneseKante: return .speech
    case .arrow, .mushroom: return .none
    case .gradeNidan, .gradeShodan: return .pill
    case .gradeKyu1, .gradeKyu2, .gradeKyu3, .gradeKyu4, .gradeKyu5, .gradeKyu6:
      return .pill
    }
  }

  var color: String {
    switch self {
    case .japaneseStart, .englishStart, .arrow: return "#2589C7"
    case .japaneseGoal, .englishGoal, .mushroom: return "#E55050"
    case .japaneseCrux, .englishCrux: return "#F29B38"
    case .japaneseFight, .englishFight, .japaneseOneShot: return "#F2D13D"
    case .japaneseOnSight: return "#168C81"
    case .japaneseNice: return "#E66C79"
    case .englishAnyFeet, .englishSeparateStart: return "#2589C7"
    case .japaneseKante: return "#7654A6"
    case .gradeNidan, .gradeShodan: return "#3A4652"
    case .gradeKyu1, .gradeKyu2: return "#F7F5EF"
    case .gradeKyu3, .gradeKyu4: return "#F2D13D"
    case .gradeKyu5, .gradeKyu6: return "#2589C7"
    }
  }

  var usesDarkText: Bool {
    self == .japaneseFight || self == .englishFight || self == .japaneseOneShot
      || self == .japaneseCrux || self == .englishCrux
      || self == .gradeKyu1 || self == .gradeKyu2 || self == .gradeKyu3 || self == .gradeKyu4
  }

  /// 小さな濃色の漢字は縁取るとつぶれるため、文字の縁取りを省く。
  var outlinesText: Bool {
    switch self {
    case .gradeKyu1, .gradeKyu2, .gradeKyu3, .gradeKyu4: return false
    default: return true
    }
  }

  var outlineColor: String {
    switch self {
    case .japaneseCrux, .englishCrux: return "#A64026"
    case .gradeKyu1, .gradeKyu2: return "#1C2732"
    default: return usesDarkText ? "#7C5B0A" : "#1C2732"
    }
  }
}

enum WallStampDesign: Hashable {
  case none, burst, pill, tag, speech, comicBubble, ovalBubble, flameFrame
}

struct WallStamp: Codable, Equatable, Identifiable {
  static let sizeRange: ClosedRange<Double> = 18...240

  var id = UUID()
  var position: WallPoint
  var kind: WallStampKind
  var size = 56.0
  var rotation: Double? = nil

  var effectiveRotation: Double { rotation ?? 0 }
}

struct WallText: Codable, Equatable, Identifiable {
  var id = UUID()
  var position: WallPoint
  var text: String
  var style = MarkStyle()
  var rotation: Double? = nil

  var effectiveRotation: Double { rotation ?? 0 }
}

struct WallDoodle: Codable, Equatable, Identifiable {
  var id = UUID()
  var points: [WallPoint]
  var color: String
  var width: Double
}

struct WallContent: Codable, Equatable {
  static let defaultLineStyle = MarkStyle(
    color: "#F2D13D", width: 8, outlineColor: "#202522", outlineWidth: 0)
  static let defaultRouteNumberSize = 13.0
  static let defaultStampSize = 56.0

  var name: String
  var japaneseGrade = ""
  var vGrade = ""
  var gymName = ""
  var author = ""
  var notes = ""
  var tags: Set<String> = []
  var autoDetectHolds = true
  var allowEllipses = true
  var showLines = true
  var showRouteNumbers: Bool? = nil
  var holds: [Hold] = []
  var texts: [WallText] = []
  var stamps: [WallStamp]? = nil
  var doodles: [WallDoodle]? = nil
  var route: [UUID] = []
  var routeNumberSize: Double? = nil
  var routeNumberColor: String? = nil
  var holdStyle = MarkStyle()
  var newHoldShape: HoldShape? = nil
  var textStyle = MarkStyle(color: "#FFFEFA")
  var lineStyle = defaultLineStyle

  var effectiveRouteNumberSize: Double { routeNumberSize ?? Self.defaultRouteNumberSize }
  var effectiveShowRouteNumbers: Bool { showRouteNumbers ?? true }

  func locksHoldAspectRatio(_ hold: Hold) -> Bool {
    hold.effectiveShape == .oval && !allowEllipses
  }

  mutating func removeHold(_ id: UUID) {
    holds.removeAll { $0.id == id }
    route.removeAll { $0 == id }
  }

  mutating func removeStamp(_ id: UUID) {
    stamps?.removeAll { $0.id == id }
  }

  var grade: String {
    [japaneseGrade, vGrade].filter { !$0.isEmpty }.joined(separator: " · ")
  }

  var displayGrade: String {
    [WallCatalog.displayName(japaneseGrade), vGrade].filter { !$0.isEmpty }
      .joined(separator: " · ")
  }
}

struct WallDocument: Codable, Identifiable, Equatable {
  var version = 1
  var id = UUID()
  var createdAt = Date()
  var updatedAt = Date()
  var imageData: Data
  var content: WallContent

  var metadata: WallMetadata {
    WallMetadata(
      version: version, id: id, createdAt: createdAt, updatedAt: updatedAt, content: content)
  }
}

struct WallMetadata: Codable, Identifiable, Equatable {
  var separatePhoto: Bool? = true
  let version: Int
  let id: UUID
  let createdAt: Date
  let updatedAt: Date
  let content: WallContent

  func document(with imageData: Data) -> WallDocument {
    WallDocument(
      version: version, id: id, createdAt: createdAt, updatedAt: updatedAt,
      imageData: imageData, content: content)
  }
}

enum LibrarySort: String, CaseIterable {
  case createdAt, updatedAt, name

  var label: String {
    switch self {
    case .createdAt: return String(localized: "作成日が新しい順")
    case .updatedAt: return String(localized: "更新日が新しい順")
    case .name: return String(localized: "名前順")
    }
  }

  func sorted(_ walls: [WallMetadata]) -> [WallMetadata] {
    walls.sorted { lhs, rhs in
      let comparison: ComparisonResult
      switch self {
      case .createdAt:
        comparison = rhs.createdAt.compare(lhs.createdAt)
      case .updatedAt:
        comparison = rhs.updatedAt.compare(lhs.updatedAt)
      case .name:
        comparison = lhs.content.name.localizedStandardCompare(rhs.content.name)
      }
      if comparison == .orderedSame {
        return lhs.id.uuidString < rhs.id.uuidString
      }
      return comparison == .orderedAscending
    }
  }
}

struct LibraryFilters {
  var japaneseGrade = ""
  var vGrade = ""
  var tags: Set<String> = []

  var isActive: Bool {
    !japaneseGrade.isEmpty || !vGrade.isEmpty || !tags.isEmpty
  }

  func matches(_ content: WallContent, search: String) -> Bool {
    guard japaneseGrade.isEmpty || content.japaneseGrade == japaneseGrade,
      vGrade.isEmpty || content.vGrade == vGrade
    else { return false }

    for (_, options) in WallCatalog.tagGroups {
      let selected = tags.intersection(options)
      if !selected.isEmpty, selected.isDisjoint(with: content.tags) { return false }
    }

    guard !search.isEmpty else { return true }
    return [
      content.name, content.grade, content.gymName, content.author,
      content.notes, content.tags.sorted().joined(separator: " "),
      content.displayGrade,
      content.tags.sorted().map(WallCatalog.displayName).joined(separator: " "),
    ]
    .joined(separator: " ").localizedCaseInsensitiveContains(search)
  }
}

struct EditHistory<Value: Equatable> {
  private(set) var past: [Value] = []
  private(set) var future: [Value] = []

  mutating func record(_ oldValue: Value, replacing newValue: Value) {
    guard oldValue != newValue else { return }
    past.append(oldValue)
    if past.count > 100 { past.removeFirst() }
    future.removeAll()
  }

  /// Removes the last step if undoing it would change nothing.
  mutating func discardUnchangedStep(_ current: Value) {
    if past.last == current { past.removeLast() }
  }

  mutating func undo(_ current: Value) -> Value? {
    guard let previous = past.popLast() else { return nil }
    future.append(current)
    return previous
  }

  mutating func redo(_ current: Value) -> Value? {
    guard let next = future.popLast() else { return nil }
    past.append(current)
    return next
  }
}

/// グレードとタグの値は編集データに保存されるため、言語によらず日本語のまま扱う。
/// 画面に表示するときだけ `displayName` で翻訳する。
enum WallCatalog {
  static func displayName(_ value: String) -> String {
    value.isEmpty ? "" : Bundle.main.localizedString(forKey: value, value: value, table: nil)
  }

  static let japaneseGrades = [
    "10級", "9級", "8級", "7級", "6級", "5級", "4級", "3級", "2級", "1級",
    "初段", "二段", "三段", "四段", "五段", "六段",
  ]
  static let vGrades = (0...17).map { "V\($0)" }
  static let tagGroups: [(String, [String])] = [
    ("ホールド", ["カチ", "ガバ", "スローパー", "ハリボテ"]),
    (
      "ムーブ",
      [
        "ダイアゴナル", "キョン", "ヒールフック", "トゥフック", "フラッギング",
        "ステミング", "ランジ", "レイバック", "ハイステップ", "クロス", "デッドポイント",
        "手に足", "ニーバ", "マントル", "サイファー", "スメアリング", "マッチ",
        "フィギュア4", "ガストン", "おくり",
      ]
    ),
    ("タイプ", ["スラブ", "オーバーハング", "垂壁", "ルーフ"]),
  ]
  static let colors = [
    "#202522", "#FFFEFA", "#FF1744", "#FF9100",
    "#F4FF00", "#39FF14", "#00D9FF", "#D500F9",
  ]
}
