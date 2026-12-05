import Foundation

// Visual preference only: +1 is a technology-long interpretation (red),
// -1 the opposite (green). These are not forecasts or new trading signals.
enum BiasTone {
    static func scaled(_ value: Double, neutral: Double, full: Double) -> Double {
        guard value.isFinite, abs(value) > neutral else { return 0 }
        return (value < 0 ? -1 : 1) * min(1, (abs(value)-neutral)/(full-neutral))
    }
    static func roc(_ value: Double) -> Double { scaled(-value, neutral: 0.1, full: 3) }
    static func aaii(_ spread: Double) -> Double { scaled(-spread, neutral: 0, full: 15) }
    static func rsi(_ value: Double) -> Double {
        guard value.isFinite else { return 0 }
        if value < 45 { return min(1, (45-value)/(45-22)) }
        if value > 55 { return -min(1, (value-55)/(75-55)) }
        return 0
    }
    static func fearGreed(_ value: Double) -> Double { scaled(50-value, neutral: 0, full: 50) }
    static func emphasis(_ score: Double) -> Double { pow(min(1,max(0,abs(score))), 0.45) }
    static func weight(_ score: Double) -> Double {
        let x = min(1,max(0,abs(score)))
        return x*x*(3-2*x)
    }
}
