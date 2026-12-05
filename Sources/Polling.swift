import Foundation

enum Polling {
    static func weekly(_ indicator: WeeklyIndicator, observation: Date?, failed: Bool, now: Date) -> TimeInterval {
        if failed || observation == nil { return 900 }
        let next = indicator.nextWindow(now: now)
        let expected = now >= next.start ? next : indicator.completedWindow(now: now)
        return nyDay(observation!) < nyDay(expected.observationDate) ? 900 : 3600
    }
    static func due(_ last: Date, _ interval: TimeInterval, _ now: Date) -> Bool {
        now < last || now.timeIntervalSince(last) >= interval
    }
}

func checkPublicFeeds() throws {
    func check(_ v: Bool, _ message: String) throws { if !v { throw FeedError(text: message) } }
    let now = isoDate("2026-12-03T16:00:00Z")!, wed = isoDate("2026-12-02T05:00:00Z")!
    let lastWeek = wed.addingTimeInterval(-7*86400)
    try check(Polling.weekly(.aaii, observation: lastWeek, failed: false, now: now) == 900, "Retry AAII in release window")
    try check(Polling.weekly(.naaim, observation: nil, failed: false, now: now) == 900, "Unconfirmed report retries")
    try check(Polling.weekly(.aaii, observation: wed, failed: false, now: now) == 3600, "Current survey polls hourly")
    try check(Polling.weekly(.naaim, observation: wed, failed: true, now: now) == 900, "Transient failure retries")
    try check(!Polling.due(now, 60, now.addingTimeInterval(59)) && Polling.due(now, 60, now.addingTimeInterval(60)), "Separate deadlines")
    let example = """
    AAII figures are from the AAII Investor Sentiment Survey, weeks ending November 25 to December 2, 2026.
    <table><tr><th>Week ending</th><th>Bullish</th><th>Neutral</th><th>Bearish</th></tr>
    <tr><td>December 2</td><td><strong>42.7%</strong></td><td>22.6%</td><td>34.7%</td></tr></table>
    """
    let survey = try Parsers.weeklyTable(Data(example.utf8), now: now)
    try check(survey.weekEnding == wed && abs(survey.spread-8)<0.0001, "Read the exact dated AAII row")
    for bad in [example.replacingOccurrences(of: "December 2, 2026", with: "December 9, 2026"), example.replacingOccurrences(of: "22.6%", with: "62.6%"), example.replacingOccurrences(of: "<th>Bullish</th>", with: "<th>Bearish</th>")] {
        try check((try? Parsers.weeklyTable(Data(bad.utf8), now: now)) == nil, "Reject mismatched observation or schema")
    }
    let csv = "Date,Fear Greed,Rating\n2026-12-01,40,fear\n2026-12-02,39,fear"
    let daily = try CNNArchive.parse(Data(csv.utf8), now: now)
    try check(daily.daily && daily.dateLabel == "2026-12-02" && daily.previousClose == 40, "Dated CNN archive")
    var live = daily; live.dailyArchive = nil
    try check(daily.precedes(live) && !live.precedes(daily), "Keep direct same-day observation")
    for bad in [csv.replacingOccurrences(of: "39,fear", with: "109,fear"), csv.replacingOccurrences(of: "Date,", with: "Day,"), csv.replacingOccurrences(of: "12-02", with: "12-09"), csv.replacingOccurrences(of: "12-02", with: "12-01"), csv.replacingOccurrences(of: "-12-", with: "-10-")] {
        try check((try? CNNArchive.parse(Data(bad.utf8), now: now)) == nil, "Reject invalid daily archive")
    }
    let xml = """
    <rss xmlns:content="http://purl.org/rss/1.0/modules/content/"><channel><item>
    <title>AAII Sentiment Survey: Sample</title><pubDate>Thu, 03 Dec 2026 15:00:00 GMT</pubDate>
    <link>https://insights.aaii.com/p/sample</link><content:encoded><![CDATA[
    Bullish sentiment, expectations that prices will rise, increased to 42.7%.
    Neutral sentiment, expectations that prices will remain unchanged, rose to 22.6%.
    Bearish sentiment, expectations that prices will fall, fell to 34.7%.
    ]]></content:encoded></item></channel></rss>
    """
    let rss = try Parsers.aaii(Data(xml.utf8), now: now)
    try check(abs(rss.spread-8)<0.0001, "Read official RSS prose")
    print("Automatic polling and survey fallback checks passed")
}
