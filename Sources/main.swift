import ServiceManagement
import AppKit
import SwiftUI
import Charts

func adaptive(_ light: NSColor, _ dark: NSColor) -> Color {
    Color(NSColor(name: nil) { $0.bestMatch(from: [.darkAqua,.aqua]) == .darkAqua ? dark : light })
}
// Adaptive canvas and chart palettes.
let dashboardBackground = adaptive(NSColor(red:0.97,green:0.96,blue:0.92,alpha:1),NSColor(red:0.105,green:0.125,blue:0.13,alpha:1))
let panelFill = adaptive(.white,NSColor(red:0.13,green:0.15,blue:0.155,alpha:1))
let mainInk = adaptive(NSColor(red:0.16,green:0.22,blue:0.25,alpha:1),NSColor(red:0.89,green:0.91,blue:0.90,alpha:1))
let caution = Color(red:0.87,green:0.51,blue:0.34)
func signalColor(_ score: Double, weight t: Double) -> Color {
    func mix(_ base: (Double,Double,Double), _ end: (Double,Double,Double)) -> NSColor {
        NSColor(srgbRed: base.0 + (end.0-base.0)*t, green: base.1 + (end.1-base.1)*t, blue: base.2 + (end.2-base.2)*t, alpha: 1)
    }
    return adaptive(mix((0.16,0.22,0.25), score >= 0 ? (0.72,0.10,0.18) : (0.02,0.42,0.25)),
                    mix((0.94,0.95,0.95), score >= 0 ? (1,0.27,0.31) : (0.19,0.86,0.49)))
}
func biasColor(_ score: Double) -> Color { signalColor(score, weight: BiasTone.weight(score)) }
func emphasisColor(_ score: Double) -> Color { signalColor(score, weight: BiasTone.emphasis(score)) }
func confirmationColor(up: Bool) -> Color { biasColor(up ? -0.8 : 0.8) }
let rsiPaint = LinearGradient(stops: (0...100).map { i in Gradient.Stop(color: biasColor(BiasTone.rsi(Double(100-i))), location: Double(i)/100) }, startPoint: .top, endPoint: .bottom)

