import Foundation

private struct SurveyPost: Decodable {
    struct Rendered: Decodable { var rendered: String }
    var link: String; var title: Rendered; var content: Rendered
}
extension Parsers {
    static func aaiiReports(_ data: Data, now: Date = Date()) throws -> Survey {
        let posts = try JSONDecoder().decode([SurveyPost].self, from: data)
        func plain(_ input: String) -> String {
            input.replacingOccurrences(of: "<[^>]+>", with: " ", options: .regularExpression)
                .replacingOccurrences(of: "&nbsp;|&#160;", with: " ", options: .regularExpression)
                .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        func captures(_ pattern: String, _ text: String) -> [String]? {
            guard let r = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]), let m = r.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) else { return nil }
            return (1..<m.numberOfRanges).compactMap { Range(m.range(at: $0), in: text).map { String(text[$0]) } }
        }
        let formatter = DateFormatter(); formatter.locale = Locale(identifier: "en_US_POSIX"); formatter.timeZone = nyZone; formatter.dateFormat = "MMMM d, yyyy"
        var calendar = Calendar(identifier: .gregorian); calendar.timeZone = nyZone
        var values: [Survey] = []
        for post in posts {
            guard let url = URL(string: post.link), url.scheme == "https", url.host == "www.eoption.com",
                  let label = captures("^(?:Morning Preview|Market Review):\\s*([A-Za-z]+ [0-9]{1,2}, [0-9]{4})$", plain(post.title.rendered))?.first,
                  let date = formatter.date(from: label), date <= now,
                  calendar.component(.weekday, from: date) == 5 else { continue }
            // Conservative secondary source: Thursday release reports, all three shares required.
            let paragraphs = post.content.rendered.replacingOccurrences(of: "(?i)</(?:p|li)\\s*>", with: "\n", options: .regularExpression).components(separatedBy: "\n")
            for paragraph in paragraphs {
                let text = plain(paragraph)
                guard text.range(of: "AAII", options: .caseInsensitive) != nil else { continue }
                func share(_ name: String) -> Double? {
                    captures(name + "\\s+(?:[A-Za-z]+\\s+){0,4}?(?:to|at)\\s+([0-9]+(?:\\.[0-9]+)?)\\s*%", text)?.first.flatMap(Double.init)
                }
                guard let bull = share("Bulls"), let neutral = share("Neutrals"), let bear = share("Bears"),
                      [bull,neutral,bear].allSatisfy({ $0.isFinite && (0...100).contains($0) }), abs(bull+neutral+bear-100) < 0.6 else { continue }
                // Recompute spread from shares; never copy an inconsistent headline spread.
                values.append(Survey(bullish: bull, neutral: neutral, bearish: bear, published: date, fetchedAt: now, sourceURL: post.link, sourceName: "eOption 市场报道", dateKind: "report"))
                break
            }
        }
        guard let value = values.max(by: { $0.published < $1.published }) else { throw FeedError(text: "AAII 公开报道没有同段完整三项比例及有效发布日期") }
        return value
    }
}
enum SurveySelection {
    static func rank(_ value: Survey) -> Int {
        let host = URL(string: value.sourceURL)?.host
        return host == "www.aaii.com" ? 3 : host == "insights.aaii.com" ? 2 : (value.weekEnding == nil ? 0 : 1)
    }
    static func newest(_ values: [Survey]) -> Survey? {
        values.max {
            if nyDay($0.observationDate) != nyDay($1.observationDate) { return $0.observationDate < $1.observationDate }
            return rank($0) < rank($1)
        }
    }
}
extension Network {
    private static func surveyPageResult() async -> Result<Survey, Error> {
        do { return .success(try Parsers.aaiiPage(await get(URL(string: "https://www.aaii.com/sentimentsurvey")!))) }
        catch { return .failure(error) }
    }
    static func survey() async -> Result<Survey, Error> {
        async let pageResult = surveyPageResult()
        async let rss = try? Parsers.aaii(await get(URL(string: "https://insights.aaii.com/feed")!))
        async let reports = try? Parsers.aaiiReports(await get(URL(string: "https://www.eoption.com/wp-json/wp/v2/posts?search=AAII&per_page=5&_fields=date,link,title,content")!))
        let (main, article, report) = await (pageResult, rss, reports)
        let primary = try? main.get()
        var candidates = [primary, article, report].compactMap { $0 }
        let now = Date()
        let first = SurveySelection.newest(candidates)
        let window = WeeklyIndicator.aaii.nextWindow(now: now)
        let expected = now >= window.start ? window.observationDate : WeeklyIndicator.aaii.completedWindow(now: now).observationDate
        if first.map({ $0.dateKind == "report" || nyDay($0.observationDate) < nyDay(expected) }) ?? true,
           let fallback = try? Parsers.weeklyTable(await get(Parsers.tableURL), now: now) {
            candidates.append(fallback)
        }
        if var chosen = SurveySelection.newest(candidates) {
            chosen.officialObservationDate = primary?.observationDate
            chosen.officialCheckedAt = primary == nil ? nil : Date()
            if SurveySelection.rank(chosen) < 3 {
                switch main { case .failure(let error): chosen.primaryIssue = error.localizedDescription
                case .success: chosen.primaryIssue = "官网结果日期落后于已发布数据" }
            }
            return .success(chosen)
        }
        return .failure(FeedError(text: "AAII 官网、官方文章及公开报道均未能提供有效调查结果"))
    }
}
func runSurveyChecks(fixtures: String) throws {
    var count = 0
    func check(_ value: Bool, _ name: String) throws { guard value else { throw FeedError(text: "FAIL: " + name) }; count += 1 }
    let data = try Data(contentsOf: URL(fileURLWithPath: fixtures).appendingPathComponent("feed-2"))
    let now = isoDate("2026-11-06T06:00:00Z")!
    let value = try Parsers.aaiiReports(data, now: now)
    try check(value.bullish == 34.1 && value.neutral == 17.5 && value.bearish == 48.4, "complete latest reported shares")
    try check(abs(value.spread + 14.3) < 1e-9, "headline minus14.7 typo is not copied")
    try check(nyDay(value.published) == "2026-11-05" && value.dateCaption.contains("报道"), "report date stays report date")
    try check(nyDay(value.observationDate) == "2026-11-04", "internal weekly alignment")
    var old = value; old.published = isoDate("2026-10-29T04:00:00Z")!; old.sourceURL = "https://insights.aaii.com/old"
    try check(SurveySelection.newest([value,old])?.sourceURL == value.sourceURL, "new reporting week beats old official article")
    var official = value; official.sourceURL = "https://www.aaii.com/sentimentsurvey"; official.weekEnding = value.observationDate
    try check(SurveySelection.newest([value,official])?.sourceURL == official.sourceURL, "official page preferred for same week")
    let malformed = String(decoding: data, as: UTF8.self).replacingOccurrences(of: "17.5%", with: "97.5%")
    let fallback = try Parsers.aaiiReports(Data(malformed.utf8), now: now)
    try check(fallback.published < value.published, "invalid latest share sum is rejected")
    try check((try? Parsers.aaiiReports(data, now: isoDate("2026-10-20T00:00:00Z")!)) == nil, "future reports rejected")
    let restored = try JSONDecoder().decode(Survey.self, from: JSONEncoder().encode(value))
    try check(restored.sourceName == "eOption 市场报道" && restored.dateKind == "report", "source metadata persists")
    print("\(count) AAII freshness, source and arithmetic checks passed")
}
