import Foundation

let beijingZone = TimeZone(identifier: "Asia/Shanghai")!

struct WeeklyReleaseWindow {
    var start: Date
    var end: Date
    var observationDate: Date
}

enum WeeklyIndicator {
    case aaii, naaim

    var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = nyZone
        return calendar
    }
    var rule: String {
        switch self {
        case .aaii: return "AAII 官方通常于美东周四上午发布，未承诺固定时分。"
        case .naaim: return "NAAIM 通常于美东周四发布周三调查结果；免费转引来源上线时间不固定。"
        }
    }
    var ruleURL: String {
        switch self {
        case .aaii: return "https://www.aaii.com/sentimentsurvey"
        case .naaim: return "https://naaim.org/wp-content/uploads/2024/08/The-Active-Manager-August-2024-FNL.pdf"
        }
    }
    func window(thursday: Date) -> WeeklyReleaseWindow {
        let start = calendar.startOfDay(for: thursday)
        let end = self == .aaii
            ? calendar.date(bySettingHour: 12, minute: 0, second: 0, of: start)!
            : calendar.date(byAdding: .day, value: 1, to: start)!
        return WeeklyReleaseWindow(start: start, end: end, observationDate: calendar.date(byAdding: .day, value: -1, to: start)!)
    }
    private func recentThursday(now: Date) -> Date {
        let days = (calendar.component(.weekday, from: now) - 5 + 7) % 7
        return calendar.date(byAdding: .day, value: -days, to: calendar.startOfDay(for: now))!
    }
    func completedWindow(now: Date) -> WeeklyReleaseWindow {
        let thursday = recentThursday(now: now)
        let candidate = window(thursday: thursday)
        return now >= candidate.end ? candidate : window(thursday: calendar.date(byAdding: .day, value: -7, to: thursday)!)
    }
    func nextWindow(now: Date) -> WeeklyReleaseWindow {
        let thursday = recentThursday(now: now)
        let candidate = window(thursday: thursday)
        return now < candidate.end ? candidate : window(thursday: calendar.date(byAdding: .day, value: 7, to: thursday)!)
    }
    func caption(_ window: WeeklyReleaseWindow, overdue: Bool) -> String {
        let prefix = overdue ? "应于 " : "预计 "
        let date = shortDate(window.start, time: true, zone: .current)
        return self == .aaii ? prefix + date + " 起" : "官方" + prefix + date + "–" + shortDate(window.end, time: true, zone: .current)
    }
}

struct WeeklyUpdateInfo {
    var status: String
    var dataCaption: String
    var nextCaption: String
    var checkCaption: String
    var detail: String
    var attention: Bool