struct PlotRow: Identifiable {
    let point: ROCPoint; let series: String; let index: Int; let live: Bool
    var id: String { series + point.day }
}
struct PairSwitchView: View {
    let pairs: [PairResult]; let plotDays: Int; let stale: Bool
    @AppStorage("selectedPair") private var activeSymbol = "VTV"
    @State private var hoverDate: Date?
    var active: PairResult { pairs.first { $0.numerator == activeSymbol } ?? pairs[0] }
    var points: [ROCPoint] { Array(active.points.suffix(plotDays)) }
    var rows: [PlotRow] {
        var result: [PlotRow] = [], segment = 0
        var previous: ROCPoint?
        for p in points.filter(\.complete) {
            if let previous, p.calendarIndex != previous.calendarIndex+1 { segment += 1 }
            result.append(PlotRow(point: p, series: "closed-\(segment)", index: 0, live: false)); previous = p
        }
        if let p = points.last, !p.complete {
            if let prior = points.last(where: \.complete), p.calendarIndex == prior.calendarIndex+1 {
                result.append(PlotRow(point: prior, series: "live", index: 0, live: true))
            }
            result.append(PlotRow(point: p, series: "live", index: 0, live: true))
        }
        return result
    }
    var yRange: ClosedRange<Double> {
        let lo = min(0,points.map(\.value).min() ?? -1), hi = max(0,points.map(\.value).max() ?? 1)
        let pad = max(0.4,(hi-lo)*0.15)
        return (lo-pad)...(hi+pad)
    }
    var paint: LinearGradient {
        let start = points.first?.date ?? Date(), end = points.last?.date ?? Date()
        let span = max(1,end.timeIntervalSince(start))
        let stops = points.map { p in Gradient.Stop(color: emphasisColor(BiasTone.roc(p.value)), location: min(1,max(0,p.date.timeIntervalSince(start)/span))) }
        return LinearGradient(stops: stops.isEmpty ? [.init(color: mainInk, location: 0),.init(color: mainInk, location: 1)] : stops, startPoint: .leading, endPoint: .trailing)
    }
    var hoverPoint: ROCPoint? {
        guard let hoverDate else { return nil }
        return points.min { abs($0.date.timeIntervalSince(hoverDate)) < abs($1.date.timeIntervalSince(hoverDate)) }
    }
    var hoverText: String {
        guard let p = hoverPoint else { return "" }
        let event = active.crosses.first { $0.day == p.day }?.label
        return p.day + (p.complete ? " · 收盘" : " · 盘中未确认") + "\n" + active.id + " " + signed(p.value) + "%" + (event.map { " · " + $0 } ?? "")
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(active.id + " · ROC\(active.period) (%)").font(.system(size: 11, weight: .semibold))
                Spacer()
                Text(stale ? "缓存" : active.latest?.complete == true ? "收盘确认" : "盘中未确认").font(.system(size: 8)).foregroundStyle(.secondary)
            }
            LazyVGrid(columns: [GridItem(.flexible()),GridItem(.flexible())], spacing: 6) {
                ForEach(Array(pairs.enumerated()), id: \.offset) { _, pair in pairButton(pair) }
            }
            graph.id(active.id).overlay(alignment: .topLeading) {
                if hoverPoint != nil {
                    Text(hoverText).font(.system(size: 8, design: .monospaced)).padding(5).background(panelFill.opacity(0.96), in: RoundedRectangle(cornerRadius: 5)).allowsHitTesting(false)
                }
            }
            HStack {
                Text(points.first.map { shortDate($0.date) } ?? "")
                Spacer(); Text("↑ 向上确认   ↓ 向下确认"); Spacer()
                Text(points.last.map { shortDate($0.date) } ?? "")
            }.font(.system(size: 8, design: .monospaced)).foregroundStyle(.secondary)
            Divider().opacity(0.4)
            confirmation
        }.padding(12).background(panelFill, in: RoundedRectangle(cornerRadius: 14))
    }
    func pairButton(_ pair: PairResult) -> some View {
        let chosen = active.numerator == pair.numerator
        return Button {
            activeSymbol = pair.numerator; hoverDate = nil
        } label: {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 3) {
                    Text(pair.numerator).font(.system(size: 11, weight: .semibold, design: .monospaced))
                    Text("/" + pair.benchmark).font(.system(size: 8, design: .monospaced)).foregroundStyle(.secondary)
                    Spacer()
                    if chosen { Image(systemName: "checkmark").font(.system(size: 8, weight: .semibold)) }
                }
                Text(pair.latest.map { signed($0.value) + "%" } ?? "—").font(.system(size: 20, weight: .medium, design: .monospaced)).tracking(-0.5)
                    .foregroundStyle(emphasisColor(pair.latest.map { BiasTone.roc($0.value) } ?? 0))
                    .animation(.easeInOut(duration: 0.4), value: pair.latest?.value)
            }.padding(.horizontal,8).padding(.vertical,4).frame(maxWidth: .infinity, alignment: .leading)
                .background(mainInk.opacity(chosen ? 0.075 : 0.015), in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(mainInk.opacity(chosen ? 0.5 : 0.08), lineWidth: chosen ? 1 : 0.5))
                .contentShape(RoundedRectangle(cornerRadius: 8))
        }.buttonStyle(.plain).accessibilityLabel("切换到 " + pair.numerator + "，最新 ROC " + (pair.latest.map { signed($0.value) + "%" } ?? "暂无数据"))
            .help("点击只显示 " + pair.id + " 曲线；最新数值始终同时展示")
    }
    var confirmation: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(active.id).font(.system(size: 10, weight: .semibold, design: .monospaced))
                Spacer()
                Text(active.lastCross.map { $0.label + " · " + $0.day } ?? "暂无确认").font(.system(size: 10, weight: .medium)).foregroundStyle(active.lastCross.map { confirmationColor(up: $0.up) } ?? mainInk)
            }
            HStack {
                Text("向上确认 " + (active.lastCross(up: true)?.day ?? "暂无"))
                Spacer(); Text("向下确认 " + (active.lastCross(up: false)?.day ?? "暂无"))
            }.font(.system(size: 8, design: .monospaced)).foregroundStyle(.secondary)
            if active.latest?.complete == false { Text("最近收盘 " + (active.confirmed.map { $0.day + " " + signed($0.value) + "%" } ?? "—")).font(.system(size: 8)).foregroundStyle(.secondary) }
            if active.quoteSkew > 120 { Text("两腿报价不同步").font(.system(size: 8)).foregroundStyle(caution) }
        }
    }
    var graph: some View {
        Chart {
            RuleMark(y: .value("零轴",0)).foregroundStyle(mainInk.opacity(0.5)).lineStyle(StrokeStyle(lineWidth: 0.7,dash: [3,3]))
            ForEach(rows) { row in
                LineMark(x: .value("日期",row.point.date),y: .value("ROC %",row.point.value),series: .value("口径",row.series))
                    .foregroundStyle(paint).alignsMarkStylesWithPlotArea().interpolationMethod(.linear).lineStyle(StrokeStyle(lineWidth: 1.8,dash: row.live ? [2,3] : []))
            }
            ForEach(active.crosses.filter { $0.point.calendarIndex >= (points.first?.calendarIndex ?? 0) }) { event in
                PointMark(x: .value("日期",event.point.date),y: .value("ROC %",event.point.value)).foregroundStyle(confirmationColor(up: event.up)).symbolSize(20)
                    .annotation(position: event.up ? .top : .bottom,spacing: 1) {
                        Text(event.up ? "↑" : "↓").font(.system(size: 10,weight: .bold)).foregroundStyle(confirmationColor(up: event.up)).help(event.day + " " + event.label)
                    }
            }
            if let p = hoverPoint {
                RuleMark(x: .value("日期",p.date)).foregroundStyle(mainInk.opacity(0.5)).lineStyle(StrokeStyle(lineWidth: 0.6))
            }
        }.chartYScale(domain: yRange).chartLegend(.hidden).chartXAxis(.hidden)
        .chartYAxis { AxisMarks(position: .trailing, values: .automatic(desiredCount: 4)) { value in
            AxisGridLine().foregroundStyle(mainInk.opacity(0.1))
            AxisValueLabel { if let n = value.as(Double.self) { Text(String(format: "%.0f%%",n)).font(.system(size: 8)).foregroundStyle(.secondary) } }
        } }
        .chartOverlay { proxy in
            GeometryReader { geo in
                Rectangle().fill(.clear).contentShape(Rectangle()).onContinuousHover { phase in
                    switch phase {
                    case .active(let location):
                        guard let frame = proxy.plotFrame else { return }
                        let rect = geo[frame]
                        if rect.contains(location),let date: Date = proxy.value(atX: location.x-rect.minX) { hoverDate = date }
                        else { hoverDate = nil }
                    case .ended: hoverDate = nil
                    }
                }
            }
        }.frame(height: 70).accessibilityLabel("当前显示 " + active.id + " ROC 曲线，实线收盘、虚线盘中")
    }
}
struct MetricHeading: View {
    let title: String; let warning: String
    var body: some View {
        HStack(spacing: 2) {
            Text(title).font(.system(size: 10, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.8)
            Spacer(minLength: 0)
            if !warning.isEmpty { Image(systemName: "exclamationmark.circle").font(.system(size: 9)).foregroundStyle(caution).help(warning) }
        }
    }
}
struct AAIIView: View {
    let survey: Survey?; let error: String; let update: WeeklyUpdateInfo
    var helpText: String {
        (["AAII 多空差，单位为百分点（pp）。", error, update.detail]).filter { !$0.isEmpty }.joined(separator: "\n")
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            MetricHeading(title: "AAII 散户", warning: error)
            if let s = survey {
                Text(signed(s.spread, decimals: 1)).font(.system(size: 26, weight: .medium, design: .monospaced)).foregroundStyle(emphasisColor(BiasTone.aaii(s.spread))).lineLimit(1).minimumScaleFactor(0.7).frame(height: 34).animation(.easeInOut(duration: 0.5), value: s.spread).help("看多比例减看空比例，单位为百分点（pp）")
                GeometryReader { geo in
                    HStack(spacing: 1) {
                        Rectangle().fill(biasColor(1)).frame(width: max(0, (geo.size.width - 2) * s.bullish / (s.bullish+s.neutral+s.bearish)))
                        Rectangle().fill(mainInk.opacity(0.35)).frame(width: max(0, (geo.size.width - 2) * s.neutral / (s.bullish+s.neutral+s.bearish)))
                        Rectangle().fill(biasColor(-1))
                    }.clipShape(Capsule())
                }.frame(height: 5)
                Text(String(format: "多 %.1f%% / 空 %.1f%%", s.bullish, s.bearish)).font(.system(size: 8, design: .monospaced)).lineLimit(1).minimumScaleFactor(0.8).help(String(format: "看多 %.1f%% · 看空 %.1f%% · 中立 %.1f%%", s.bullish, s.bearish, s.neutral))
            } else { Text("—").font(.title); Text("等待周度数据").font(.system(size: 9)).foregroundStyle(.secondary) }
            WeeklyUpdateNotes(info: update, sourceURL: survey?.sourceURL)
            Spacer(minLength: 0)
        }.padding(10).frame(minWidth: 0, maxWidth: .infinity, minHeight: 149, alignment: .topLeading).background(panelFill, in: RoundedRectangle(cornerRadius: 14)).help(helpText)
    }
}
struct CNNView: View {
    let value: FearGreed?; let error: String
    var mood: String {
        guard let score = value?.score else { return "" }
        return score < 25 ? "极度恐惧" : score < 45 ? "恐惧" : score <= 55 ? "中性" : score <= 75 ? "贪婪" : "极度贪婪"
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            MetricHeading(title: "恐贪指数", warning: error)
            if let v = value {
                Text(String(format: "%.0f", v.score)).font(.system(size: 26, weight: .medium, design: .monospaced)).foregroundStyle(emphasisColor(BiasTone.fearGreed(v.score))).frame(height: 34).animation(.easeInOut(duration: 0.5), value: v.score).help(String(format: "原始值 %.4f", v.score))
                Text(mood).font(.system(size: 9)).foregroundStyle(emphasisColor(BiasTone.fearGreed(v.score)))
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(emphasisColor(BiasTone.fearGreed(v.score)))
                        Capsule().fill(mainInk).frame(width: 3, height: 9).offset(x: max(0, (geo.size.width - 3) * v.score / 100))
                    }
                }.frame(height: 5).help("恐贪量程 0–100")
                Text(v.previousClose.map { "较昨收 " + signed(v.score - $0, decimals: 1) } ?? "昨收暂缺").font(.system(size: 9, design: .monospaced)).lineLimit(1).minimumScaleFactor(0.7)
                Text(v.sourceLabel).font(.system(size: 9)).foregroundStyle(.secondary)
                Text(v.dateLabel).font(.system(size: 8)).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.7)
            } else { Text("—").font(.title); Text("等待 CNN 数据").font(.system(size: 9)).foregroundStyle(.secondary) }
            Spacer(minLength: 0)
        }.padding(10).frame(minWidth: 0, maxWidth: .infinity, minHeight: 149, alignment: .topLeading).background(panelFill, in: RoundedRectangle(cornerRadius: 14)).help(error)
    }
}
struct NAAIMView: View {
    let value: ManagerExposure?; let error: String; let update: WeeklyUpdateInfo
    var helpText: String {
        (["NAAIM 主动投资经理股票仓位百分比；加仓红、减仓绿。Source: NAAIM Exposure Index® (National Association of Active Investment Managers)。", error, update.detail]).filter { !$0.isEmpty }.joined(separator: "\n")
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            MetricHeading(title: "NAAIM 仓位%", warning: error)
            if let v = value {
                Text(String(format: "%.1f", v.value)).font(.system(size: 26, weight: .medium, design: .monospaced)).foregroundStyle(emphasisColor(v.tone)).lineLimit(1).minimumScaleFactor(0.7).frame(height: 34).animation(.easeInOut(duration: 0.5), value: v.value)
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(mainInk.opacity(0.18))
                        Rectangle().fill(mainInk.opacity(0.45)).frame(width: 1).offset(x: geo.size.width/2)
                        Capsule().fill(emphasisColor(v.tone)).frame(width: 3, height: 9).offset(x: max(0,(geo.size.width-3)*v.position))
                    }
                }.frame(height: 5).help("仓位量程 −200% 至 +200%；中线为 0%，100% 为满仓，多于 100% 为杠杆多头")
                Text(v.changeCaption).font(.system(size: 9, design: .monospaced)).foregroundStyle(emphasisColor(v.tone)).lineLimit(1).minimumScaleFactor(0.7)
            } else { Text("—").font(.title); Text("等待周度数据").font(.system(size: 9)).foregroundStyle(.secondary) }
            WeeklyUpdateNotes(info: update, sourceURL: value?.sourceURL)
            Spacer(minLength: 0)
        }.padding(10).frame(minWidth: 0, maxWidth: .infinity, minHeight: 149, alignment: .topLeading).background(panelFill, in: RoundedRectangle(cornerRadius: 14)).help(helpText)
    }
}
struct WeeklyUpdateNotes: View {
    let info: WeeklyUpdateInfo
    let sourceURL: String?
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(info.status).foregroundStyle(info.attention ? caution : mainInk)
            if let sourceURL, let url = URL(string: sourceURL) {
                Link(info.dataCaption, destination: url).foregroundStyle(.secondary)
            } else { Text(info.dataCaption).foregroundStyle(.secondary) }
            Text(info.nextCaption).foregroundStyle(.secondary)
            Text(info.checkCaption + " 本地").foregroundStyle(.secondary)
        }.font(.system(size: 7.5)).lineLimit(1).minimumScaleFactor(0.75).padding(.top, 3)
            .help(info.detail).accessibilityElement(children: .combine)
    }
}
struct RSIChartView: View {
    let result: RSIResult?; let plotDays: Int; let stale: Bool
    @State private var selected: RSIPoint?
    var points: [RSIPoint] { Array((result?.points ?? []).suffix(plotDays)) }
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text("QQQ · 日线 RSI(6)").font(.system(size: 10, weight: .semibold))
                Spacer()
                if let p = result?.latest {
                    Text(String(format: "%.1f", p.value)).font(.system(size: 17, weight: .medium, design: .monospaced)).foregroundStyle(biasColor(BiasTone.rsi(p.value)))
                    Text(stale ? "缓存" : p.complete ? p.state : "盘中未确认").font(.system(size: 8)).foregroundStyle(.secondary)
                }
            }
            graph.overlay(alignment: .topLeading) {
                if let p = selected {
                    Text(hoverText(p)).font(.system(size: 8, design: .monospaced)).padding(5).background(panelFill.opacity(0.95), in: RoundedRectangle(cornerRadius: 5)).allowsHitTesting(false)
                }
            }
            HStack {
                Text("超买确认 " + (result?.lastEntry(overbought: true)?.day ?? "暂无"))
                Spacer()
                Text("超卖确认 " + (result?.lastEntry(overbought: false)?.day ?? "暂无"))
            }.font(.system(size: 7, design: .monospaced)).foregroundStyle(mainInk)
        }.padding(10).background(panelFill, in: RoundedRectangle(cornerRadius: 14))
    }
    func hoverText(_ p: RSIPoint) -> String {
        var text = p.day + (p.complete ? " · 收盘" : " · 盘中未确认")
        text += "\nQQQ RSI(6) " + String(format: "%.2f", p.value)
        if p.complete {
            if result?.entries.contains(where: { $0.day == p.day }) == true { text += " · " + p.state }
            else if p.value >= 75 { text += " · 超买区间" }
            else if p.value <= 22 { text += " · 超卖区间" }
        }
        return text
    }
    var graph: some View {
        Chart {
            RuleMark(y: .value("超买",75)).foregroundStyle(mainInk.opacity(0.65)).lineStyle(StrokeStyle(lineWidth: 0.7, dash: [3,3]))
            RuleMark(y: .value("超卖",22)).foregroundStyle(mainInk.opacity(0.65)).lineStyle(StrokeStyle(lineWidth: 0.7, dash: [3,3]))
            ForEach(points) { p in
                LineMark(x: .value("日期",p.date), y: .value("RSI",p.value), series: .value("线段", "closed-\(p.calendarIndex)"))
                    .foregroundStyle(rsiPaint).alignsMarkStylesWithPlotArea()
            }
            ForEach(Array(points.enumerated()), id: \.offset) { i,p in
                if i > 0, p.calendarIndex == points[i-1].calendarIndex+1 {
                    ForEach([points[i-1],p]) { v in
                        LineMark(x: .value("日期",v.date),y: .value("RSI",v.value),series: .value("线段","segment-\(i)"))
                            .foregroundStyle(rsiPaint).alignsMarkStylesWithPlotArea().lineStyle(StrokeStyle(lineWidth: 1.5, dash: p.complete ? [] : [3,3]))
                    }
                }
            }
            ForEach((result?.entries ?? []).filter { $0.calendarIndex >= (points.first?.calendarIndex ?? 0) }) { p in
                PointMark(x: .value("日期",p.date), y: .value("RSI",p.value)).foregroundStyle(biasColor(BiasTone.rsi(p.value))).symbolSize(19)
                    .annotation(position: p.value >= 75 ? .top : .bottom, spacing: 1) {
                        Text(p.value >= 75 ? "▼" : "▲").font(.system(size: 7)).foregroundStyle(biasColor(BiasTone.rsi(p.value))).help(p.day + " " + p.state)
                    }
            }
            if let p = selected {
                RuleMark(x: .value("选中日期", p.date)).foregroundStyle(mainInk.opacity(0.5)).lineStyle(StrokeStyle(lineWidth: 0.6))
                PointMark(x: .value("日期", p.date), y: .value("RSI", p.value)).foregroundStyle(biasColor(BiasTone.rsi(p.value))).symbolSize(24)
            }
        }.chartYScale(domain: 0...100).chartLegend(.hidden)
        .chartYAxis { AxisMarks(position: .trailing, values: [22,75]) { value in AxisValueLabel { if let n = value.as(Int.self) { Text("\(n)").font(.system(size: 7)).foregroundStyle(.secondary) } } } }
        .chartXAxis { AxisMarks(values: points.isEmpty ? [] : [points.first!.date,points.last!.date]) { tick in AxisValueLabel { if let date = tick.as(Date.self) { Text(shortDate(date)).font(.system(size: 7)).foregroundStyle(.secondary) } } } }
        .chartOverlay { proxy in
            GeometryReader { geo in
                Rectangle().fill(.clear).contentShape(Rectangle()).onContinuousHover { phase in
                    switch phase {
                    case .active(let location):
                        guard let frame = proxy.plotFrame else { return }
                        let rect = geo[frame]
                        if rect.contains(location), let date: Date = proxy.value(atX: location.x-rect.minX) {
                            selected = points.min { abs($0.date.timeIntervalSince(date)) < abs($1.date.timeIntervalSince(date)) }
                        } else { selected = nil }
                    case .ended: selected = nil
                    }
                }
            }
        }
        .frame(height: 63).accessibilityLabel("QQQ 日线 RSI6 图，超买阈值75，超卖阈值22；标记只代表收盘确认")
    }
}
@MainActor struct DashboardView: View {
    @ObservedObject var m: DashboardModel
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header
            content
            if !m.stockError.isEmpty || !m.diskError.isEmpty { Text(m.stockError.isEmpty ? m.diskError : m.stockError).font(.system(size: 9)).foregroundStyle(caution).lineLimit(1) }
            footer
        }.padding(16).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).foregroundStyle(mainInk).background(dashboardBackground).clipShape(RoundedRectangle(cornerRadius: 23)).overlay(RoundedRectangle(cornerRadius: 23).stroke(mainInk.opacity(0.08), lineWidth: 1)).preferredColorScheme(m.scheme)
    }
    var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("PairScope").font(.system(size: 22, weight: .semibold, design: .rounded))
                Spacer()
                Button { (NSApp.delegate as? PairAppDelegate)?.showSettings() } label: { Text("ROC \(m.settings.period)").font(.system(size: 11, weight: .semibold, design: .monospaced)).padding(.horizontal,10).padding(.vertical,6).background(mainInk.opacity(0.08), in: Capsule()) }.buttonStyle(.plain)
            }
            HStack(spacing: 4) {
                Circle().fill(mainInk).frame(width: 4,height: 4)
                Text(m.refreshing ? "正在更新…" : m.marketCaption).font(.system(size: 8))
                Spacer()
                Text(m.autoCaption).font(.system(size: 7, design: .monospaced)).foregroundStyle(mainInk)
            }
            Text(m.refreshCaption).font(.system(size: 7, design: .monospaced)).foregroundStyle(mainInk)
        }
    }
    var content: some View {
            ScrollView {
                VStack(spacing: 10) {
                    if !m.pairs.isEmpty {
                        PairSwitchView(pairs: m.pairs, plotDays: m.settings.plotDays, stale: m.stockOld)
                    } else {
                        VStack(spacing: 10) { Image(systemName: "chart.xyaxis.line").font(.largeTitle); Text(m.stockError.isEmpty ? "正在读取四组日线…" : m.stockError).font(.caption).multilineTextAlignment(.center) }.frame(maxWidth: .infinity, minHeight: 285).foregroundStyle(mainInk)
                    }
                    RSIChartView(result: m.rsi, plotDays: m.settings.plotDays, stale: m.stockOld)
                    HStack(alignment: .top, spacing: 8) {
                        AAIIView(survey: m.snapshot.survey, error: m.surveyWarning,
                                 update: WeeklyUpdateInfo.survey(m.snapshot.survey, check: m.snapshot.checks?["aaii"], now: m.now))
                        CNNView(value: m.snapshot.fearGreed, error: m.cnnWarning)
                        NAAIMView(value: m.snapshot.naaim, error: m.naaimWarning,
                                  update: WeeklyUpdateInfo.exposure(m.snapshot.naaim, check: m.snapshot.checks?["naaim"], now: m.now))
                    }
                }
            }.scrollIndicators(.hidden)
    }
    var footer: some View {
            HStack(spacing: 15) {
                Button { Task { await m.refresh(manual: true) } } label: { Image(systemName: "arrow.clockwise") }.disabled(m.refreshing).help("立即刷新全部来源")
                Button(action: m.togglePinned) { Image(systemName: m.settings.pinned ? "pin.fill" : "pin") }.help("置顶 / 放回桌面")
                Button { (NSApp.delegate as? PairAppDelegate)?.showSettings() } label: { Image(systemName: "gearshape") }.help("指标、外观和数据来源")
                Spacer()
                Text("红偏多 · 绿偏弱").help("看板配色：NAAIM 加仓红、减仓绿；其余指标沿用原规则。公开数据可能延迟。").font(.system(size: 8)).foregroundStyle(.secondary)
                Menu { Button("导出 ROC 历史 CSV", action: m.exportCSV); Button("打开本地缓存") { NSWorkspace.shared.open(pairSupport) }; Button("隐藏看板") { (NSApp.delegate as? PairAppDelegate)?.panel.orderOut(nil) }; Divider(); Button("退出") { NSApp.terminate(nil) } } label: { Image(systemName: "ellipsis") }.menuStyle(.borderlessButton).frame(width: 16)
            }.font(.system(size: 12)).buttonStyle(.plain).foregroundStyle(.secondary)
    }

}
@MainActor struct SettingsView: View {
    @ObservedObject var m: DashboardModel
    @State var draft: Settings
    @State var message = ""
    @State private var loginStatus = SMAppService.mainApp.status
    @State private var loginError = ""
    var body: some View {
        TabView {
            VStack(alignment: .leading, spacing: 15) {
                Text("配对指标").font(.title2.bold())
                HStack { Text("ROC 周期（交易日）"); Spacer(); TextField("周期", value: $draft.period, format: .number).frame(width: 60); Stepper("", value: $draft.period, in: 1...252).labelsHidden() }
                HStack { Text("第一组分子").frame(width: 95, alignment: .leading); TextField("VTV", text: $draft.first) }
                HStack { Text("第二组分子").frame(width: 95, alignment: .leading); TextField("CGDV", text: $draft.second) }
                HStack { Text("第三组分子").frame(width: 95, alignment: .leading); TextField("SCHD", text: Binding(get: { draft.third ?? "SCHD" }, set: { draft.third = $0 })) }
                HStack { Text("第四组分子").frame(width: 95, alignment: .leading); TextField("XLP", text: Binding(get: { draft.fourth ?? "XLP" }, set: { draft.fourth = $0 })) }
                HStack { Text("共同基准").frame(width: 95, alignment: .leading); TextField("QQQ", text: $draft.benchmark) }
                Picker("行情自动刷新", selection: $draft.refreshSeconds) { Text("仅手动刷新行情").tag(0); Text("30 秒").tag(30); Text("60 秒").tag(60); Text("5 分钟").tag(300); Text("15 分钟").tag(900) }
                Picker("曲线范围", selection: $draft.plotDays) { Text("20 个交易日").tag(20); Text("60 个交易日").tag(60); Text("120 个交易日").tag(120) }
                Text("行情按所选间隔刷新。情绪指标独立检查，关闭行情刷新后仍会更新。周报待发布时每 15 分钟检查，恐贪指数在盘中每分钟检查。").font(.caption).foregroundStyle(.secondary)
                HStack { Text(message).font(.caption).foregroundStyle(caution); Spacer(); Button("应用设置") { do { try m.apply(draft); message = "已应用" } catch { message = error.localizedDescription } }.buttonStyle(.borderedProminent) }
                Spacer()
            }.padding(22).textFieldStyle(.roundedBorder).tabItem { Text("指标") }
            VStack(alignment: .leading, spacing: 18) {
                Text("外观与桌面").font(.title2.bold())
                Picker("看板外观", selection: Binding(get: { m.settings.appearance }, set: { m.setAppearance($0); draft.appearance = $0 })) { Text("跟随系统").tag("system"); Text("日间").tag("light"); Text("夜间").tag("dark") }
                Toggle("始终置顶", isOn: Binding(get: { m.settings.pinned }, set: { value in var config = m.settings; config.pinned = value; try? m.apply(config); draft.pinned = value }))
                Text("看板、曲线和文字会一起切换外观。红色偏多、绿色偏弱。可直接拖动看板边缘调整大小；位置和大小会保留。隐藏后，再从应用程序打开 PairScope 即可找回。").font(.callout).foregroundStyle(.secondary)
                Toggle("登录 Mac 时打开", isOn: Binding(get: { loginStatus == .enabled || loginStatus == .requiresApproval }, set: { enabled in
                    do {
                        if enabled { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
                        loginError = ""
                    } catch { loginError = error.localizedDescription }
                    loginStatus = SMAppService.mainApp.status
                }))
                if loginStatus == .requiresApproval { Button("在系统设置中允许登录项") { SMAppService.openSystemSettingsLoginItems() } }
                if !loginError.isEmpty { Text(loginError).font(.caption).foregroundStyle(caution) }
                Text("PairScope · 制作者 louiestone").font(.caption).foregroundStyle(.secondary)
                Button("标准大小") { (NSApp.delegate as? PairAppDelegate)?.standardSize() }
                Spacer()
            }.padding(22).onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in loginStatus = SMAppService.mainApp.status }.tabItem { Text("外观") }
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text("口径与来源").font(.title2.bold())
                    Text("以科技股方向作为配色基准：ROC负值/向下确认偏红，正值/向上确认偏绿；AAII多空差越负越红；RSI越低越红、越高越绿；恐贪越低越红、越高越绿。中性使用正文颜色，颜色平滑增强；颜色不是价格预测，也不改变确认规则。").font(.caption)
                    Text("ROC_N = [(A/B)今天 ÷ (A/B)N个交易日前 − 1] × 100%\n原始日线 close，不平滑。零轴穿越仅使用已确认收盘；盘中段以虚线显示。\n公开接口可能延迟或暂时不可用。缓存不会伪装成新数据；两腿报价不同步时会标注。").font(.callout).textSelection(.enabled)
                    Text("Yahoo 主节点 query1，故障切换 query2；首次与每日重载两年日线，盘中合并最近五天。检测到历史修订时完整重载。盘中报价超过 3 分钟会提示偏旧，两腿时间差超过 90 秒会提示不同步。").font(.caption).foregroundStyle(.secondary)
                    Link("Yahoo Finance · 日线行情", destination: URL(string: "https://finance.yahoo.com/quote/QQQ/history/")!)
                    Link("AAII · 官方每周调查", destination: URL(string: "https://www.aaii.com/sentimentsurvey")!)
                    Text("AAII 优先读取官方当周调查；并行检查官方主站、官方文章及公开市场报道，按调查期取最新；同一期优先官方。官网受限时显示备用来源。周度数据不会随行情逐秒变化；日期会注明周截止或文章发布。多空差单位为百分点。").font(.caption).foregroundStyle(.secondary)
                    Link("NAAIM · 主动投资经理仓位指数", destination: URL(string: "https://naaim.org/programs/naaim-exposure-index/")!)
                    Text("NAAIM 顺向仓位配色：较前期加仓红、减仓绿，持平或前值缺失中性；20 个百分点变动达到最大色彩强度。仓位量程 −200% 至 +200%，100% 为满仓。").font(.caption).foregroundStyle(.secondary)
                    Text("并行检查 ISABELNET / Daily Chartbook 公开图文和 eOption 报道，选最新结果。图文来源会核对图中调查日期、数值与变动，≈ 表示来源图上的四舍五入变化；报道来源仅标报道日期。官网免费版延迟约三个月，仅作明确标注的备用；过期、故障保留较新缓存并提示。检查频率同 AAII，亦可手动刷新。").font(.caption).foregroundStyle(.secondary)
                    if let exposure = m.snapshot.naaim { Link("NAAIM 当前来源：" + exposure.sourceName + " · " + exposure.dateCaption, destination: URL(string: exposure.sourceURL)!).font(.caption) }
                    Link("CNN · Fear & Greed", destination: URL(string: "https://www.cnn.com/markets/fear-and-greed")!)
                    Text("QQQ RSI(6) 使用日线 close 与 Wilder 平滑，收盘 ≥75 超买确认、≤22 超卖确认；盘中不确认。\nCNN 恐贪指数范围 0–100；大数字四舍五入，较昨收变化使用原始小数分数。官网接口未承诺持续可用。").font(.caption).foregroundStyle(.secondary)
                    if let date = m.snapshot.prices?.fetchedAt { Text("行情获取：" + shortDate(date, time: true, zone: .current)).font(.caption) }
                    if let survey = m.snapshot.survey { Link("AAII 当前来源：" + (survey.sourceName ?? "AAII 官方") + " · " + survey.dateCaption, destination: URL(string: survey.sourceURL)!).font(.caption) }
                    if let v = m.snapshot.fearGreed { Link(v.sourceLabel + " · " + v.dateLabel, destination: URL(string: v.sourceURL)!).font(.caption) }
                    ForEach([m.stockError,m.surveyWarning,m.cnnWarning,m.naaimWarning,m.diskError].filter { !$0.isEmpty }, id: \.self) { Text($0).font(.caption).foregroundStyle(caution) }
                    Button("导出 ROC 历史 CSV", action: m.exportCSV)
                }.padding(22).frame(maxWidth: .infinity, alignment: .leading)
            }.tabItem { Text("数据") }
        }.frame(width: 460, height: 560).preferredColorScheme(m.scheme)
    }
}
final class ScopePanel: NSPanel { override var canBecomeKey: Bool { true }; override var canBecomeMain: Bool { false } }
@MainActor final class PairAppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    var model: DashboardModel!; var panel: ScopePanel!; var preferences: NSWindow?
    var initializing = true
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        model = DashboardModel(); applyAppearance()
        let position = UserDefaults.standard.string(forKey: "position")
        panel = ScopePanel(contentRect: NSRect(x: 0, y: 0, width: model.width, height: model.height), styleMask: [.borderless,.nonactivatingPanel,.resizable], backing: .buffered, defer: false)
        panel.title = "PairScope"; panel.isOpaque = false; panel.backgroundColor = .clear; panel.hasShadow = true; panel.hidesOnDeactivate = false; panel.isMovableByWindowBackground = true; panel.isReleasedWhenClosed = false
        panel.contentMinSize = NSSize(width: 360, height: 620); panel.contentMaxSize = NSSize(width: 700, height: 1000)
        panel.collectionBehavior = [.canJoinAllSpaces,.stationary,.fullScreenAuxiliary]
        let hosting = NSHostingView(rootView: DashboardView(m: model)); hosting.sizingOptions = []; panel.contentView = hosting
        panel.delegate = self
        if let position, NSScreen.screens.contains(where: { $0.visibleFrame.intersects(NSRect(origin: NSPointFromString(position), size: panel.frame.size)) }) {
            panel.setFrameOrigin(NSPointFromString(position))
        } else { panel.center() }
        initializing = false; remember(); applyLevel(); panel.orderFrontRegardless()
        NotificationCenter.default.addObserver(forName: NSWindow.didMoveNotification, object: panel, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.remember() } }
    }
    func remember() {
        guard panel != nil, !initializing else { return }
        UserDefaults.standard.set(NSStringFromPoint(panel.frame.origin), forKey: "position")
        UserDefaults.standard.set(panel.frame.width, forKey: "width"); UserDefaults.standard.set(panel.frame.height, forKey: "height")
    }
    func windowDidResize(_ notification: Notification) { if let window = notification.object as? NSWindow, window === panel { remember() } }
    func applyAppearance() { guard model != nil else { return }; NSApp.appearance = model.settings.appearance == "dark" ? NSAppearance(named: .darkAqua) : model.settings.appearance == "light" ? NSAppearance(named: .aqua) : nil }
    func applyLevel() { guard panel != nil else { return }; panel.level = model.settings.pinned ? .floating : NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) + 1) }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool { panel.orderFrontRegardless(); return false }
    func standardSize() { let top = panel.frame.maxY; panel.setFrame(NSRect(x: panel.frame.minX, y: top - 730, width: 390, height: 730), display: true); remember() }
    func showSettings() {
        if preferences == nil {
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 460, height: 560), styleMask: [.titled,.closable], backing: .buffered, defer: false)
            window.title = "PairScope · 设置"; window.isReleasedWhenClosed = false; window.center(); preferences = window
        }
        preferences?.contentView = NSHostingView(rootView: SettingsView(m: model, draft: model.settings))
        NSApp.activate(ignoringOtherApps: true); preferences?.makeKeyAndOrderFront(nil)
    }
    func applicationWillTerminate(_ notification: Notification) { model?.save(); remember() }
}

