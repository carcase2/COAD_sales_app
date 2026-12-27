import SwiftUI
import WidgetKit

// 휴대폰 홈 화면 위젯 「내 담당 현장」.
// 숫자는 앱(lib/services/home_widget_service.dart)이 App Group 에 넣어 두고,
// 앱이 꺼져 있을 때는 위젯이 같은 조건으로 Supabase 에 개수만 물어 다시 센다.

private let appGroupId = "group.com.coad.coadCustomerCalls"
private let followClosedStatusIds = "(2,3,4,5,6,22)"
private let uncalledLookbackDays = 60

struct CoadStats {
  var loggedIn: Bool
  var userName: String
  var isTeam: Bool
  var openTotal: Int?
  var uncalled: Int?
  var followToday: Int?
  var intakeToday: Int?
  var updatedAt: Date?

  static let placeholder = CoadStats(
    loggedIn: true, userName: "홍길동", isTeam: false,
    openTotal: 128, uncalled: 7, followToday: 5, intakeToday: 3, updatedAt: Date())

  static let loggedOut = CoadStats(
    loggedIn: false, userName: "", isTeam: false,
    openTotal: nil, uncalled: nil, followToday: nil, intakeToday: nil, updatedAt: nil)
}

// MARK: - App Group 저장소

enum CoadStatsStore {
  static var defaults: UserDefaults? { UserDefaults(suiteName: appGroupId) }

  private static func string(_ key: String) -> String {
    if let s = defaults?.string(forKey: key) { return s }
    if let n = defaults?.object(forKey: key) as? NSNumber { return n.stringValue }
    return ""
  }

  private static func int(_ key: String) -> Int? { Int(string(key)) }

  static func load() -> CoadStats {
    let loggedIn = defaults?.bool(forKey: "w_logged_in") ?? false
    let name = string("w_user_name")
    if !loggedIn || name.isEmpty { return .loggedOut }
    var updated: Date?
    if let ms = Double(string("w_updated_at")) {
      updated = Date(timeIntervalSince1970: ms / 1000)
    }
    return CoadStats(
      loggedIn: true,
      userName: name,
      isTeam: string("w_scope") == "team",
      openTotal: int("w_open_total"),
      uncalled: int("w_uncalled"),
      followToday: int("w_follow_today"),
      intakeToday: int("w_intake_today"),
      updatedAt: updated)
  }

  static func save(_ s: CoadStats) {
    guard let d = defaults else { return }
    d.set(s.isTeam ? "team" : "mine", forKey: "w_scope")
    d.set(s.openTotal.map(String.init) ?? "", forKey: "w_open_total")
    d.set(s.uncalled.map(String.init) ?? "", forKey: "w_uncalled")
    d.set(s.followToday.map(String.init) ?? "", forKey: "w_follow_today")
    d.set(s.intakeToday.map(String.init) ?? "", forKey: "w_intake_today")
    let ms = Int64((s.updatedAt ?? Date()).timeIntervalSince1970 * 1000)
    d.set(String(ms), forKey: "w_updated_at")
  }

  static var supabaseUrl: String { string("w_sb_url") }
  static var supabaseKey: String { string("w_sb_key") }
}

// MARK: - Supabase 개수 조회 (앱과 같은 조건)

enum CoadStatsFetcher {
  private static func ymd(_ date: Date) -> String {
    let f = DateFormatter()
    f.calendar = Calendar(identifier: .gregorian)
    f.locale = Locale(identifier: "en_US_POSIX")
    f.timeZone = TimeZone(identifier: "Asia/Seoul")
    f.dateFormat = "yyyy-MM-dd"
    return f.string(from: date)
  }

