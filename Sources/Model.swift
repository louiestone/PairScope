import AppKit
import SwiftUI

let pairSupport = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/PairScope")
private enum FeedResult {
    case prices(Result<PricePack, Error>)
    case cnn(Result<FearGreed, Error>)
    case survey(Result<Survey, Error>)
    case naaim(Result<ManagerExposure, Error>)
}
@MainActor final class DashboardModel: ObservableObject {
    @Published var settings: Settings
    @Published var snapshot = Snapshot()
    @Published var pairs: [PairResult] = []
    @Published var refreshing = false
    @Published var stockError = ""
    @Published var surveyError = ""
    @Published var cnnError = ""
    @Published var naaimError = ""
    private var lastNAAIMAttempt = Date.distantPast
    var naaimWarning: String { [naaimError, snapshot.naaim?.warning(now: now) ?? ""].filter { !$0.isEmpty }.joined(separator: "；") }
    @Published var diskError = ""
    @Published var lastAttempt: Date?
    @Published var now = Date()
    @Published var width = UserDefaults.standard.object(forKey: "width") as? Double ?? 390
    @Published var height = UserDefaults.standard.object(forKey: "height") as? Double ?? 730
    private var timer: Timer?
    private var lastAuto = Date.distantPast
    private var lastSurveyAttempt = Date.distantPast
    private var lastCNNAttempt = Date.distantPast
    private var stockFailures = 0
    private var refreshActivity: NSObjectProtocol?
    private var diagnostics: [String: [String: Any]] = [:]
    var autoInterval: Double {
        min(900, RefreshPolicy.interval(settings, prices: snapshot.prices, now: now) * pow(2, Double(min(stockFailures, 5))))
    }
    var autoCaption: String { settings.refreshSeconds == 0 ? "行情手动 · 指标自动" : "\(Int(autoInterval))s" }
    var surveyWarning: String {
        RefreshPolicy.surveyWarning(snapshot.survey, error: surveyError, now: now)
    }
    var cnnWarning: String {
        if !cnnError.isEmpty { return cnnError }
        if let value = snapshot.fearGreed, value.daily { return now.timeIntervalSince(value.sourceTime) > 4*86400 ? "CNN 每日备份已有四天未更新" : "" }
        if isMarketOpen, let value = snapshot.fearGreed, now.timeIntervalSince(value.sourceTime) > 1200 { return "CNN 源时间超过 20 分钟未更新" }
        return ""
    }
    private var wakeToken: NSObjectProtocol?
    let cacheFile = pairSupport.appendingPathComponent("cache.json")
    init() {
        if let data = UserDefaults.standard.data(forKey: "settings"), let loaded = try? JSONDecoder().decode(Settings.self, from: data), let valid = try? loaded.validated() { settings = valid } else { settings = Settings() }
        do {
            try FileManager.default.createDirectory(at: pairSupport, withIntermediateDirectories: true)
            if FileManager.default.fileExists(atPath: cacheFile.path) { snapshot = try JSONDecoder().decode(Snapshot.self, from: Data(contentsOf: cacheFile)) }
        } catch { diskError = "缓存无法读取：\(error.localizedDescription)" }
        recompute(); updateRefreshActivity()
        timer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }; self.now = Date(); self.updateRefreshActivity()
                await self.refresh(manual: false)
            }
        }
        RunLoop.main.add(timer!, forMode: .common)
        wakeToken = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in Task { @MainActor in if let self { await self.refresh(manual: false, wake: true) } } }
        Task { await refresh(manual: false, wake: true) }
    }
    func updateRefreshActivity() {
        let needed = settings.refreshSeconds > 0 && RefreshPolicy.active(snapshot.prices, now: Date())
        if needed && refreshActivity == nil {
            refreshActivity = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep, reason: "Refresh visible market dashboard during market hours")
        } else if !needed, let token = refreshActivity {
            ProcessInfo.processInfo.endActivity(token); refreshActivity = nil
        }
    }
    var scheme: ColorScheme? { settings.appearance == "dark" ? .dark : settings.appearance == "light" ? .light : nil }
    var stockTime: Date? { snapshot.prices?.series.values.map(\.quoteTime).min() }
    var stockOld: Bool { !stockError.isEmpty || RefreshPolicy.quoteStale(snapshot.prices, now: now) }
    var isMarketOpen: Bool { snapshot.prices?.series.values.contains { now >= $0.regularStart && now < $0.regularEnd } ?? false }
    var marketCaption: String {
        guard let time = stockTime else { return "等待行情" }
        return (isMarketOpen ? (stockOld ? "报价偏旧 · " : "盘中 · ") : "常规收盘 · ") + shortDate(time, time: true) + " 美东"
    }
    var refreshCaption: String {
        guard let time = snapshot.prices?.fetchedAt else { return "尚未成功刷新" }
        return "刷新 " + shortDate(time, time: true, zone: .current) + " 本地"
    }
    var rsi: RSIResult? {
        guard let series = snapshot.prices?.series["QQQ"] else { return nil }
        return RSIEngine.calculate(series, now: now)
    }
    func apply(_ draft: Settings) throws {
        let valid = try draft.validated(); let changed = settings.priceKey != valid.priceKey
        settings = valid; updateRefreshActivity()
        if changed { snapshot.prices = nil; pairs = []; stockError = "正在加载新配对" }
        UserDefaults.standard.set(try JSONEncoder().encode(settings), forKey: "settings")
        (NSApp.delegate as? PairAppDelegate)?.applyAppearance()
        (NSApp.delegate as? PairAppDelegate)?.applyLevel()
        recompute()
        if !refreshing && (changed || snapshot.prices == nil) { Task { await refresh(manual: true) } }
        else if changed { Task { while refreshing { try? await Task.sleep(nanoseconds: 150_000_000) }; await refresh(manual: true) } }
    }
    func setAppearance(_ appearance: String) { var draft = settings; draft.appearance = appearance; try? apply(draft) }
    func togglePinned() { var draft = settings; draft.pinned.toggle(); try? apply(draft) }
    func recompute() {
        guard let prices = snapshot.prices, prices.key == settings.priceKey, let base = prices.series[settings.benchmark] else { pairs = []; return }
        pairs = settings.pairSymbols.compactMap { symbol in guard let numerator = prices.series[symbol] else { return nil }; return Engine.pair(numerator: numerator, benchmark: base, period: settings.period, now: Date()) }
    }
    func refresh(manual: Bool = true, wake: Bool = false) async {
        guard !refreshing else { return }
        let tick = Date(), force = manual || wake
        let requested = settings
        let previous = snapshot.prices
        let needPrices = manual || (wake && (requested.refreshSeconds > 0 || previous == nil)) || (requested.refreshSeconds > 0 && Polling.due(lastAuto, autoInterval, tick))
        let surveyInterval = Polling.weekly(.aaii, observation: snapshot.survey?.observationDate, failed: !surveyError.isEmpty, now: tick)
        let managerDate = snapshot.naaim.flatMap { $0.dateKind == "survey" && !$0.delayed ? $0.sourceDate : nil }
        let managerInterval = Polling.weekly(.naaim, observation: managerDate, failed: !naaimError.isEmpty, now: tick)
        let needSurvey = force || Polling.due(lastSurveyAttempt, surveyInterval, tick)
        let needNAAIM = force || Polling.due(lastNAAIMAttempt, managerInterval, tick)
        let needCNN = force || Polling.due(lastCNNAttempt, RefreshPolicy.active(previous, now: tick) ? 60 : 900, tick)
        guard needPrices || needSurvey || needNAAIM || needCNN else { return }
        refreshing = true; lastAttempt = tick
        if needPrices { lastAuto = tick }
        if needNAAIM { lastNAAIMAttempt = Date() }
        if needSurvey { lastSurveyAttempt = Date() }
        if needCNN { lastCNNAttempt = Date() }
        let start = Date()
        await withTaskGroup(of: FeedResult.self) { group in
            if needPrices { group.addTask { .prices(await Network.stocks(requested, previous: previous)) } }
            if needCNN { group.addTask { .cnn(await Network.fearGreed()) } }
            if needSurvey { group.addTask { .survey(await Network.survey()) } }
            if needNAAIM { group.addTask { .naaim(await Network.naaim()) } }
            // Publish each section as soon as it arrives; AAII cannot hold up prices.
            for await result in group {
                var section = "", errorText = ""
                switch result {
                case .prices(let result):
                    section = "prices"
                    if requested.priceKey == settings.priceKey {
                        switch result {
                        case .success(let value): snapshot.prices = value; stockError = ""; stockFailures = 0
                        case .failure(let error): stockError = "行情：\(error.localizedDescription)；保留缓存"; stockFailures += 1; errorText = stockError
                        }
                    }
                case .cnn(let result):
                    section = "cnn"
                    switch result {
                    case .success(let value):
                        if let old = snapshot.fearGreed, value.precedes(old) { cnnError = nyDay(old.sourceTime) == nyDay(value.sourceTime) ? "" : "CNN 返回更旧数据，保留缓存" }
                        else { snapshot.fearGreed = value; cnnError = "" }
                    case .failure(let error): cnnError = "CNN：\(error.localizedDescription)；保留缓存"
                    }
                    errorText = cnnError
                case .naaim(let result):
                    section = "naaim"
                    switch result {
                    case .success(let value):
                        if let old = snapshot.naaim, value.publicationDate < old.publicationDate { naaimError = "NAAIM 备用源日期更早，保留已有较新数据" }
                        else { snapshot.naaim = value; naaimError = "" }
                    case .failure(let error): naaimError = "NAAIM：\(error.localizedDescription)；保留缓存"
                    }
                    errorText = naaimError
                case .survey(let result):
                    section = "aaii"
                    switch result {
                    case .success(let value):
                        if let old = snapshot.survey, nyDay(value.observationDate) < nyDay(old.observationDate) {
                            surveyError = RefreshPolicy.surveyStale(old, now: Date()) ? "AAII 返回更早调查，保留缓存" : ""
                        } else if let old = snapshot.survey, nyDay(value.observationDate) == nyDay(old.observationDate), SurveySelection.rank(old) > SurveySelection.rank(value) {
                            surveyError = ""
                        }
                        else { snapshot.survey = value; surveyError = "" }
                    case .failure(let error): surveyError = "AAII：\(error.localizedDescription)；保留缓存"
                    }
                    errorText = surveyError
                }
                now = Date()
                if snapshot.checks == nil { snapshot.checks = [:] }
                snapshot.checks?[section] = FeedCheck(completedAt: now, error: errorText)
                recompute(); save()
                diagnostics[section] = ["attempt": start.timeIntervalSince1970, "completed": now.timeIntervalSince1970,
                    "seconds": now.timeIntervalSince(start), "error": errorText, "manual": manual]
                saveDiagnostics()
            }
        }
        now = Date(); refreshing = false
    }
    func saveDiagnostics() {
        var status: [String: Any] = ["sections": diagnostics, "updated": Date().timeIntervalSince1970,
            "autoSeconds": settings.refreshSeconds, "effectiveSeconds": autoInterval,
            "stockWarning": stockOld, "surveyWarning": surveyWarning, "cnnWarning": cnnWarning, "naaimWarning": naaimWarning]
        if let prices = snapshot.prices {
            status["quotes"] = prices.series.mapValues { ["time": $0.quoteTime.timeIntervalSince1970,
                "ageSeconds": Date().timeIntervalSince($0.quoteTime), "endpoint": $0.endpoint ?? "legacy",
                "bars": $0.bars.count] as [String: Any] }
        }
        do { try JSONSerialization.data(withJSONObject: status, options: [.prettyPrinted,.sortedKeys]).write(to: pairSupport.appendingPathComponent("status.json"), options: .atomic) }
        catch { diskError = "诊断状态保存失败：\(error.localizedDescription)" }
    }
    func save() {
        do { let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys]; try encoder.encode(snapshot).write(to: cacheFile, options: .atomic); diskError = "" }
        catch { diskError = "缓存保存失败：\(error.localizedDescription)" }
    }
    func exportCSV() {
        let panel = NSSavePanel(); panel.nameFieldStringValue = "PairScope-ROC\(settings.period).csv"; panel.allowedContentTypes = [.commaSeparatedText]
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            var rows = ["日期,配对,ROC周期,ROC百分比,口径"]
            for pair in self.pairs { for point in pair.points { rows.append("\(point.day),\(pair.id),\(pair.period),\(String(format: "%.8f", point.value)),\(point.complete ? "收盘确认" : "盘中未确认")") } }
            do { try rows.joined(separator: "\n").write(to: url, atomically: true, encoding: .utf8) } catch { self.diskError = "导出失败：\(error.localizedDescription)" }
        }
    }
}