if let index = CommandLine.arguments.firstIndex(of: "--aaii-self-test"), CommandLine.arguments.count > index + 1 {
    do { try runSurveyChecks(fixtures: CommandLine.arguments[index + 1]); exit(0) } catch { fputs("\(error.localizedDescription)\n", stderr); exit(1) }
}
if let index = CommandLine.arguments.firstIndex(of: "--naaim-publisher-test"), CommandLine.arguments.count > index + 1 {
    do { try runPublisherChecks(fixtures: CommandLine.arguments[index + 1]); exit(0) } catch { fputs("\(error.localizedDescription)\n", stderr); exit(1) }
}
if let index = CommandLine.arguments.firstIndex(of: "--naaim-chart-test"), CommandLine.arguments.count > index + 1 {
    do { try runExposureChartChecks(fixtures: CommandLine.arguments[index + 1]); exit(0) } catch { fputs("\(error.localizedDescription)\n", stderr); exit(1) }
}
if let index = CommandLine.arguments.firstIndex(of: "--naaim-self-test"), CommandLine.arguments.count > index + 1 {
    do { try runExposureChecks(fixtures: CommandLine.arguments[index + 1]); exit(0) } catch { fputs("\(error.localizedDescription)\n", stderr); exit(1) }
}
if let index = CommandLine.arguments.firstIndex(of: "--naaim-fetch"), CommandLine.arguments.count > index + 1 {
    let destination = CommandLine.arguments[index + 1]
    Task.detached {
        switch await Network.naaim() {
        case .success(let value):
            do { let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted,.sortedKeys]; try encoder.encode(value).write(to: URL(fileURLWithPath: destination), options: .atomic); print("NAAIM \(value.value) previous=\(value.previous.map(String.init(describing:)) ?? "nil") \(value.dateCaption) source=\(value.sourceName)"); exit(0) }
            catch { fputs("\(error.localizedDescription)\n", stderr); exit(1) }
        case .failure(let error): fputs("\(error.localizedDescription)\n", stderr); exit(1)
        }
    }
    dispatchMain()
}
if CommandLine.arguments.contains("--self-test") {
    do { try runChecks(fixtures: CommandLine.arguments.dropFirst(2).first); try runFreshnessChecks(); try checkPublicFeeds(); exit(0) } catch { fputs("\(error.localizedDescription)\n", stderr); exit(1) }
}
if let index = CommandLine.arguments.firstIndex(of: "--network-self-test"), CommandLine.arguments.count > index + 1 {
    let path = CommandLine.arguments[index + 1]
    Task.detached { do { try await runFeedChecks(path); exit(0) } catch { fputs("\(error.localizedDescription)\n", stderr); exit(1) } }
    dispatchMain()
}
if let index = CommandLine.arguments.firstIndex(of: "--fetch-check"), CommandLine.arguments.count > index + 1 {
    let destination = CommandLine.arguments[index + 1]
    Task.detached {
        let settings = Settings()
        async let p = Network.stocks(settings); async let a = Network.survey(); async let c = Network.fearGreed(); async let n = Network.naaim()
        let results = await (p,a,c,n)
        var snapshot = Snapshot(); var failures: [String] = []
        switch results.0 { case .success(let v): snapshot.prices = v; case .failure(let e): failures.append("Yahoo: " + e.localizedDescription) }
        switch results.1 { case .success(let v): snapshot.survey = v; case .failure(let e): failures.append("AAII: " + e.localizedDescription) }
        switch results.2 { case .success(let v): snapshot.fearGreed = v; case .failure(let e): failures.append("CNN: " + e.localizedDescription) }
        switch results.3 { case .success(let v): snapshot.naaim = v; case .failure(let e): failures.append("NAAIM: " + e.localizedDescription) }
        do { let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted,.sortedKeys]; try encoder.encode(snapshot).write(to: URL(fileURLWithPath: destination), options: .atomic) } catch { failures.append(error.localizedDescription) }
        print("Yahoo=\(snapshot.prices != nil) AAII=\(snapshot.survey != nil) CNN=\(snapshot.fearGreed != nil) NAAIM=\(snapshot.naaim != nil)")
        if let issue = snapshot.survey?.primaryIssue { print("AAII fallback warning: " + issue) }
        failures.forEach { print($0) }; exit(failures.isEmpty ? 0 : 1)
    }
    dispatchMain()
}
MainActor.assumeIsolated {
    let app = NSApplication.shared; let delegate = PairAppDelegate(); app.delegate = delegate; app.run()
}
