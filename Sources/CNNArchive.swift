import Foundation

extension FearGreed {
    var daily: Bool { dailyArchive == true }
    var dateLabel: String { daily ? nyDay(sourceTime) : shortDate(sourceTime, time: true) + " ET" }
    var sourceLabel: String { daily ? "CNN · 每日备份" : "来源 CNN" }
    func precedes(_ other: FearGreed) -> Bool {
        if nyDay(sourceTime) == nyDay(other.sourceTime), daily != other.daily { return daily }
        return sourceTime < other.sourceTime
    }
}
enum CNNArchive {
    static let url = URL(string: "https://raw.githubusercontent.com/whit3rabbit/fear-greed-data/main/fear-greed.csv")!
    static func parse(_ data: Data, now: Date) throws -> FearGreed {
        let lines = String(decoding: data, as: UTF8.self).split(whereSeparator: { $0.isNewline })
        let error = FeedError(text: "CNN 每日备份日期过旧或格式无效")
        guard lines.count >= 3, lines.first == "Date,Fear Greed,Rating" else { throw error }
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = nyZone; f.dateFormat = "yyyy-MM-dd"; f.isLenient = false
        func row(_ line: Substring) throws -> (Date, Double, String) {
            let cols = line.components(separatedBy: ",")
            guard cols.count == 3, let date = f.date(from: cols[0]), f.string(from: date) == cols[0],
                  let score = Double(cols[1]), score.isFinite, (0...100).contains(score),
                  ["extreme fear","fear","neutral","greed","extreme greed"].contains(cols[2]) else { throw error }
            return (date, score, cols[2])
        }
        let last = try row(lines[lines.count-1]), prior = try row(lines[lines.count-2])
        guard prior.0 < last.0, last.0 <= now, now.timeIntervalSince(last.0) <= 7*86400 else { throw error }
        return FearGreed(score: last.1, rating: last.2, previousClose: prior.1, sourceTime: last.0, fetchedAt: now, sourceURL: url.absoluteString, dailyArchive: true)
    }
}
extension Network {
    static func fearGreed() async -> Result<FearGreed, Error> {
        var primary: FearGreed?, issue = ""
        do {
            let live = try Parsers.cnn(await get(URL(string: "https://production.dataviz.cnn.io/index/fearandgreed/graphdata")!))
            if nyDay(live.sourceTime) == nyDay(Date()) { return .success(live) }
            primary = live
        } catch { issue = error.localizedDescription }
        do {
            let daily = try CNNArchive.parse(await get(CNNArchive.url), now: Date())
            if let primary, !primary.precedes(daily) { return .success(primary) }
            return .success(daily)
        } catch {
            if let primary { return .success(primary) }
            return .failure(FeedError(text: "直连 " + issue + "，每日备份 " + error.localizedDescription))
        }
    }
}
