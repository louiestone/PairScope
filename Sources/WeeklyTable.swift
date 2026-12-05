import Foundation

extension Parsers {
    static let tableURL = URL(string: "https://quantral.com/blog/stock-market-sentiment")!
    // Only the explicitly attributed survey end date may select a row.
    static func weeklyTable(_ data: Data, now: Date) throws -> Survey {
        let html = String(decoding: data, as: UTF8.self)
        func groups(_ pattern: String, _ input: String) -> [[String]] {
            guard let r = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive, .dotMatchesLineSeparators]) else { return [] }
            return r.matches(in: input, range: NSRange(input.startIndex..., in: input)).map { m in
                (1..<m.numberOfRanges).compactMap { Range(m.range(at: $0), in: input).map { String(input[$0]) } }
            }
        }
        func plain(_ s: String) -> String {
            s.replacingOccurrences(of: "<[^>]+>", with: " ", options: .regularExpression)
                .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let visible = html.replacingOccurrences(of: #"(?is)<script\b[^>]*>.*?</script>"#, with: " ", options: .regularExpression)
        let error = FeedError(text: "备用调查表缺少可核验的截止日或三项比例")
        guard let g = groups(#"AAII figures are from the AAII Investor Sentiment Survey, weeks ending [A-Za-z]+ [0-9]{1,2} to ([A-Za-z]+ [0-9]{1,2}), ([0-9]{4})"#, plain(visible)).first else { throw error }
        let df = DateFormatter(); df.locale = Locale(identifier: "en_US_POSIX"); df.timeZone = nyZone; df.dateFormat = "MMMM d, yyyy"; df.isLenient = false
        guard let end = df.date(from: g[0] + ", " + g[1]), end <= now, now.timeIntervalSince(end) <= 14*86400,
              WeeklyIndicator.aaii.calendar.component(.weekday, from: end) == 4 else { throw error }
        for table in groups(#"<table\b[^>]*>(.*?)</table>"#, visible) {
            let headings = groups(#"<th\b[^>]*>(.*?)</th>"#, table[0]).map { plain($0[0]) }
            guard headings == ["Week ending", "Bullish", "Neutral", "Bearish"] else { continue }
            for row in groups(#"<tr\b[^>]*>(.*?)</tr>"#, table[0]) {
                let cells = groups(#"<td\b[^>]*>(.*?)</td>"#, row[0]).map { plain($0[0]) }
                guard cells.count == 4, cells[0] == g[0] else { continue }
                let shares = cells.dropFirst().compactMap { cell -> Double? in
                    guard cell.hasSuffix("%"), let x = Double(cell.dropLast()), x.isFinite, (0...100).contains(x) else { return nil }; return x
                }
                guard shares.count == 3, abs(shares.reduce(0,+)-100) < 0.6 else { throw error }
                return Survey(bullish: shares[0], neutral: shares[1], bearish: shares[2], published: end, fetchedAt: now, sourceURL: tableURL.absoluteString, weekEnding: end, sourceName: "Quantral · AAII 周度表", dateKind: "survey")
            }
        }
        throw error
    }
}