  private static func count(
    base: String, key: String, assignee: String?, filters: [(String, String)]
  ) async throws -> Int {
    guard var comps = URLComponents(string: base + "/rest/v1/sales_calls") else {
      throw URLError(.badURL)
    }
    var items = [URLQueryItem(name: "select", value: "id")]
    if let a = assignee { items.append(URLQueryItem(name: "assigned_to", value: "eq.\(a)")) }
    items += filters.map { URLQueryItem(name: $0.0, value: $0.1) }
    comps.queryItems = items
    // '+' 는 쿼리에서 공백으로 읽히므로 따로 인코딩한다.
    comps.percentEncodedQuery = comps.percentEncodedQuery?
      .replacingOccurrences(of: "+", with: "%2B")
    guard let url = comps.url else { throw URLError(.badURL) }
    var req = URLRequest(url: url, timeoutInterval: 15)
    req.httpMethod = "HEAD"
    req.setValue(key, forHTTPHeaderField: "apikey")
    req.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
    req.setValue("count=exact", forHTTPHeaderField: "Prefer")
    let (_, resp) = try await URLSession.shared.data(for: req)
    guard let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode),
      let range = http.value(forHTTPHeaderField: "Content-Range"),
      let total = range.split(separator: "/").last.flatMap({ Int($0) })
    else { throw URLError(.badServerResponse) }
    return total
  }

  private static func countAll(base: String, key: String, assignee: String?) async throws
    -> (Int, Int, Int, Int)
  {
    let now = Date()
    let today = ymd(now)
    let tomorrow = ymd(now.addingTimeInterval(86_400))
    let from = ymd(now.addingTimeInterval(-Double(uncalledLookbackDays) * 86_400))
    async let open = count(
      base: base, key: key, assignee: assignee, filters: [("status_id", "eq.1")])
    async let uncalled = count(
      base: base, key: key, assignee: assignee,
      filters: [
        ("call_date", "gte.\(from)"), ("status_id", "neq.4"),
        ("or", "(call_stage.is.null,call_stage.eq.0)"),
      ])
    async let follow = count(
      base: base, key: key, assignee: assignee,
      filters: [
        ("next_scheduled_date", "gte.\(today)"), ("next_scheduled_date", "lt.\(tomorrow)"),
        ("status_id", "not.in.\(followClosedStatusIds)"),
      ])
    async let intake = count(
      base: base, key: key, assignee: assignee,
      filters: [("call_date", "gte.\(today)"), ("call_date", "lt.\(tomorrow)")])
    return try await (open, uncalled, follow, intake)
  }

  /// 로그인 상태면 새로 세어 저장하고 돌려준다. 실패하면 저장된 숫자 그대로.
  static func refresh(_ current: CoadStats) async -> CoadStats {
    guard current.loggedIn else { return current }
    let base = CoadStatsStore.supabaseUrl
    let key = CoadStatsStore.supabaseKey
    guard !base.isEmpty, !key.isEmpty else { return current }
    do {
      var r = try await countAll(base: base, key: key, assignee: current.userName)
      var team = false
      if r.0 == 0 && r.1 == 0 {
        r = try await countAll(base: base, key: key, assignee: nil)
        team = true
      }
      // 그 사이 로그아웃했으면 덮어쓰지 않는다.
      guard CoadStatsStore.load().loggedIn else { return .loggedOut }
      var next = current
      next.isTeam = team
      next.openTotal = r.0
      next.uncalled = r.1
      next.followToday = r.2
      next.intakeToday = r.3
      next.updatedAt = Date()
      CoadStatsStore.save(next)
      return next
    } catch {
      return current
    }
  }
}

// MARK: - Timeline

struct CoadStatsEntry: TimelineEntry {
  let date: Date
  let stats: CoadStats
}

struct CoadStatsProvider: TimelineProvider {
  func placeholder(in context: Context) -> CoadStatsEntry {
    CoadStatsEntry(date: Date(), stats: .placeholder)
  }

  func getSnapshot(in context: Context, completion: @escaping (CoadStatsEntry) -> Void) {
    if context.isPreview {
      completion(CoadStatsEntry(date: Date(), stats: .placeholder))
      return
    }
    completion(CoadStatsEntry(date: Date(), stats: CoadStatsStore.load()))
  }

  func getTimeline(in context: Context, completion: @escaping (Timeline<CoadStatsEntry>) -> Void) {
    let stored = CoadStatsStore.load()
    Task {
      var stats = stored
      // 앱이 방금 넘긴 숫자(5분 이내)면 다시 묻지 않는다.
      let fresh = stored.updatedAt.map { Date().timeIntervalSince($0) < 300 } ?? false
      if stored.loggedIn && !fresh {
        stats = await CoadStatsFetcher.refresh(stored)
      }
      let next = Date().addingTimeInterval(15 * 60)
      completion(Timeline(entries: [CoadStatsEntry(date: Date(), stats: stats)], policy: .after(next)))
    }
  }
}

// MARK: - 화면

private let brand = Color(red: 0x4F / 255, green: 0x46 / 255, blue: 0xE5 / 255)
private let alertColor = Color(red: 0xE1 / 255, green: 0x1D / 255, blue: 0x48 / 255)
private let followColor = Color(red: 0x0E / 255, green: 0x9F / 255, blue: 0x6E / 255)
private let intakeColor = Color(red: 0xD9 / 255, green: 0x77 / 255, blue: 0x06 / 255)

private func num(_ v: Int?) -> String { v.map { "\($0)" } ?? "–" }

private func timeLabel(_ d: Date?) -> String {
  guard let d = d else { return "갱신 전" }
  let f = DateFormatter()
  f.locale = Locale(identifier: "ko_KR")
  f.timeZone = TimeZone(identifier: "Asia/Seoul")
  f.dateFormat = Calendar.current.isDateInToday(d) ? "HH:mm 갱신" : "M/d HH:mm 갱신"
  return f.string(from: d)
}

/// 숫자마다 앱의 해당 목록으로 — target: open·uncalled·follow·intake, scope: mine·team.
private func coadLink(_ target: String, team: Bool) -> URL {
  URL(string: "coadwidget://open?homeWidget&target=\(target)&scope=\(team ? "team" : "mine")")!
}
private let homeURL = URL(string: "coadwidget://open?homeWidget&target=home")!

struct StatTile: View {
  let label: String
  let value: Int?
  let color: Color
  let size: CGFloat
  /// 누르면 열 앱 화면. small 위젯은 칸별 링크가 안 되므로 nil (위젯 전체 widgetURL).
  var link: URL? = nil

