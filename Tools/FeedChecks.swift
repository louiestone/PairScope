import Foundation

// Run with the native audit fixtures, without touching application preferences/cache.
func runFeedChecks(_ path: String) async throws {
    func data(_ name: String) throws -> Data { try Data(contentsOf: URL(fileURLWithPath: path).appendingPathComponent(name)) }
    func check(_ condition: Bool, _ description: String) throws {
        guard condition else { throw FeedError(text: "FAIL: " + description) }
        print("PASS: " + description)
    }
    let fullData = try data("query1-2y-QQQ")
    var attempts: [String] = []
    let fallback = try await Network.stock("QQQ", fetch: { url in
        attempts.append(url.host!)
        if url.host!.hasPrefix("query1") { throw URLError(.timedOut) }
        return fullData
    })
    try check(attempts.count == 2 && fallback.endpoint == "query2.finance.yahoo.com", "primary timeout switches to query2")
    attempts = []
    let staleData: Data = try {
        var root = try JSONSerialization.jsonObject(with: fullData) as! [String:Any]
        var chart = root["chart"] as! [String:Any]
        var results = chart["result"] as! [[String:Any]]
        var meta = results[0]["meta"] as! [String:Any]
        meta["regularMarketTime"] = fallback.quoteTime.timeIntervalSince1970 - 60
        results[0]["meta"] = meta; chart["result"] = results; root["chart"] = chart
        return try JSONSerialization.data(withJSONObject: root)
    }()
    let recovered = try await Network.stock("QQQ", minimumTime: fallback.quoteTime, fetch: { url in
        attempts.append(url.host!)
        return url.host!.hasPrefix("query1") ? staleData : fullData
    })
    try check(attempts.count == 2 && recovered.quoteTime == fallback.quoteTime, "older primary quote is rejected before fallback")
    attempts = []
    do {
        _ = try await Network.stock("QQQ", fetch: { url in attempts.append(url.host!); throw URLError(.notConnectedToInternet) })
        throw FeedError(text: "both nodes failing must not succeed")
    } catch is URLError { try check(attempts.count == 2, "both nodes fail after exactly two attempts") }
    let now = Date(timeIntervalSince1970: 1792677000)
    var full: [String:PriceSeries] = [:], merged: [String:PriceSeries] = [:]
    for symbol in Settings().symbols {
        full[symbol] = try Parsers.yahoo(data("query1-2y-" + symbol), expected: symbol, now: now)
        let recent = try Parsers.yahoo(data("query1-5d-" + symbol), expected: symbol, now: now)
        merged[symbol] = try PriceMerge.recent(recent, into: full[symbol]!)
        try check(merged[symbol]!.bars.count == full[symbol]!.bars.count, symbol + " increment preserves full calendar")
    }
    for symbol in Settings().pairSymbols {
        let a = Engine.pair(numerator: full[symbol]!, benchmark: full["QQQ"]!, period: 35, now: now)
        let b = Engine.pair(numerator: merged[symbol]!, benchmark: merged["QQQ"]!, period: 35, now: now)
        try check(a.points.count == b.points.count && zip(a.points,b.points).allSatisfy { abs($0.value-$1.value) < 0.0000001 && $0.complete == $1.complete }, symbol + " incremental ROC35 equals full reload")
    }
    let a = RSIEngine.calculate(full["QQQ"]!, now: now), b = RSIEngine.calculate(merged["QQQ"]!, now: now)
    try check(a.points.count == b.points.count && zip(a.points,b.points).allSatisfy { abs($0.value-$1.value) < 0.0000001 }, "incremental Wilder RSI6 equals full reload")
    try check((try? Parsers.aaiiPage(data("aaii-main"), now: now)) == nil, "real AAII HTTP200 protection response is rejected")
    print("14 transport, live-fixture merge and indicator equivalence checks passed")
}