    static func survey(_ value: Survey?, check: FeedCheck?, now: Date) -> WeeklyUpdateInfo {
        let official = value?.officialObservationDate ?? (URL(string: value?.sourceURL ?? "")?.host == "www.aaii.com" ? value?.weekEnding : nil)
        return make(indicator: .aaii, observation: value?.observationDate,
                    inferred: value != nil && value?.weekEnding == nil,
                    publication: value?.published, fetchedAt: value?.fetchedAt, check: check,
                    officialDate: official, officialCheckedAt: value?.officialCheckedAt ?? (official == nil ? nil : value?.fetchedAt),
                    sourceIssue: value?.primaryIssue, now: now)
    }
    static func exposure(_ value: ManagerExposure?, check: FeedCheck?, now: Date) -> WeeklyUpdateInfo {
        var info = make(indicator: .naaim, observation: value?.dateKind == "survey" ? value?.sourceDate : nil,
                        publication: value?.publicationDate, fetchedAt: value?.fetchedAt, check: check, now: now)
        if value?.delayed == true {
            info.status = "官网延迟三个月"
            info.attention = true
        } else if let value, value.dateKind == "report" {
            info.status = "调查日期待核验"
            info.dataCaption = "报道 " + shortDate(value.sourceDate)
            info.attention = true
        } else if info.status == "按发布周期最新" {
            info.status = "公开源按周期最新"
        }
        if let value, value.dateKind == "report" { info.detail = info.detail.replacingOccurrences(of: "暂无数据", with: info.status).replacingOccurrences(of: "数据日期待核验", with: info.dataCaption) }
        return info
    }
    private static func make(indicator: WeeklyIndicator, observation: Date?, inferred: Bool = false,
                             publication: Date?, fetchedAt: Date?, check: FeedCheck?,
                             officialDate: Date? = nil, officialCheckedAt: Date? = nil,
                             sourceIssue: String? = nil, now: Date) -> WeeklyUpdateInfo {
        let completed = indicator.completedWindow(now: now)
        var next = indicator.nextWindow(now: now)
        let overdue = observation.map { nyDay($0) < nyDay(completed.observationDate) } ?? false
        let failed = check.map { !$0.error.isEmpty } ?? false
        var status = "暂无数据"
        var attention = overdue || failed
        if let observation {
            if overdue {
                next = completed
                if failed { status = "抓取失败 · 待核验" }
                else if let officialDate, let officialCheckedAt, officialCheckedAt >= completed.end {
                    status = nyDay(officialDate) > nyDay(observation) ? "官网已更新 · 待同步" : "官网尚无新一期"
                } else if let fetchedAt, fetchedAt >= completed.end { status = "公开源待新一期" }
                else { status = "待刷新核验" }
            } else if now >= next.start, now < next.end, nyDay(observation) < nyDay(next.observationDate) {
                status = "发布窗口内 · 待更新"
            } else if let officialDate, let officialCheckedAt, officialCheckedAt >= completed.start,
                      nyDay(officialDate) == nyDay(observation) {
                status = "官网已核验最新"
            } else { status = "按发布周期最新" }
            if !overdue, nyDay(observation) >= nyDay(next.observationDate) {
                next = indicator.window(thursday: indicator.calendar.date(byAdding: .day, value: 7, to: next.start)!)
            }
        } else { attention = true }
        let checkedAt = check?.completedAt ?? fetchedAt
        let checkCaption = checkedAt.map { (failed ? "失败 " : "检查 ") + shortDate($0, time: true, zone: .current) } ?? "尚未检查"
        let dataCaption = observation.map { "数据 " + shortDate($0) + "期" + (inferred ? "*" : "") } ?? "数据日期待核验"
        let nextCaption = indicator.caption(next, overdue: overdue)
        var details = [indicator.rule, "预计窗口按美东日历推算，节假日可能调整，具体时分以实际发布为准。",
                       "本地时间参考范围 " + shortDate(next.start, time: true, zone: .current) + " 至 " + shortDate(next.end, time: true, zone: .current),
                       dataCaption, status, checkCaption + "（本地时间）"]
        if let publication, observation == nil || inferred || nyDay(publication) != observation.map(nyDay) {
            details.append("当前来源发布日期 " + shortDate(publication) + " 美东")
        }
        if let sourceIssue { details.append("官网核验受限，备用来源可用。官网返回信息 " + sourceIssue) }
        if failed { details.append("本次抓取失败，保留已有数据。" + (check?.error ?? "")) }
        if inferred { details.append("* 所属期按文章发布日期对应的周三推定，文章发布日期与调查截止日期分别记录。") }
        if indicator == .naaim { details.append("免费公开源尚无新一期时，官方订阅数据是否已发布仍需核验。") }
        details.append("发布时间依据 " + indicator.ruleURL)
        return WeeklyUpdateInfo(status: status, dataCaption: dataCaption, nextCaption: nextCaption,
                                checkCaption: checkCaption, detail: details.joined(separator: "\n"), attention: attention)
    }
}