  var body: some View {
    if let link = link {
      Link(destination: link) { tile }
    } else {
      tile
    }
  }

  private var tile: some View {
    VStack(alignment: .leading, spacing: 2) {
      Text(label)
        .font(.system(size: max(11, size * 0.3), weight: .semibold))
        .foregroundColor(.secondary)
        .lineLimit(1)
        .minimumScaleFactor(0.7)
      Text(num(value))
        .font(.system(size: size, weight: .heavy, design: .rounded))
        .foregroundColor(color)
        .lineLimit(1)
        .minimumScaleFactor(0.4)
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    .padding(.horizontal, 10)
    .padding(.vertical, 8)
    .background(RoundedRectangle(cornerRadius: 14).fill(color.opacity(0.10)))
  }
}

struct CoadStatsHeader: View {
  let stats: CoadStats
  var body: some View {
    HStack(spacing: 4) {
      Text(stats.isTeam ? "팀 전체 현장" : "\(stats.userName) 담당 현장")
        .font(.system(size: 13, weight: .bold))
        .foregroundColor(brand)
        .lineLimit(1)
      Spacer(minLength: 4)
      Text(timeLabel(stats.updatedAt))
        .font(.system(size: 11, weight: .medium))
        .foregroundColor(.secondary)
        .lineLimit(1)
    }
  }
}

struct CoadStatsWidgetView: View {
  @Environment(\.widgetFamily) var family
  let entry: CoadStatsEntry

  var body: some View {
    Group {
      if !entry.stats.loggedIn {
        VStack(spacing: 6) {
          Text("COAD 영업부").font(.system(size: 13, weight: .bold)).foregroundColor(brand)
          Text("로그인 필요").font(.system(size: 22, weight: .heavy))
          Text("앱을 열어 로그인하세요").font(.system(size: 11)).foregroundColor(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .widgetURL(homeURL)
      } else {
        content.widgetURL(coadLink("uncalled", team: entry.stats.isTeam))
      }
    }
    .coadWidgetBackground()
  }

  @ViewBuilder private var content: some View {
    let s = entry.stats
    switch family {
    case .systemSmall:
      VStack(alignment: .leading, spacing: 6) {
        Text(s.isTeam ? "팀 전체" : s.userName)
          .font(.system(size: 12, weight: .bold)).foregroundColor(brand).lineLimit(1)
        StatTile(label: "진행 중", value: s.openTotal, color: brand, size: 30)
        StatTile(label: "미통화", value: s.uncalled, color: alertColor, size: 30)
      }
    case .systemMedium:
      VStack(alignment: .leading, spacing: 8) {
        CoadStatsHeader(stats: s)
        HStack(spacing: 8) {
          StatTile(label: "진행 중", value: s.openTotal, color: brand, size: 40, link: coadLink("open", team: s.isTeam))
          StatTile(label: "미통화", value: s.uncalled, color: alertColor, size: 40, link: coadLink("uncalled", team: s.isTeam))
          VStack(spacing: 6) {
            StatTile(label: "금일 팔로우", value: s.followToday, color: followColor, size: 20, link: coadLink("follow", team: s.isTeam))
            StatTile(label: "금일 접수", value: s.intakeToday, color: intakeColor, size: 20, link: coadLink("intake", team: s.isTeam))
          }
        }
      }
    default:
      VStack(alignment: .leading, spacing: 10) {
        CoadStatsHeader(stats: s)
        StatTile(label: "진행 중 현장 (미결정)", value: s.openTotal, color: brand, size: 64, link: coadLink("open", team: s.isTeam))
        StatTile(label: "처리할 미통화", value: s.uncalled, color: alertColor, size: 64, link: coadLink("uncalled", team: s.isTeam))
        HStack(spacing: 10) {
          StatTile(label: "금일 팔로우", value: s.followToday, color: followColor, size: 36, link: coadLink("follow", team: s.isTeam))
          StatTile(label: "금일 접수", value: s.intakeToday, color: intakeColor, size: 36, link: coadLink("intake", team: s.isTeam))
        }
      }
    }
  }
}

extension View {
  @ViewBuilder func coadWidgetBackground() -> some View {
    if #available(iOS 17.0, *) {
      self.containerBackground(for: .widget) { Color(UIColor.systemBackground) }
    } else {
      self.padding(14).background(Color(UIColor.systemBackground))
    }
  }
}

struct CoadStatsWidget: Widget {
  let kind = "CoadStatsWidget"

  var body: some WidgetConfiguration {
    StaticConfiguration(kind: kind, provider: CoadStatsProvider()) { entry in
      CoadStatsWidgetView(entry: entry)
    }
    .configurationDisplayName("내 담당 현장")
    .description("진행 중 현장·미통화·금일 팔로우·금일 접수를 크게 봅니다. 숫자를 누르면 그 목록이 열립니다.")
    .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
  }
}

@main
struct CoadStatsWidgetBundle: WidgetBundle {
  var body: some Widget {
    CoadStatsWidget()
  }
}
