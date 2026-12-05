import Foundation
import Vision

struct ManagerExposure: Codable {
    var value: Double
    var previous: Double?
    var sourceDate: Date
    var fetchedAt: Date
    var sourceURL: String
    var sourceName: String
    var delayed: Bool
    var dateKind: String // report date is not the survey's observation date
    var reportedChange: Double? = nil // rounded change printed on the source chart
    var reportDate: Date? = nil
    var publicationDate: Date { reportDate ?? sourceDate }
    var change: Double? { reportedChange ?? previous.map { value - $0 } }
    var changeCaption: String {
        guard let change else { return "前值暂缺" }
        return (change > 0 ? "加仓 " : change < 0 ? "减仓 " : "持平 ") + (reportedChange != nil ? "≈" : "") + signed(change, decimals: 1)
    }
    var dateCaption: String { shortDate(sourceDate) + (dateKind == "report" ? " 报道" : " 调查") }
    var tone: Double { change.map(BiasTone.naaimChange) ?? 0 }
    var position: Double { min(1, max(0, (value + 200) / 400)) }
    func warning(now: Date) -> String {
        if delayed { return "NAAIM 官网免费数据延迟约三个月，当前不是本周数据" }
        guard dateKind == "survey" else { return "当前来源只提供报道日期，调查所属期待核验" }
        let window = WeeklyIndicator.naaim.completedWindow(now: now)
        return nyDay(sourceDate) < nyDay(window.observationDate) ? "已到新一期发布窗口，公开来源仍为旧一期；官方发布状态待核验" : ""
    }
}
extension BiasTone {
    // Position changes follow changes in manager exposure: adding is red.
    // A large existing position is not, by itself, a green/contrarian signal.
    static func naaimChange(_ change: Double) -> Double { scaled(change, neutral: 0, full: 20) }
}
private struct ExposurePost: Decodable {
    struct Rendered: Decodable { var rendered: String }
    var link: String
    var title: Rendered
    var content: Rendered
}
extension Parsers {
    private static func exposureText(_ html: String) -> String {
        html.replacingOccurrences(of: "(?is)<(script|style)\\b[^>]*>.*?</\\1>", with: " ", options: .regularExpression)
            .replacingOccurrences(of: "<[^>]+>", with: " ", options: .regularExpression)
            .replacingOccurrences(of: "&nbsp;|&#160;|&#xa0;", with: " ", options: .regularExpression)
            .replacingOccurrences(of: "&minus;|&#8722;|−", with: "-", options: .regularExpression)
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
    private static func exposureCaptures(_ pattern: String, _ text: String) -> [String]? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive, .dotMatchesLineSeparators]),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) else { return nil }
        return (1..<match.numberOfRanges).compactMap { Range(match.range(at: $0), in: text).map { String(text[$0]) } }
    }
    static func naaimReports(_ data: Data, now: Date = Date()) throws -> ManagerExposure {
        let posts = try JSONDecoder().decode([ExposurePost].self, from: data)
        let formatter = DateFormatter(); formatter.locale = Locale(identifier: "en_US_POSIX"); formatter.timeZone = nyZone; formatter.dateFormat = "MMMM d, yyyy"
        var readings: [ManagerExposure] = []
        for post in posts {
            guard let url = URL(string: post.link), url.scheme == "https", url.host == "www.eoption.com",
                  let titleDate = exposureCaptures("^Market Review:\\s*([A-Za-z]+ [0-9]{1,2}, [0-9]{4})$", exposureText(post.title.rendered))?.first,
                  let date = formatter.date(from: titleDate), date <= now else { continue }
            // Parse only a paragraph naming NAAIM; ignore AAII, market prices and chart captions.
            let paragraphs = post.content.rendered.replacingOccurrences(of: "(?i)</p\\s*>", with: "\n", options: .regularExpression).components(separatedBy: "\n")
            for paragraph in paragraphs {
                let paragraphText = exposureText(paragraph)
                guard let start = paragraphText.range(of: #"\bNAAIM\b"#, options: [.regularExpression, .caseInsensitive]) else { continue }
                var text = String(paragraphText[start.lowerBound...])
                // A numbered sentiment paragraph can contain both NAAIM and AAII.
                // Never borrow a value or prior reading from the next indicator.
                if let end = text.range(of: #"\b(?:AAII|American Association of Individual Investors|Bulls|Bears|Neutrals)\b|\b[2-9]\)"#, options: [.regularExpression, .caseInsensitive]) {
                    text = String(text[..<end.lowerBound])
                }
                guard let parts = exposureCaptures(#"\bNAAIM\b.{0,350}?(?:\b(?:to|at)\s+|\bExposure(?:\s+Index)?\s*:\s*)(-?[0-9]+(?:\.[0-9]+)?)(?![0-9]|\.[0-9])"#, text),
                      let value = Double(parts[0]), value.isFinite, (-200...200).contains(value) else { continue }
                let prior = exposureCaptures("\\bfrom\\s+(-?[0-9]+(?:\\.[0-9]+)?)\\s+(?:(?:the|a)\\s+)?(?:prior week|previous week|last week|week earlier|week ago)", text)?.first.flatMap(Double.init)
                guard prior.map({ $0.isFinite && (-200...200).contains($0) }) ?? true else { continue }
                readings.append(ManagerExposure(value: value, previous: prior, sourceDate: date, fetchedAt: now, sourceURL: post.link, sourceName: "eOption 市场报道", delayed: false, dateKind: "report"))
                break
            }
        }
        guard let latest = readings.max(by: { $0.sourceDate < $1.sourceDate }) else { throw FeedError(text: "公开报道未找到带日期的有效 NAAIM 仓位数据") }
        return latest
    }
    static func naaimOfficial(_ data: Data, now: Date = Date()) throws -> ManagerExposure {
        guard let html = String(data: data, encoding: .utf8), let regex = try? NSRegularExpression(pattern: "<tr\\b[^>]*>(.*?)</tr>", options: [.caseInsensitive,.dotMatchesLineSeparators]) else { throw FeedError(text: "NAAIM 官方表格编码无效") }
        let cells = try NSRegularExpression(pattern: "<td\\b[^>]*>(.*?)</td>", options: [.caseInsensitive,.dotMatchesLineSeparators])
        let formatter = DateFormatter(); formatter.locale = Locale(identifier: "en_US_POSIX"); formatter.timeZone = nyZone; formatter.dateFormat = "MM/dd/yyyy"; formatter.isLenient = false
        var rows: [(Date, Double)] = []
        for row in regex.matches(in: html, range: NSRange(html.startIndex..., in: html)) {
            guard let range = Range(row.range(at: 1), in: html) else { continue }
            let text = String(html[range])
            let values = cells.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { Range($0.range(at: 1), in: text).map { exposureText(String(text[$0])) } }
            guard values.count >= 2, let date = formatter.date(from: values[0]), date <= now,
                  let value = Double(values[1]), value.isFinite, (-200...200).contains(value) else { continue }
            rows.append((date, value))
        }
        rows.sort { $0.0 > $1.0 }
        guard let latest = rows.first else { throw FeedError(text: "NAAIM 官方免费表格没有有效日期和仓位") }
        let previous = rows.dropFirst().first(where: { $0.0 < latest.0 })?.1
        return ManagerExposure(value: latest.1, previous: previous, sourceDate: latest.0, fetchedAt: now, sourceURL: "https://index.naaim.org/embeddable/table", sourceName: "NAAIM 官网（延迟）", delayed: true, dateKind: "survey")
    }
}
extension Parsers {
    // Read public publisher metadata only; no gated posts or guessed article URLs.
    static func chartbookLinks(_ data: Data) throws -> [URL] {
        let html = String(decoding: data, as: UTF8.self)
        guard let json = exposureCaptures(#"window\.__remixContext\s*=\s*(\{.*?\});\s*</script>"#, html)?.first,
              let bytes = json.data(using: .utf8) else { throw FeedError(text: "Daily Chartbook 目录结构已变更") }
        let root = try JSONSerialization.jsonObject(with: bytes)
        var posts: [(String, String)] = []
        func visit(_ object: Any) {
            if let dict = object as? [String: Any] {
                if dict["audience"] as? String == "free", dict["is_premium"] as? Bool == false,
                   (dict["meta_default_description"] as? String ?? "").contains("NAAIM Exposure Index"),
                   let slug = dict["slug"] as? String, slug.range(of: #"^[a-z0-9-]+$"#, options: .regularExpression) != nil {
                    posts.append((dict["override_scheduled_at"] as? String ?? "", slug))
                }
                for child in dict.values { visit(child) }
            } else if let list = object as? [Any] { for child in list { visit(child) } }
        }
        visit(root)
        var seen = Set<String>()
        return posts.sorted { $0.0 > $1.0 }.filter { seen.insert($0.1).inserted }.prefix(2)
            .compactMap { URL(string: "https://www.dailychartbook.com/p/" + $0.1) }
    }
    static func chartbookArticle(_ data: Data) throws -> (publication: Date, image: URL) {
        let html = String(decoding: data, as: UTF8.self)
        let regex = try NSRegularExpression(pattern: #"<script type="application/ld\+json">(.*?)</script>"#, options: [.dotMatchesLineSeparators])
        var publication: Date?
        for match in regex.matches(in: html, range: NSRange(html.startIndex..., in: html)) {
            guard let range = Range(match.range(at: 1), in: html), let bytes = String(html[range]).data(using: .utf8),
                  let item = try? JSONSerialization.jsonObject(with: bytes) as? [String: Any],
                  item["@type"] as? String == "NewsArticle" || item["@type"] as? String == "Article" || item["@type"] as? String == "BlogPosting",
                  item["isAccessibleForFree"] as? Bool == true,
                  (item["publisher"] as? [String: Any])?["name"] as? String == "Daily Chartbook",
                  let date = item["datePublished"] as? String else { continue }
            publication = isoDate(date)
        }
        // The image must immediately follow the actual NAAIM section, not a sidebar mention.
        guard let publication,
              let link = exposureCaptures(#"<b>NAAIM Exposure Index\.</b>(?:(?!<img).){0,2500}<img[^>]+src="([^"]+)""#, html)?.first,
              let image = URL(string: link.replacingOccurrences(of: "&amp;", with: "&")), image.scheme == "https",
              ["media.beehiiv.com", "beehiiv-images-production.s3.amazonaws.com"].contains(image.host ?? "") else {
            throw FeedError(text: "Daily Chartbook 免费原始图表或发布日期未找到")
        }
        return (publication, image)
    }
    static func naaimPublisher(_ data: Data, ocr: String, url: URL, now: Date = Date()) throws -> ManagerExposure {
        let article = try chartbookArticle(data)
        let chart = ocr.replacingOccurrences(of: "−", with: "-").replacingOccurrences(of: "–", with: "-").replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
        guard url.scheme == "https", url.host == "www.dailychartbook.com", url.path.hasPrefix("/p/"),
              chart.contains("DAILYCHARTBOOK"), chart.contains("National Association of Active Investment Managers"),
              let point = exposureCaptures(#"NAAIM Exposure(?: Index)?\s+(-?[0-9]+(?:\.[0-9]+)?) on ([A-Za-z]+ [0-9]{1,2}, [0-9]{4})\s*\(([+-]?[0-9]+(?:\.[0-9]+)?) vs prior\)"#, chart),
              let value = Double(point[0]), value.isFinite, (-200...200).contains(value),
              let change = Double(point[2]), change.isFinite, (-400...400).contains(change),
              let endDate = exposureCaptures(#"NAAIM Exposure Index, through ([A-Za-z]+ [0-9]{1,2}, [0-9]{4})"#, chart)?.first, endDate == point[1],
              let repeated = exposureCaptures(#"NAAIM Exposure:\s*(-?[0-9]+(?:\.[0-9]+)?)"#, chart)?.first.flatMap(Double.init), repeated == value,
              let weekly = exposureCaptures(#"1W change:\s*([+-]?[0-9]+(?:\.[0-9]+)?) on ([A-Za-z]+ [0-9]{1,2}, [0-9]{4})"#, chart),
              Double(weekly[0]) == change, weekly[1] == point[1] else { throw FeedError(text: "NAAIM 原始图表数值及日期校验失败") }
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = nyZone; f.dateFormat = "MMM d, yyyy"
        guard let observation = f.date(from: point[1]), observation <= now, article.publication <= now,
              article.publication >= observation, article.publication.timeIntervalSince(observation) <= 10*86400 else {
            throw FeedError(text: "NAAIM 原始图表与发布日期不符")
        }
        return ManagerExposure(value: value, previous: nil, sourceDate: observation, fetchedAt: now, sourceURL: url.absoluteString,
            sourceName: "Daily Chartbook 原始图表", delayed: false, dateKind: "survey", reportedChange: change, reportDate: article.publication)
    }
    static func naaimChart(_ html: Data, ocr: String, now: Date = Date()) throws -> ManagerExposure {
        guard let htmlText = String(data: html, encoding: .utf8) else { throw FeedError(text: "NAAIM 公开图文编码无效") }
        let article = exposureText(htmlText)
        let chart = ocr.replacingOccurrences(of: "−", with: "-").replacingOccurrences(of: "–", with: "-").replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
        guard article.contains("The Daily Chartbook"),
              let numberText = exposureCaptures("\\bNAAIM Exposure Index\\s+(?:(?:up|down)\\s+to|at)\\s+(-?[0-9]+(?:\\.[0-9]+)?)", article)?.first,
              let number = Double(numberText), number.isFinite, (-200...200).contains(number),
              let publishedText = exposureCaptures("((?:Jan|Feb|Mar|Apr|May|Jun|Jul|Aug|Sep|Oct|Nov|Dec)\\s+[0-9]{1,2}\\s+[0-9]{4})\\s+(?:Off\\s+)?NAAIM Exposure Index", article)?.first,
              let point = exposureCaptures("NAAIM Exposure(?: Index)?\\s+(-?[0-9]+(?:\\.[0-9]+)?) on ([A-Za-z]+ [0-9]{1,2}, [0-9]{4})\\s*\\(([+-]?[0-9]+(?:\\.[0-9]+)?) vs prior\\)", chart), point.count == 3,
              let rounded = Double(point[0]), let delta = Double(point[2]), delta.isFinite, (-400...400).contains(delta),
              abs(number-rounded) <= 0.051 else { throw FeedError(text: "NAAIM 图文数值、日期或前期变动无法相互核验") }
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = nyZone; f.dateFormat = "MMM d yyyy"
        guard let publication = f.date(from: publishedText) else { throw FeedError(text: "NAAIM 报道日期无法解析") }
        f.dateFormat = "MMM d, yyyy"
        guard let observation = f.date(from: point[1]), observation <= now, publication <= now,
              publication >= observation, publication.timeIntervalSince(observation) <= 10*86400 else {
            throw FeedError(text: "NAAIM 图中数据日期过旧或来自未来")
        }
        return ManagerExposure(value: number, previous: nil, sourceDate: observation, fetchedAt: now,
            sourceURL: "https://www.isabelnet.com/investor-sentiment-naaim-exposure-index-and-sp-500/",
            sourceName: "ISABELNET / Daily Chartbook", delayed: false, dateKind: "survey", reportedChange: delta, reportDate: publication)
    }
}
enum ExposureSelection {
    static func newest(_ values: [ManagerExposure]) -> ManagerExposure? {
        values.max {
            if $0.publicationDate != $1.publicationDate { return $0.publicationDate < $1.publicationDate }
            if $0.delayed != $1.delayed { return $0.delayed }
            return $0.dateKind == "report" && $1.dateKind == "survey"
        }
    }
}
extension Network {
    private static func naaimReportResult() async -> ManagerExposure? {
        try? Parsers.naaimReports(await get(URL(string: "https://www.eoption.com/wp-json/wp/v2/posts?search=NAAIM&per_page=5&_fields=date,link,title,content")!))
    }
    static func naaimChartResult() async throws -> ManagerExposure {
        async let article = get(URL(string: "https://www.isabelnet.com/investor-sentiment-naaim-exposure-index-and-sp-500/")!)
        async let graphic = get(URL(string: "https://www.isabelnet.com/wp-content/uploads/2019/09/NAAIM-Exposure-Index-and-SP-500.jpg")!)
        let (html, data) = try await (article, graphic)
        let request = VNRecognizeTextRequest(); request.recognitionLevel = .accurate; request.recognitionLanguages = ["en-US"]
        try VNImageRequestHandler(data: data).perform([request])
        let ocr = (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
        return try Parsers.naaimChart(html, ocr: ocr)
    }
    static func naaimPublisherResult() async throws -> ManagerExposure {
        let links = try Parsers.chartbookLinks(await get(URL(string: "https://www.dailychartbook.com/")!))
        for url in links {
            do {
                let html = try await get(url)
                let article = try Parsers.chartbookArticle(html)
                let graphic = try await get(article.image)
                let request = VNRecognizeTextRequest(); request.recognitionLevel = .accurate; request.recognitionLanguages = ["en-US"]
                try VNImageRequestHandler(data: graphic).perform([request])
                let ocr = (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
                return try Parsers.naaimPublisher(html, ocr: ocr, url: url)
            } catch { continue }
        }
        throw FeedError(text: "Daily Chartbook 暂无可验证的免费 NAAIM 图表")
    }
    static func naaim() async -> Result<ManagerExposure, Error> {
        async let report = naaimReportResult()
        async let graphic = try? naaimChartResult()
        async let publisher = try? naaimPublisherResult()
        let (a, b, c) = await (report, graphic, publisher)
        if let newest = ExposureSelection.newest([a,b,c].compactMap { $0 }) { return .success(newest) }
        do { return .success(try Parsers.naaimOfficial(await get(URL(string: "https://index.naaim.org/embeddable/table")!))) }
        catch { return .failure(FeedError(text: "NAAIM 公开图文、报道与官网备用源暂不可用：\(error.localizedDescription)")) }
    }
}

func runExposureChecks(fixtures: String) throws {
    var count = 0
    func check(_ condition: Bool, _ name: String) throws { guard condition else { throw FeedError(text: "FAIL: " + name) }; count += 1 }
    let now = isoDate("2026-10-26T15:00:00Z")!
    let dir = URL(fileURLWithPath: fixtures)
    let reports = try Data(contentsOf: dir.appendingPathComponent("feed-0"))
    let value = try Parsers.naaimReports(reports, now: now)
    try check(value.value == 87.7 && value.previous == 74.5, "real report current and prior week")
    try check(nyDay(value.sourceDate) == "2026-10-23" && value.dateKind == "report", "report date is not invented survey date")
    try check(value.change.map { abs($0-13.2)<1e-8 } ?? false, "weekly change")
    try check(value.tone > 0 && BiasTone.naaimChange(-13.2) < 0 && BiasTone.naaimChange(0) == 0, "adding red, reducing green, unchanged neutral")
    var flat = value; flat.previous = flat.value
    try check(flat.tone == 0, "high exposure unchanged is not a contrarian green signal")
    flat.previous = nil
    try check(flat.tone == 0, "unknown change is neutral")
    let official = try Parsers.naaimOfficial(Data(contentsOf: dir.appendingPathComponent("feed-2")), now: now)
    try check(official.delayed && official.value == 84.02 && nyDay(official.sourceDate) == "2026-07-22", "real official delayed row correctly labelled")
    try check(official.sourceDate < value.sourceDate && !official.warning(now: now).isEmpty, "delayed fallback visibly identified")
    try check(!value.warning(now: now).contains("10 天") && !value.warning(now: now.addingTimeInterval(11*86400)).isEmpty, "aged report warning")
    try check((try? Parsers.naaimReports(Data("[]".utf8), now: now)) == nil, "empty data rejected")
    try check((try? Parsers.naaimOfficial(Data("<html>Access denied</html>".utf8), now: now)) == nil, "HTTP200 error rejected")
    try check((try? Parsers.naaimReports(reports, now: now.addingTimeInterval(-20*86400))) == nil, "future report rejected")
    let text = String(decoding: reports, as: UTF8.self)
    try check((try? Parsers.naaimReports(Data(text.replacingOccurrences(of: "87.7", with: "287.7").utf8), now: now)) == nil, "impossible exposure rejected")
    var leveraged = value; leveraged.value = 125
    try check(leveraged.value == 125 && leveraged.position == 0.8125, "leverage not clipped to 100")
    let old = Data("{\"version\":1}".utf8)
    let cache = try JSONDecoder().decode(Snapshot.self, from: old)
    try check(cache.naaim == nil, "legacy cache migration")
    let roundTrip = try JSONDecoder().decode(Snapshot.self, from: JSONEncoder().encode(Snapshot(naaim: value)))
    try check(roundTrip.naaim?.value == 87.7, "new feed cache roundtrip")
    func reportFixture(_ text: String) throws -> Data {
        try JSONSerialization.data(withJSONObject: [["link":"https://www.eoption.com/market-review-december-03-2026/", "title":["rendered":"Market Review: December 3, 2026"], "content":["rendered":"<p>" + text + "</p>"]]])
    }
    let decemberNow = isoDate("2026-12-04T02:00:00Z")!
    let combined = "Sentiment data: 1) NAAIM Exposure: 48.1. Down from 54.5 last week. 2) The bull-bear spread in the American Association of Individual Investors (AAII) weekly survey was +8%. Bulls rose to 42.7%, Neutrals rose to 22.6%, Bears fell to 34.7%."
    let correct = try Parsers.naaimReports(reportFixture(combined), now: decemberNow)
    try check(correct.value == 48.1 && correct.previous == 54.5, "colon exposure with sentence-ending decimal ignores adjacent AAII")
    try check(correct.change.map { abs($0 + 6.4) < 1e-8 } ?? false, "correct manager reduction")
    let missing = combined.replacingOccurrences(of: "NAAIM Exposure: 48.1. Down from 54.5 last week.", with: "NAAIM reading unavailable.")
    try check((try? Parsers.naaimReports(reportFixture(missing), now: decemberNow)) == nil, "missing NAAIM cannot borrow AAII bullish value")
    let noPrior = "NAAIM exposure is at 48.1. AAII bulls rose to 42.7% from 37.1 prior week."
    let noPriorValue = try Parsers.naaimReports(reportFixture(noPrior), now: decemberNow)
    try check(noPriorValue.value == 48.1 && noPriorValue.previous == nil, "AAII prior cannot become manager prior")
    let november = try Parsers.naaimReports(reportFixture("The latest NAAIM Exposure Index (Nov 25) is at 54.5 hovering just above its 6-month low of 51.2"), now: decemberNow)
    try check(november.value == 54.5, "parenthesized date followed by is at still parsed")
    try check((try? Parsers.naaimReports(reportFixture(combined.replacingOccurrences(of: "48.1.", with: "248.1.")), now: decemberNow)) == nil, "out-of-range colon reading rejected")
    print("\(count) NAAIM source, date, direction and migration checks passed")
}

func runExposureChartChecks(fixtures: String) throws {
    var count = 0
    func check(_ value: Bool, _ name: String) throws { guard value else { throw FeedError(text: "FAIL: " + name) }; count += 1 }
    let dir = URL(fileURLWithPath: fixtures), now = isoDate("2026-10-31T03:00:00Z")!
    let html = try Data(contentsOf: dir.appendingPathComponent("verify-1"))
    let ocr = try String(contentsOf: dir.appendingPathComponent("chart-ocr.txt"), encoding: .utf8)
    let value = try Parsers.naaimChart(html, ocr: ocr, now: now)
    try check(value.value == 76.84 && value.reportedChange == -10.8, "real chart and article agree")
    try check(nyDay(value.sourceDate) == "2026-10-28" && nyDay(value.reportDate!) == "2026-10-30", "observation and publication dates stay distinct")
    try check(value.previous == nil && value.change == -10.8, "rounded printed change does not invent an exact prior level")
    try check(value.tone < 0 && value.changeCaption == "减仓 ≈-10.8", "reduction green with approximate source change")
    try check((try? Parsers.naaimChart(html, ocr: ocr.replacingOccurrences(of: "76.8 on", with: "86.8 on"), now: now)) == nil, "mismatched chart rejected")
    try check((try? Parsers.naaimChart(html, ocr: ocr.replacingOccurrences(of: "Oct 28, 2026", with: "Jul 28, 2026"), now: now)) == nil, "new article cannot launder an old chart")
    try check((try? Parsers.naaimChart(html, ocr: ocr.replacingOccurrences(of: "Oct 28, 2026", with: "Nov 28, 2026"), now: now)) == nil, "future chart rejected")
    try check((try? Parsers.naaimChart(html, ocr: "No NAAIM text", now: now)) == nil, "OCR failure rejected")
    let older = ManagerExposure(value: 87.7, previous: 74.5, sourceDate: isoDate("2026-10-23T04:00:00Z")!, fetchedAt: now, sourceURL: "https://www.eoption.com/", sourceName: "eOption", delayed: false, dateKind: "report")
    try check(ExposureSelection.newest([value,older])?.value == 76.84 && ExposureSelection.newest([older,value])?.value == 76.84, "newest source chosen independent of response order")
    try check(ExposureSelection.newest([]) == nil, "empty sources fall through")
    let restored = try JSONDecoder().decode(ManagerExposure.self, from: JSONEncoder().encode(value))
    try check(restored.change == -10.8 && restored.previous == nil, "new metadata survives persistence")
    try check(!older.warning(now: now).isEmpty, "weekly rather than ten-day stale warning")
    let modernHTML = Data("The Daily Chartbook Nov 13 2026 Off NAAIM Exposure Index Active managers have cut exposure, pushing the NAAIM Exposure Index down to 72.90.".utf8)
    let modernOCR = "NAAIM Exposure 72.9 on Nov 11, 2026 (-5.7 vs prior); 8-week moving average 80.3 (+0.1)"
    let modernNow = isoDate("2026-11-13T15:00:00Z")!
    let modern = try Parsers.naaimChart(modernHTML, ocr: modernOCR, now: modernNow)
    try check(modern.value == 72.9 && modern.reportedChange == -5.7 && modern.previous == nil, "updated article and shortened chart label preserve exact level and rounded change")
    try check(nyDay(modern.sourceDate) == "2026-11-11" && nyDay(modern.publicationDate) == "2026-11-13", "updated format preserves survey and publication dates")
    try check((try? Parsers.naaimChart(modernHTML, ocr: modernOCR.replacingOccurrences(of: "72.9 on", with: "78.6 on"), now: modernNow)) == nil, "updated format still rejects mismatched chart")
    try check(ExposureSelection.newest([modern,value,older])?.value == 72.9, "updated week wins source selection")
    print("\(count) NAAIM chart cross-check and source selection checks passed")
}

func runPublisherChecks(fixtures: String) throws {
    let dir = URL(fileURLWithPath: fixtures), now = isoDate("2026-11-20T12:00:00Z")!
    let home = try Data(contentsOf: dir.appendingPathComponent("verify-2"))
    let html = try Data(contentsOf: dir.appendingPathComponent("dcb-1"))
    let ocr = try String(contentsOf: dir.appendingPathComponent("dcb-ocr.txt"), encoding: .utf8)
    let links = try Parsers.chartbookLinks(home)
    var count = 0
    func check(_ condition: Bool, _ name: String) throws { guard condition else { throw FeedError(text: "FAIL: " + name) }; count += 1 }
    try check(links.count == 1 && links[0].path.hasSuffix("-d02b"), "only matching public post discovered")
    let url = links[0], value = try Parsers.naaimPublisher(html, ocr: ocr, url: links[0], now: now)
    try check(value.value == 51.2 && value.change == -21.7 && value.previous == nil, "publisher rounded level and change")
    try check(nyDay(value.sourceDate) == "2026-11-18" && nyDay(value.publicationDate) == "2026-11-19", "survey date distinct from actual publisher timestamp")
    for (bad, name) in [(ocr.replacingOccurrences(of: "Exposure: 51.2", with: "Exposure: 61.2"), "conflicting level"),
                         (ocr.replacingOccurrences(of: "1W change: -21.7", with: "1W change: -11.7"), "conflicting change"),
                         (ocr.replacingOccurrences(of: "through Nov 18", with: "through Nov 11"), "conflicting dates"),
                         (ocr.replacingOccurrences(of: "Nov 18, 2026", with: "Nov 28, 2026"), "future chart"),
                         (ocr.replacingOccurrences(of: "Nov 18, 2026", with: "Oct 18, 2026"), "old chart in new article")] {
        try check((try? Parsers.naaimPublisher(html, ocr: bad, url: url, now: now)) == nil, name + " rejected")
    }
    let paid = Data(String(decoding: html, as: UTF8.self).replacingOccurrences(of: "\"isAccessibleForFree\":true", with: "\"isAccessibleForFree\":false").utf8)
    try check((try? Parsers.chartbookArticle(paid)) == nil, "gated article rejected")
    try check((try? Parsers.naaimPublisher(html, ocr: ocr, url: url, now: now.addingTimeInterval(-86400))) == nil, "future publication rejected")
    try check(value.tone < 0, "manager reduction remains green")
    print("\(count) publisher discovery and original chart checks passed")
}