func runFreshnessChecks() throws {
    var count = 0
    func check(_ condition: Bool, _ text: String) throws {
        guard condition else { throw FeedError(text: "FAIL: " + text) }
        count += 1
    }
    let before = isoDate("2026-11-12T02:00:00Z")!
    let during = isoDate("2026-11-12T15:00:00Z")!
    let after = isoDate("2026-11-13T06:00:00Z")!
    let oldDate = isoDate("2026-11-04T05:00:00Z")!
    let newDate = isoDate("2026-11-11T05:00:00Z")!
    let winter = WeeklyIndicator.aaii.nextWindow(now: before)
    try check(winter.start == isoDate("2026-11-12T05:00:00Z")!, "winter Eastern calendar")
    try check(winter.end == isoDate("2026-11-12T17:00:00Z")!, "morning window has no invented exact release minute")
    try check(shortDate(winter.start, time: true, zone: beijingZone) == "11/12 13:00", "winter Beijing conversion")
    let summer = WeeklyIndicator.aaii.nextWindow(now: isoDate("2026-07-09T02:00:00Z")!)
    try check(shortDate(summer.start, time: true, zone: beijingZone) == "07/09 12:00", "summer Beijing conversion")
    let dstWeek = WeeklyIndicator.aaii.nextWindow(now: isoDate("2026-10-31T12:00:00Z")!)
    try check(dstWeek.start == isoDate("2026-11-05T05:00:00Z")!, "weekly shift crosses daylight saving boundary")
    var survey = Survey(bullish: 34.1, neutral: 17.5, bearish: 48.4, published: oldDate.addingTimeInterval(86400), fetchedAt: before, sourceURL: "https://insights.aaii.com/article", weekEnding: oldDate)
    try check(WeeklyUpdateInfo.survey(survey, check: nil, now: before).status == "按发布周期最新", "last Wednesday is current before next release")
    try check(WeeklyUpdateInfo.survey(survey, check: nil, now: during).status == "发布窗口内 · 待更新", "publication window is not a retrieval failure")
    try check(WeeklyUpdateInfo.survey(survey, check: nil, now: after).status == "待刷新核验", "old successful fetch does not prove upstream is unpublished")
    survey.fetchedAt = after
    try check(WeeklyUpdateInfo.survey(survey, check: FeedCheck(completedAt: after, error: "timeout"), now: after).status == "抓取失败 · 待核验", "failed fetch separated from unpublished data")
    try check(WeeklyUpdateInfo.survey(survey, check: nil, now: after).status == "公开源待新一期", "fallback cannot prove official publication status")
    survey.officialObservationDate = oldDate
    survey.fetchedAt = before
    survey.officialCheckedAt = during
    try check(WeeklyUpdateInfo.survey(survey, check: nil, now: after).status == "待刷新核验", "check within publication window does not certify post-window absence")
    survey.officialCheckedAt = after
    try check(WeeklyUpdateInfo.survey(survey, check: nil, now: after).status == "官网尚无新一期", "official old result is explicit evidence")
    survey.officialObservationDate = newDate
    try check(WeeklyUpdateInfo.survey(survey, check: nil, now: after).status == "官网已更新 · 待同步", "official ahead distinguished from no release")
    survey.weekEnding = newDate
    let current = WeeklyUpdateInfo.survey(survey, check: nil, now: after)
    try check(current.status == "官网已核验最新" && current.nextCaption.contains("11/19"), "new period advances next expected date")
    survey.weekEnding = nil
    survey.officialObservationDate = nil
    survey.officialCheckedAt = nil
    survey.published = isoDate("2026-11-07T15:30:37Z")!
    try check(WeeklyUpdateInfo.survey(survey, check: nil, now: before).dataCaption == "数据 11/04期*", "article publication date not presented as observation date")
    let manager = ManagerExposure(value: 78.62, sourceDate: oldDate, fetchedAt: before, sourceURL: "", sourceName: "public", delayed: false, dateKind: "survey")
    try check(manager.warning(now: before).isEmpty, "manager not prematurely stale before next publication")
    try check(!manager.warning(now: after).isEmpty, "overdue manager gets warning")
    try check(WeeklyUpdateInfo.exposure(manager, check: nil, now: before).nextCaption .hasPrefix("官方预计 "), "manager window spans Beijing dates and identifies official schedule")
    var report = manager
    report.dateKind = "report"
    try check(WeeklyUpdateInfo.exposure(report, check: nil, now: before).status == "调查日期待核验", "report date not silently used as survey date")
    report.delayed = true
    try check(WeeklyUpdateInfo.exposure(report, check: nil, now: before).status == "官网延迟三个月", "delayed official table never labeled latest")
    let restored = try JSONDecoder().decode(Snapshot.self, from: JSONEncoder().encode(Snapshot(checks: ["aaii": FeedCheck(completedAt: after, error: "offline")])))
    try check(restored.checks?["aaii"]?.error == "offline", "failure state survives restart")
    let legacy = try JSONDecoder().decode(Snapshot.self, from: Data("{\"version\":1}".utf8))
    try check(legacy.checks == nil, "old cache remains readable")
    try check(WeeklyUpdateInfo.survey(nil, check: nil, now: before).status == "暂无数据", "missing data is explicit")
    print("\(count) weekly publication, verification, timezone and migration checks passed")
}
