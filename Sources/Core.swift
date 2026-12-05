import Foundation
#if canImport(FoundationXML)
import FoundationXML
#endif

let nyZone = TimeZone(identifier: "America/New_York")!
func nyDay(_ date: Date) -> String { let f = DateFormatter(); f.timeZone = nyZone; f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd"; return f.string(from: date) }
func shortDate(_ date: Date, time: Bool = false, zone: TimeZone = nyZone) -> String { let f = DateFormatter(); f.timeZone = zone; f.locale = Locale(identifier: "zh_CN"); f.dateFormat = time ? "MM/dd HH:mm" : "MM/dd"; return f.string(from: date) }
func signed(_ value: Double, decimals: Int = 2) -> String { String(format: "%+.\(decimals)f", value) }
func isoDate(_ string: String) -> Date? { let f = ISO8601DateFormatter(); if let d = f.date(from: string) { return d }; f.formatOptions.insert(.withFractionalSeconds); return f.date(from: string) }
struct FeedError: LocalizedError { var text: String; var errorDescription: String? { text } }
struct Settings: Codable, Equatable {
    var period = 35
    var first = "VTV"
    var second = "CGDV"
    var benchmark = "QQQ"
    var third: String? = nil
    var fourth: String? = nil
    var refreshSeconds = 30
    var plotDays = 60
    var appearance = "system"
    var pinned = false
    var pairSymbols: [String] { [first, second, third ?? "SCHD", fourth ?? "XLP"] }
    var priceKey: String { (pairSymbols + [benchmark]).joined(separator: "/") }
    var symbols: [String] { Array(Set(pairSymbols + [benchmark, "QQQ"])).sorted() }
    func validated() throws -> Settings {
        guard (1...252).contains(period), [0,30,60,300,900].contains(refreshSeconds), [20,60,120].contains(plotDays) else { throw FeedError(text: "ROC 周期需为 1–252，刷新与图表范围请使用列表选项。") }
        var result = self
        result.first = first.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        result.second = second.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        result.benchmark = benchmark.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        result.third = (third ?? "SCHD").trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        result.fourth = (fourth ?? "XLP").trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        for symbol in result.symbols { guard symbol.range(of: "^[A-Z0-9^.=\\-]{1,20}$", options: .regularExpression) != nil else { throw FeedError(text: "标的代码无效，请输入例如 VTV、CGDV、QQQ 的行情代码。") } }
        guard ["system", "light", "dark"].contains(appearance) else { throw FeedError(text: "外观选项无效") }
        return result
    }
}
struct Bar: Codable { var date: Date; var close: Double?; var day: String { nyDay(date) } }
struct PriceSeries: Codable {
    var symbol: String
    var bars: [Bar]
    var quote: Double
    var quoteTime: Date
    var regularStart: Date
    var regularEnd: Date
    var fetchedAt: Date
    var sourceURL: String
    var currency = "USD"
    var historyFetchedAt: Date? = nil
    var endpoint: String? = nil
    func complete(_ bar: Bar, now: Date) -> Bool {
        let day = bar.day
        if day != nyDay(now) { return day < nyDay(now) }
        guard day == nyDay(regularEnd), now >= regularEnd.addingTimeInterval(60) else { return false }
        return quoteTime >= regularEnd.addingTimeInterval(-60)
    }
}
struct PricePack: Codable { var key: String; var series: [String: PriceSeries]; var fetchedAt: Date }
struct Survey: Codable { var bullish: Double; var neutral: Double; var bearish: Double; var published: Date; var fetchedAt: Date; var sourceURL: String; var weekEnding: Date? = nil; var primaryIssue: String? = nil; var sourceName: String? = nil; var dateKind: String? = nil; var officialObservationDate: Date? = nil; var officialCheckedAt: Date? = nil; var spread: Double { bullish - bearish }
    var observationDate: Date {
        if let weekEnding { return weekEnding }
        var calendar = Calendar(identifier: .gregorian); calendar.timeZone = nyZone
        let days = (calendar.component(.weekday, from: published) - 4 + 7) % 7
        return calendar.startOfDay(for: calendar.date(byAdding: .day, value: -days, to: published)!)
    }
    var dateCaption: String { weekEnding.map { shortDate($0) + " 周截止" } ?? shortDate(published) + (dateKind == "report" ? " 报道" : " 文章发布") }
}
struct FearGreed: Codable { var score: Double; var rating: String; var previousClose: Double?; var sourceTime: Date; var fetchedAt: Date; var sourceURL: String; var dailyArchive: Bool? }
struct FeedCheck: Codable {
    var completedAt: Date
    var error: String
}
struct Snapshot: Codable { var version = 1; var prices: PricePack?; var survey: Survey?; var fearGreed: FearGreed?; var naaim: ManagerExposure? = nil; var checks: [String: FeedCheck]? = nil }
struct ROCPoint: Identifiable { var id: String { day }; var day: String; var date: Date; var value: Double; var complete: Bool; var calendarIndex: Int }
struct CrossSignal: Identifiable {
    var point: ROCPoint; var up: Bool
    var id: String { point.day }; var day: String { point.day }
    var label: String { up ? "向上确认" : "向下确认" }
}
struct PairResult: Identifiable {
    var id: String { numerator + "/" + benchmark }
    var numerator: String; var benchmark: String; var period: Int
    var points: [ROCPoint]; var quoteTime: Date; var quoteSkew: TimeInterval
    var latest: ROCPoint? { points.last }
    var confirmed: ROCPoint? { points.last(where: { $0.complete }) }
    var crosses: [CrossSignal] {
        let closed = points.filter(\.complete)
        guard closed.count > 1 else { return [] }
        return (1..<closed.count).compactMap { index in
            let a = closed[index - 1], b = closed[index]
            guard b.calendarIndex == a.calendarIndex + 1 else { return nil }
            if a.value <= 0 && b.value > 0 { return CrossSignal(point: b, up: true) }
            if a.value >= 0 && b.value < 0 { return CrossSignal(point: b, up: false) }
            return nil
        }
    }
    var lastCross: CrossSignal? { crosses.last }
    func lastCross(up: Bool) -> CrossSignal? { crosses.last { $0.up == up } }

}
enum Engine {
    static func roc(current: Double, prior: Double) -> Double? { guard current.isFinite, prior.isFinite, current > 0, prior > 0 else { return nil }; return (current / prior - 1) * 100 }
    static func pair(numerator: PriceSeries, benchmark: PriceSeries, period: Int, now: Date = Date()) -> PairResult {
        let base = benchmark.bars.sorted { $0.date < $1.date }
        let top = Dictionary(numerator.bars.map { ($0.day, $0) }, uniquingKeysWith: { _, b in b })
        var ratios: [Double?] = []
        var complete: [Bool] = []
        for b in base {
            if let a = top[b.day], let ac = a.close, let bc = b.close, ac > 0, bc > 0, ac.isFinite, bc.isFinite {
                ratios.append(ac / bc); complete.append(numerator.complete(a, now: now) && benchmark.complete(b, now: now))
            } else { ratios.append(nil); complete.append(false) }
        }
        var points: [ROCPoint] = []
        if period > 0 && base.count > period {
            for i in period..<base.count {
                guard let r = ratios[i], let old = ratios[i-period], let value = roc(current: r, prior: old) else { continue }
                points.append(ROCPoint(day: base[i].day, date: base[i].date, value: value, complete: complete[i], calendarIndex: i))
            }
        }
        return PairResult(numerator: numerator.symbol, benchmark: benchmark.symbol, period: period, points: points, quoteTime: min(numerator.quoteTime, benchmark.quoteTime), quoteSkew: abs(numerator.quoteTime.timeIntervalSince(benchmark.quoteTime)))
    }
}

private struct YahooEnvelope: Decodable {
    struct Chart: Decodable { var result: [YahooResult]? }
    var chart: Chart
}
private struct YahooResult: Decodable {
    struct Meta: Decodable {
        struct Periods: Decodable { struct Period: Decodable { var start: Double; var end: Double }; var regular: Period }
        var symbol: String; var currency: String?; var regularMarketPrice: Double?; var regularMarketTime: Double?; var currentTradingPeriod: Periods?
    }
    struct Indicators: Decodable { struct Quote: Decodable { var close: [Double?] }; var quote: [Quote] }
    var meta: Meta; var timestamp: [Double]?; var indicators: Indicators
}
enum Parsers {
    static func yahoo(_ data: Data, expected: String, now: Date = Date()) throws -> PriceSeries {
        let envelope = try JSONDecoder().decode(YahooEnvelope.self, from: data)
        guard let result = envelope.chart.result?.first, result.meta.symbol.uppercased() == expected.uppercased(),
              let times = result.timestamp, let closes = result.indicators.quote.first?.close, times.count == closes.count,
              let quote = result.meta.regularMarketPrice, quote > 0, let quoteTime = result.meta.regularMarketTime,
              let regular = result.meta.currentTradingPeriod?.regular else { throw FeedError(text: "\(expected) 行情结构不完整或代码不一致") }
        var bars = zip(times, closes).map { Bar(date: Date(timeIntervalSince1970: $0.0), close: $0.1) }.sorted { $0.date < $1.date }
        guard bars.count >= 3, Set(bars.map(\.day)).count == bars.count, Date(timeIntervalSince1970: quoteTime) <= now.addingTimeInterval(300) else { throw FeedError(text: "\(expected) 日期不完整、重复或来自未来") }
        // Yahoo can leave the latest daily close null after the session ends,
        // while its regular-market quote already contains that day's final trade.
        // Fill only the matching date; never carry a quote into a different day.
        let qt = Date(timeIntervalSince1970: quoteTime)
        if let index = bars.lastIndex(where: { $0.day == nyDay(qt) }),
           bars[index].close == nil || (qt >= Date(timeIntervalSince1970: regular.start) && qt <= Date(timeIntervalSince1970: regular.end)) {
            bars[index].close = quote
        }
        return PriceSeries(symbol: expected, bars: bars, quote: quote, quoteTime: qt, regularStart: Date(timeIntervalSince1970: regular.start), regularEnd: Date(timeIntervalSince1970: regular.end), fetchedAt: now, sourceURL: "https://finance.yahoo.com/quote/\(expected)/history/", currency: result.meta.currency ?? "未知")
    }
    static func cnn(_ data: Data, now: Date = Date()) throws -> FearGreed {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any], let f = root["fear_and_greed"] as? [String: Any], let score = f["score"] as? Double, score.isFinite, (0...100).contains(score), let stamp = f["timestamp"] as? String, let date = isoDate(stamp), date <= now.addingTimeInterval(300) else { throw FeedError(text: "CNN 指数返回格式或日期无效") }
        return FearGreed(score: score, rating: f["rating"] as? String ?? "", previousClose: f["previous_close"] as? Double, sourceTime: date, fetchedAt: now, sourceURL: "https://www.cnn.com/markets/fear-and-greed")
    }
    static func aaiiPage(_ data: Data, now: Date = Date()) throws -> Survey {
        guard let html = String(data: data, encoding: .utf8) else { throw FeedError(text: "AAII 官网编码无效") }
        let text = html.replacingOccurrences(of: "(?is)<(script|style)\\b[^>]*>.*?</\\1>", with: " ", options: .regularExpression)
            .replacingOccurrences(of: "<[^>]+>", with: " ", options: .regularExpression)
            .replacingOccurrences(of: "&nbsp;|&#160;", with: " ", options: .regularExpression)
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
        func captures(_ pattern: String, in input: String) -> [String]? {
            guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
                  let match = regex.firstMatch(in: input, range: NSRange(input.startIndex..., in: input)) else { return nil }
            return (1..<match.numberOfRanges).compactMap { Range(match.range(at: $0), in: input).map { String(input[$0]) } }
        }
        guard let parts = captures("This week.{0,30}results\\s+Week ending ([A-Za-z]+ [0-9]{1,2}, [0-9]{4})(.{0,600}?)Bull.{0,10}Bear Spread", in: text), parts.count == 2 else {
            throw FeedError(text: "AAII 官网未返回本周调查结果（可能被访问保护拦截）")
        }
        let formatter = DateFormatter(); formatter.locale = Locale(identifier: "en_US_POSIX"); formatter.timeZone = nyZone; formatter.dateFormat = "MMMM d, yyyy"
        guard let ending = formatter.date(from: parts[0]), ending <= now,
              let bull = captures("Bullish\\s+([0-9.]+)%", in: parts[1])?.first.flatMap(Double.init),
              let neutral = captures("Neutral\\s+([0-9.]+)%", in: parts[1])?.first.flatMap(Double.init),
              let bear = captures("Bearish\\s+([0-9.]+)%", in: parts[1])?.first.flatMap(Double.init),
              [bull, neutral, bear].allSatisfy({ $0.isFinite && (0...100).contains($0) }), abs(bull+neutral+bear-100) < 0.6 else { throw FeedError(text: "AAII 官网比例或周日期无效") }
        return Survey(bullish: bull, neutral: neutral, bearish: bear, published: ending, fetchedAt: now, sourceURL: "https://www.aaii.com/sentimentsurvey", weekEnding: ending)
    }
    static func aaii(_ data: Data, now: Date = Date()) throws -> Survey {
        let delegate = RSSReader(); let parser = XMLParser(data: data); parser.delegate = delegate
        guard parser.parse() else { throw FeedError(text: "AAII 官方 RSS 无法解析") }
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
        let articles = delegate.items.filter { $0.title.lowercased().contains("aaii sentiment survey:") }.compactMap { item -> (RSSReader.Item, Date)? in guard let date = f.date(from: item.date) else { return nil }; return (item, date) }.sorted { $0.1 > $1.1 }
        guard let (item, published) = articles.first, published <= now.addingTimeInterval(3600), URL(string: item.link)?.host == "insights.aaii.com" else { throw FeedError(text: "AAII 未找到有效的最新官方调查文章") }
        let text = item.content.replacingOccurrences(of: "<[^>]+>", with: " ", options: .regularExpression)
        let summary = text.range(of: "Sentiment Survey results:", options: .caseInsensitive).map { String(text[$0.upperBound...]) }
        let results = summary.map { part in part.range(of: "Historical averages", options: .caseInsensitive).map { String(part[..<$0.lowerBound]) } ?? part }
        func percentage(_ label: String) -> Double? {
            var patterns = [(label + #" sentiment,(?:(?!Bullish sentiment|Neutral sentiment|Bearish sentiment).){1,220}?\bto\s+([0-9]+(?:\.[0-9]+)?)%"#, text)]
            if let results { patterns.append((label + #":\s*([0-9]+(?:\.[0-9]+)?)%"#, results)) }
            for (pattern, body) in patterns {
                if let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive, .dotMatchesLineSeparators]),
                   let m = regex.firstMatch(in: body, range: NSRange(body.startIndex..., in: body)),
                   let r = Range(m.range(at: 1), in: body) { return Double(body[r]) }
            }
            return nil
        }
        guard let bullish = percentage("Bullish"), let neutral = percentage("Neutral"), let bearish = percentage("Bearish"), [bullish,neutral,bearish].allSatisfy({ (0...100).contains($0) }), abs(bullish + neutral + bearish - 100) < 0.6 else { throw FeedError(text: "AAII 最新文章缺少完整比例；保留旧数据，不替换为更早文章") }
        return Survey(bullish: bullish, neutral: neutral, bearish: bearish, published: published, fetchedAt: now, sourceURL: item.link)
    }
}
private final class RSSReader: NSObject, XMLParserDelegate {
    struct Item { var title = ""; var date = ""; var link = ""; var content = "" }
    var items: [Item] = []; var current: Item?; var element = ""
    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName qName: String?, attributes attributeDict: [String : String] = [:]) { element = elementName; if elementName == "item" { current = Item() } }
    func append(_ string: String) {
        guard current != nil else { return }
        switch element { case "title": current!.title += string; case "pubDate": current!.date += string; case "link": current!.link += string; case "content:encoded": current!.content += string; default: break }
    }
    func parser(_ parser: XMLParser, foundCharacters string: String) { append(string) }
    func parser(_ parser: XMLParser, foundCDATA CDATABlock: Data) { if let text = String(data: CDATABlock, encoding: .utf8) { append(text) } }
    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) { if elementName == "item", let item = current { items.append(item); current = nil }; element = "" }
}
enum RefreshPolicy {
    static func active(_ prices: PricePack?, now: Date) -> Bool {
        // A current exchange session overrides the weekday fallback, including half-days.
        if let p = prices?.series.values.first, nyDay(p.regularStart) == nyDay(now) {
            return now >= p.regularStart && now < p.regularEnd.addingTimeInterval(120)
        }
        var calendar = Calendar(identifier: .gregorian); calendar.timeZone = nyZone
        let c = calendar.dateComponents([.weekday, .hour, .minute], from: now)
        let minutes = (c.hour ?? 0)*60 + (c.minute ?? 0)
        return (2...6).contains(c.weekday ?? 1) && minutes >= 570 && minutes < 962
    }
    static func interval(_ settings: Settings, prices: PricePack?, now: Date) -> Double {
        active(prices, now: now) ? Double(settings.refreshSeconds) : max(900, Double(settings.refreshSeconds))
    }
    static func quoteStale(_ prices: PricePack?, now: Date) -> Bool {
        guard let prices else { return true }
        return now.timeIntervalSince(prices.fetchedAt) > 900 ||
            (active(prices, now: now) && prices.series.values.contains { now.timeIntervalSince($0.quoteTime) > 180 })
    }
    static func surveyStale(_ survey: Survey?, now: Date) -> Bool {
        guard let survey else { return true }
        return nyDay(survey.observationDate) < nyDay(WeeklyIndicator.aaii.completedWindow(now: now).observationDate)
    }
    static func surveyWarning(_ survey: Survey?, error: String, now: Date) -> String {
        var notices = [error]
        if surveyStale(survey, now: now) { notices.append("已到新一期发布窗口，请查看下方核验状态") }
        return notices.filter { !$0.isEmpty }.joined(separator: "；")
    }
}
enum PriceMerge {
    static func recent(_ recent: PriceSeries, into old: PriceSeries) throws -> PriceSeries {
        guard recent.symbol == old.symbol, recent.currency == old.currency,
              recent.quoteTime >= old.quoteTime,
              let first = recent.bars.first, let last = old.bars.last, first.day <= last.day else {
            throw FeedError(text: "增量行情代码、日期或币种不连续")
        }
        let oldDays = Dictionary(old.bars.map { ($0.day, $0) }, uniquingKeysWith: { _, b in b })
        // Splits/corrections in overlapping closed bars require a full history reload.
        for bar in recent.bars where bar.day < nyDay(recent.quoteTime) {
            if let a = bar.close, let b = oldDays[bar.day]?.close, abs(a-b) > max(0.0001, abs(b)*0.000001) {
                throw FeedError(text: "历史日线发生修订，需完整重载")
            }
        }
        var merged = recent
        merged.bars = old.bars.filter { $0.day < first.day } + recent.bars
        merged.historyFetchedAt = old.historyFetchedAt ?? old.fetchedAt
        return merged
    }
}
enum Network {
    static let session: URLSession = { let config = URLSessionConfiguration.ephemeral; config.timeoutIntervalForRequest = 10; config.timeoutIntervalForResource = 12; config.requestCachePolicy = .reloadIgnoringLocalCacheData; return URLSession(configuration: config) }()
    static func get(_ url: URL) async throws -> Data {
        var request = URLRequest(url: url)
        request.setValue("PairScope/2.0 (+https://github.com/louiestone/PairScope)", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else { throw FeedError(text: "来源暂不可用（HTTP \((response as? HTTPURLResponse)?.statusCode ?? 0)）") }
        guard data.count < 5_000_000 else { throw FeedError(text: "来源返回的数据异常过大") }; return data
    }
    static func stock(_ symbol: String, range: String = "2y", minimumTime: Date? = nil, fetch: (URL) async throws -> Data = Network.get) async throws -> PriceSeries {
        var lastError: Error = FeedError(text: "行情无可用节点")
        for host in ["query1", "query2"] {
            do {
                var url = URLComponents(string: "https://\(host).finance.yahoo.com/v8/finance/chart/\(symbol)")!
                url.queryItems = [URLQueryItem(name: "range", value: range), URLQueryItem(name: "interval", value: "1d"), URLQueryItem(name: "includePrePost", value: "false")]
                var value = try Parsers.yahoo(await fetch(url.url!), expected: symbol)
                guard minimumTime.map({ value.quoteTime >= $0 }) ?? true else { throw FeedError(text: "\(symbol) 节点返回更旧报价") }
                value.endpoint = host + ".finance.yahoo.com"
                if range == "2y" { value.historyFetchedAt = value.fetchedAt }
                return value
            } catch { lastError = error }
        }
        throw lastError
    }
    static func stocks(_ settings: Settings, previous: PricePack? = nil) async -> Result<PricePack, Error> {
        do {
            let values = try await withThrowingTaskGroup(of: PriceSeries.self) { group in
                for symbol in settings.symbols { group.addTask {
                    let old = previous?.key == settings.priceKey ? previous?.series[symbol] : nil
                    let historyTime = old?.historyFetchedAt ?? old?.fetchedAt ?? .distantPast
                    if let old, nyDay(historyTime) == nyDay(Date()), Date().timeIntervalSince(historyTime) < 21600 {
                        let recent = try await stock(symbol, range: "5d", minimumTime: old.quoteTime)
                        if let merged = try? PriceMerge.recent(recent, into: old) { return merged }
                    }
                    return try await stock(symbol, minimumTime: old?.quoteTime)
                } }
                var values: [String:PriceSeries] = [:]
                for try await value in group { values[value.symbol] = value }; return values
            }
            let pairCurrencies = (settings.pairSymbols + [settings.benchmark]).compactMap { values[$0]?.currency }
            guard Set(pairCurrencies).count == 1, pairCurrencies.first != "未知" else { throw FeedError(text: "配对标的币种不同或未知，请使用同币种的标的。") }
            return .success(PricePack(key: settings.priceKey, series: values, fetchedAt: Date()))
        } catch { return .failure(error) }
    }
}
func runChecks(fixtures: String?) throws {
    var count = 0
    func check(_ ok: @autoclosure () -> Bool, _ text: String) throws { guard ok() else { throw FeedError(text: "FAIL: " + text) }; count += 1 }
    try check(BiasTone.roc(-3) > 0 && BiasTone.roc(3) < 0, "ROC inverse long-side colors")
    try check(BiasTone.roc(0.1) == 0 && BiasTone.roc(-0.1) == 0, "ROC neutral band is white")
    try check(BiasTone.aaii(-20) > 0 && BiasTone.aaii(20) < 0 && BiasTone.aaii(0) == 0, "AAII inverse colors")
    try check(BiasTone.rsi(22) == 1 && BiasTone.rsi(75) == -1, "RSI oversold red and overbought green")
    try check(BiasTone.rsi(45) == 0 && BiasTone.rsi(50) == 0 && BiasTone.rsi(55) == 0, "RSI neutral band is white")
    try check(BiasTone.fearGreed(0) == 1 && BiasTone.fearGreed(100) == -1 && BiasTone.fearGreed(50) == 0, "fear red and greed green")
    try check(BiasTone.roc(-100) == 1 && BiasTone.roc(100) == -1, "color strength clamps at extremes")
    try check(abs(BiasTone.roc(0.100001)) < 0.000001 && BiasTone.weight(0) == 0 && BiasTone.weight(1) == 1, "continuous fade out of neutral")
    try check(abs(Engine.roc(current: 1.1, prior: 1)! - 10) < 1e-9, "ROC formula")
    try check(Engine.roc(current: 0, prior: 1) == nil, "nonpositive rejected")
    try check(Engine.roc(current: 1, prior: 0) == nil, "zero denominator")
    try check(Engine.roc(current: .infinity, prior: 1) == nil, "nonfinite rejected")
    let dates = (0..<6).map { Date(timeIntervalSince1970: 1_700_000_000 + Double($0) * 86400) }
    let now = Date(timeIntervalSince1970: 1_900_000_000)
    let b = PriceSeries(symbol: "B", bars: dates.map { Bar(date: $0, close: 10) }, quote: 10, quoteTime: dates.last!, regularStart: dates.last!, regularEnd: dates.last!.addingTimeInterval(23000), fetchedAt: now, sourceURL: "")
    var a = b; a.symbol = "A"; a.bars = zip(dates,[10.0,11,12,13,14,15]).map { Bar(date: $0.0, close: $0.1) }
    let pair = Engine.pair(numerator: a, benchmark: b, period: 2, now: now)
    try check(pair.points.count == 4 && abs(pair.points[0].value - 20) < 1e-8, "N=2 uses two trading rows")
    a.bars.remove(at: 1)
    let gap = Engine.pair(numerator: a, benchmark: b, period: 2, now: now)
    try check(gap.points.first(where: { $0.calendarIndex == 3 }) == nil, "missing numerator does not compress calendar")
    try check(gap.points.last?.calendarIndex == 5, "calendar alignment preserved")
    let signals = [-2.0, 1, 2, -1, 1, -2].enumerated().map { index, value in
        ROCPoint(day: nyDay(dates[index]), date: dates[index], value: value, complete: index < 5, calendarIndex: index)
    }
    var signalPair = PairResult(numerator: "A", benchmark: "B", period: 2, points: signals, quoteTime: dates.last!, quoteSkew: 0)
    try check(signalPair.crosses.count == 3, "intraday crossing excluded")
    try check(signalPair.lastCross(up: true)?.day == signals[4].day, "latest upward confirmation date")
    try check(signalPair.lastCross(up: false)?.day == signals[3].day, "latest downward confirmation date")
    try check(signalPair.lastCross?.label == "向上确认", "latest direction label")
    signalPair.points = [signals[0],signals[4]]
    try check(signalPair.crosses.isEmpty, "missing trading dates do not create confirmation")
    func rsiSeries(_ prices: [Double?]) -> PriceSeries {
        var series = b
        series.bars = prices.enumerated().map { index, close in Bar(date: dates[0].addingTimeInterval(Double(index)*86400), close: close) }
        return series
    }
    let mixedRSI = RSIEngine.calculate(rsiSeries([10,11,10,11,10,11,10,12]), now: now)
    try check(mixedRSI.points.count == 2 && abs(mixedRSI.points[0].value-50) < 1e-9, "RSI6 first seed uses six changes")
    try check(abs(mixedRSI.latest!.value-64.28571428571429) < 1e-9, "RSI6 Wilder recurrence")
    try check(RSIEngine.calculate(rsiSeries([10,11,12,13,14,15,16]), now: now).latest?.value == 100, "RSI all gains is 100")
    try check(RSIEngine.calculate(rsiSeries([16,15,14,13,12,11,10]), now: now).latest?.value == 0, "RSI all losses is zero")
    try check(RSIEngine.calculate(rsiSeries([10,10,10,10,10,10,10]), now: now).latest?.value == 50, "RSI flat price is neutral")
    try check(RSIEngine.calculate(rsiSeries([10,11,10,11,10,nil,11,12,13]), now: now).points.isEmpty, "RSI missing data resets seed")
    let rsiSignals = RSIResult(symbol: "QQQ", points: [
        RSIPoint(day: "2026-10-01", value: 74, complete: true, calendarIndex: 0),
        RSIPoint(day: "2026-10-02", value: 75, complete: true, calendarIndex: 1),
        RSIPoint(day: "2026-10-05", value: 22, complete: true, calendarIndex: 2),
        RSIPoint(day: "2026-10-06", value: 76, complete: false, calendarIndex: 3)])
    try check(rsiSignals.points[1].state == "超买确认" && rsiSignals.points[2].state == "超卖确认", "RSI thresholds inclusive")
    try check(rsiSignals.lastEntry(overbought: true)?.day == "2026-10-02", "RSI excludes intraday threshold entry")
    try check(rsiSignals.lastEntry(overbought: false)?.day == "2026-10-05", "RSI oversold confirmation date")
    let legacySettings = Data("{\"period\":35,\"first\":\"VTV\",\"second\":\"CGDV\",\"benchmark\":\"QQQ\",\"refreshSeconds\":0,\"plotDays\":120,\"appearance\":\"system\",\"pinned\":false}".utf8)
    let migrated = try JSONDecoder().decode(Settings.self, from: legacySettings).validated()
    try check(migrated.pairSymbols == ["VTV","CGDV","SCHD","XLP"] && migrated.refreshSeconds == 0 && migrated.plotDays == 120, "four pairs migrate while preserving user settings")
    try check(migrated.symbols == ["CGDV","QQQ","SCHD","VTV","XLP"], "fetch all four numerators with common benchmark")
    try check(BiasTone.emphasis(BiasTone.aaii(-2.9)) > 0.4 && BiasTone.emphasis(BiasTone.fearGreed(31)) > 0.6, "AAII and fear greed have perceptible directional tint")
    let valid = try Settings().validated(); try check(valid.period == 35, "default period")
    var invalid = Settings(); invalid.period = 0; try check((try? invalid.validated()) == nil, "invalid period rejected")
    invalid = Settings(); invalid.first = "VTV?token=x"; try check((try? invalid.validated()) == nil, "invalid symbol rejected")
    let cnn = Data("{\"fear_and_greed\":{\"score\":22.5,\"timestamp\":\"2026-10-20T13:49:28+00:00\",\"previous_close\":23.1}}".utf8)
    let f = try Parsers.cnn(cnn, now: now); try check(f.score == 22.5 && f.previousClose == 23.1, "CNN values and timestamp")
    let s = Snapshot(fearGreed: f); let restored = try JSONDecoder().decode(Snapshot.self, from: JSONEncoder().encode(s)); try check(restored.fearGreed?.score == 22.5, "cache round trip")
    let auditNow = isoDate("2026-10-22T17:00:00Z")!
    let page = Data("<section>This week's results <span>Week ending October 21, 2026</span><h3>Bullish</h3>36.9% Avg 37.5% <h3>Neutral</h3>17.3% Avg 31.0% <h3>Bearish</h3>45.8% Avg 31.5% Bull–Bear Spread: -8.9 pp</section>".utf8)
    let pageSurvey = try Parsers.aaiiPage(page, now: auditNow)
    try check(abs(pageSurvey.spread + 8.9) < 1e-9 && nyDay(pageSurvey.weekEnding!) == "2026-10-21", "AAII reads current survey rather than historical averages")
    try check(!RefreshPolicy.surveyStale(pageSurvey, now: auditNow), "current weekly survey is fresh")
    try check(pageSurvey.dateCaption.contains("周截止"), "survey ending date is not publication date")
    let blocked = Data("<html>Request unsuccessful. Incapsula incident ID:123</html>".utf8)
    try check((try? Parsers.aaiiPage(blocked, now: auditNow)) == nil, "HTTP 200 protection page is rejected")
    try check((try? Parsers.aaiiPage(Data(String(decoding: page, as: UTF8.self).replacingOccurrences(of: "17.3%", with: "90.0%").utf8), now: auditNow)) == nil, "invalid AAII percentage sum rejected")
    try check((try? Parsers.aaiiPage(page, now: auditNow.addingTimeInterval(-86400*8))) == nil, "future survey rejected")
    var surveyPrior = pageSurvey; surveyPrior.weekEnding = isoDate("2026-10-14T04:00:00Z")!
    try check(RefreshPolicy.surveyStale(surveyPrior, now: auditNow), "last week's data flagged after Thursday morning")
    var fallbackSurvey = pageSurvey
    fallbackSurvey.primaryIssue = "来源暂不可用（HTTP 403）"
    fallbackSurvey.sourceURL = "https://insights.aaii.com/test"
    try check(RefreshPolicy.surveyWarning(fallbackSurvey, error: "", now: auditNow).isEmpty, "current fallback data does not produce a warning")
    try check(RefreshPolicy.surveyWarning(fallbackSurvey, error: "timeout", now: auditNow) == "timeout", "failed overall retrieval retains warning")
    try check(!RefreshPolicy.surveyWarning(surveyPrior, error: "", now: auditNow).isEmpty, "overdue data retains warning")
    var historical = b; historical.historyFetchedAt = dates[0]
    var incremental = b; incremental.bars = Array(b.bars.suffix(3)); incremental.quote = 11; incremental.bars[2].close = 11
    let merged = try PriceMerge.recent(incremental, into: historical)
    try check(merged.bars.count == historical.bars.count && merged.bars.last?.close == 11, "incremental merge preserves history and replaces current bar")
    try check(merged.historyFetchedAt == historical.historyFetchedAt, "incremental request does not reset full-history age")
    var changed = incremental; changed.bars[0].close = 5
    try check((try? PriceMerge.recent(changed, into: historical)) == nil, "split or closed-bar revision requires full reload")
    changed = incremental; changed.quoteTime = historical.quoteTime.addingTimeInterval(-1)
    try check((try? PriceMerge.recent(changed, into: historical)) == nil, "older quote cannot overwrite cache")
    changed = incremental; changed.currency = "EUR"
    try check((try? PriceMerge.recent(changed, into: historical)) == nil, "currency mismatch rejected")
    changed = incremental; changed.bars = [Bar(date: dates.last!.addingTimeInterval(86400*10), close: 11)]
    try check((try? PriceMerge.recent(changed, into: historical)) == nil, "nonoverlapping history requires full reload")
    try check(RefreshPolicy.interval(Settings(), prices: nil, now: auditNow) == 30, "regular market polls every 30 seconds")
    let weekend = isoDate("2026-10-24T14:00:00Z")!
    try check(RefreshPolicy.interval(Settings(), prices: nil, now: weekend) == 900, "weekend polls every 15 minutes")
    var session = b; session.regularStart = isoDate("2026-10-22T13:30:00Z")!; session.regularEnd = isoDate("2026-10-22T17:00:00Z")!
    session.quoteTime = auditNow; session.fetchedAt = auditNow
    var pack = PricePack(key: "test", series: ["B":session], fetchedAt: auditNow)
    try check(!RefreshPolicy.quoteStale(pack, now: auditNow), "fresh regular-session quote")
    pack.series["B"]!.quoteTime = auditNow.addingTimeInterval(-181)
    try check(RefreshPolicy.quoteStale(pack, now: auditNow), "fresh HTTP fetch does not disguise old quotes")
    try check(!RefreshPolicy.active(pack, now: isoDate("2026-10-22T18:00:00Z")!), "current exchange half-day close overrides standard hours")
    let legacySurvey = Data("{\"bullish\":38.7,\"neutral\":19.7,\"bearish\":41.6,\"published\":814203037,\"fetchedAt\":814203037,\"sourceURL\":\"https://insights.aaii.com/test\"}".utf8)
    let decodedSurvey = try JSONDecoder().decode(Survey.self, from: legacySurvey)
    try check(decodedSurvey.weekEnding == nil, "legacy survey cache migrates")
    if let fixtures {
        let q = try Parsers.yahoo(Data(contentsOf: URL(fileURLWithPath: fixtures + "/pair-qqq.json")), expected: "QQQ", now: Date(timeIntervalSince1970: 1_792_600_000))
        var vendor = try JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: fixtures + "/pair-qqq.json"))) as! [String: Any]
        var chart = vendor["chart"] as! [String: Any]
        var results = chart["result"] as! [[String: Any]]
        var indicators = results[0]["indicators"] as! [String: Any]
        var quotes = indicators["quote"] as! [[String: Any]]
        var closes = quotes[0]["close"] as! [Any]
        closes[closes.count-1] = NSNull(); quotes[0]["close"] = closes
        indicators["quote"] = quotes; results[0]["indicators"] = indicators
        var meta = results[0]["meta"] as! [String: Any]
        var periods = meta["currentTradingPeriod"] as! [String: Any]
        var regular = periods["regular"] as! [String: Any]
        regular["start"] = (regular["start"] as! Double)+86400
        regular["end"] = (regular["end"] as! Double)+86400
        periods["regular"] = regular; meta["currentTradingPeriod"] = periods
        results[0]["meta"] = meta; chart["result"] = results; vendor["chart"] = chart
        let recovered = try Parsers.yahoo(JSONSerialization.data(withJSONObject: vendor), expected: "QQQ", now: Date(timeIntervalSince1970: 1_792_600_000))
        try check(recovered.bars.last?.close == recovered.quote, "missing last close recovered only from same-day regular quote")
        for (symbol, expected) in [("VTV", -1.632114405290619), ("CGDV", -2.9025595673766946)] {
            let n = try Parsers.yahoo(Data(contentsOf: URL(fileURLWithPath: fixtures + "/pair-" + symbol)), expected: symbol, now: Date(timeIntervalSince1970: 1_792_600_000))
            let result = Engine.pair(numerator: n, benchmark: q, period: 35)
            try check(abs(result.points.first(where: { $0.day == "2026-10-19" })!.value - expected) < 1e-7, "\(symbol) agrees with original conversation close")
            try check(Engine.pair(numerator: n, benchmark: q, period: 20).latest?.value != result.latest?.value, "period adjustment recomputes \(symbol)")
        }
        let survey = try Parsers.aaii(Data(contentsOf: URL(fileURLWithPath: fixtures + "/pair-aaii-feed")))
        try check(survey.bullish == 38.7 && survey.bearish == 41.6 && survey.neutral == 19.7, "official AAII RSS parsed")
        try check(abs(survey.spread + 2.9) < 1e-8, "AAII spread in percentage points")
        let actualCNN = try Parsers.cnn(Data(contentsOf: URL(fileURLWithPath: fixtures + "/cnn-native.json")))
        try check(abs(actualCNN.score - 21.5428571428571) < 1e-8, "CNN agrees with official browser page")
    }
    print("\(count) calculation, calendar, parsing, and persistence checks passed")
}
