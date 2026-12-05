import Foundation

struct RSIPoint: Identifiable {
    let day: String
    let value: Double
    let complete: Bool
    let calendarIndex: Int
    var id: String { day }
    var date: Date { ISO8601DateFormatter().date(from: day + "T12:00:00Z")! }
    var state: String { value >= 75 ? "超买确认" : value <= 22 ? "超卖确认" : "区间内" }
}
struct RSIResult {
    let symbol: String
    let points: [RSIPoint]
    var latest: RSIPoint? { points.last }
    var confirmed: RSIPoint? { points.last(where: \.complete) }
    var entries: [RSIPoint] {
        let closed = points.filter(\.complete)
        guard closed.count > 1 else { return [] }
        return (1..<closed.count).compactMap { i in
            let a = closed[i-1], b = closed[i]
            guard b.calendarIndex == a.calendarIndex+1 else { return nil }
            return (a.value < 75 && b.value >= 75) || (a.value > 22 && b.value <= 22) ? b : nil
        }
    }
    func lastEntry(overbought: Bool) -> RSIPoint? {
        entries.last { overbought ? $0.value >= 75 : $0.value <= 22 }
    }

}
enum RSIEngine {
    // Wilder RSI: first N gains/losses use their arithmetic means; subsequent
    // means use (previous*(N-1)+current)/N, the conventional RMA smoothing.
    static func calculate(_ series: PriceSeries, period: Int = 6, now: Date = Date()) -> RSIResult {
        guard period > 0 else { return RSIResult(symbol: series.symbol, points: []) }
        var result: [RSIPoint] = []
        var previous: Double?
        var count = 0, gain = 0.0, loss = 0.0
        for (index, bar) in series.bars.sorted(by: { $0.date < $1.date }).enumerated() {
            guard let close = bar.close, close.isFinite, close > 0 else {
                previous = nil; count = 0; gain = 0; loss = 0; continue
            }
            guard let prior = previous else { previous = close; continue }
            previous = close
            let delta = close-prior, up = max(0, delta), down = max(0, -delta)
            count += 1
            if count <= period {
                gain += up; loss += down
                guard count == period else { continue }
                gain /= Double(period); loss /= Double(period)
            } else {
                gain = (gain*Double(period-1)+up)/Double(period)
                loss = (loss*Double(period-1)+down)/Double(period)
            }
            let value = gain+loss == 0 ? 50 : 100*gain/(gain+loss)
            result.append(RSIPoint(day: bar.day, value: value, complete: series.complete(bar, now: now), calendarIndex: index))
        }
        return RSIResult(symbol: series.symbol, points: result)
    }
}
