import Foundation

extension PKModel {
    /// All doses of one capacity-limited substance share one clearing enzyme.
    /// Between events the gut empties exponentially (with any active constant-rate
    /// drinking feeding it) and circulation loses at most one `Vmax`. Clearance
    /// stops at zero; idle time cannot pay for a later dose.
    /// Uses the same first-order absorption / zero-order approximation as
    /// `zeroOrderBodyContent` (Norberg 2000, doi:10.1046/j.1365-2125.2000.00194.x).
    nonisolated struct ZeroOrderCourse: Hashable, Sendable {
        nonisolated struct Dose: Hashable, Sendable {
            let timestamp: Date
            let amountMg: Double
            /// When consumption finished, for a drink consumed steadily across a
            /// span. `nil` for a bolus dose taken all at once.
            let endTime: Date?

            init(timestamp: Date, amountMg: Double, endTime: Date? = nil) {
                self.timestamp = timestamp
                self.amountMg = amountMg
                self.endTime = endTime.flatMap { $0 > timestamp ? $0 : nil }
            }

            var effectiveEnd: Date {
                endTime ?? timestamp
            }

            var durationMinutes: Double {
                guard let endTime else { return 0 }
                return max(0, endTime.timeIntervalSince(timestamp) / 60)
            }
        }

        nonisolated struct Content: Hashable, Sendable {
            let circulatingMg: Double
            let unabsorbedMg: Double
            /// Bioavailable mass from duration doses that have started but not
            /// yet finished being consumed. Zero for bolus doses and after `endTime`.
            let undeliveredMg: Double

            init(circulatingMg: Double, unabsorbedMg: Double, undeliveredMg: Double = 0) {
                self.circulatingMg = circulatingMg
                self.unabsorbedMg = unabsorbedMg
                self.undeliveredMg = undeliveredMg
            }

            /// Mass currently inside the body (gut + blood), excluding any share
            /// not yet consumed from an in-progress duration drink.
            var inBodyMg: Double {
                circulatingMg + unabsorbedMg
            }

            var remainingMg: Double {
                circulatingMg + unabsorbedMg + undeliveredMg
            }
        }

        private nonisolated struct Knot: Hashable, Sendable {
            let date: Date
            /// State immediately before bolus/duration arrivals at `date`.
            let before: Content
            /// State immediately after arrivals at `date`.
            let after: Content
            /// Combined bioavailable intake rate (mg/min) across all duration
            /// doses active over `(date, nextKnot.date)`.
            let rateMgPerMin: Double
        }

        let kinetics: ZeroOrderKinetics
        let doses: [Dose]
        private let knots: [Knot]

        init(doses: [Dose], kinetics: ZeroOrderKinetics) {
            self.kinetics = kinetics
            self.doses = doses.filter { $0.amountMg.isFinite && $0.amountMg > 0 }
                .sorted { $0.timestamp < $1.timestamp }

            guard !self.doses.isEmpty else {
                knots = []
                return
            }

            // Event deltas at each unique timestamp: bolus arrivals to the gut,
            // duration arrivals to undelivered mass, and constant-rate changes.
            var bolusAt: [Date: Double] = [:]
            var undeliveredAt: [Date: Double] = [:]
            var rateDeltaAt: [Date: Double] = [:]
            var dates = Set<Date>()

            for dose in self.doses {
                let absorbed = kinetics.bioavailability * dose.amountMg
                dates.insert(dose.timestamp)
                if let endTime = dose.endTime {
                    let durationMinutes = endTime.timeIntervalSince(dose.timestamp) / 60
                    let rate = absorbed / durationMinutes
                    dates.insert(endTime)
                    undeliveredAt[dose.timestamp, default: 0] += absorbed
                    rateDeltaAt[dose.timestamp, default: 0] += rate
                    rateDeltaAt[endTime, default: 0] -= rate
                } else {
                    bolusAt[dose.timestamp, default: 0] += absorbed
                }
            }

            let sortedDates = dates.sorted()
            var built: [Knot] = []
            built.reserveCapacity(sortedDates.count)
            var current = Content(circulatingMg: 0, unabsorbedMg: 0, undeliveredMg: 0)
            var previousDate = sortedDates[0]
            var activeRate = 0.0

            for date in sortedDates {
                let elapsed = date.timeIntervalSince(previousDate) / 60
                let before = elapsed > 0
                    ? Self.advance(current, minutes: elapsed, rateMgPerMin: activeRate, kinetics: kinetics)
                    : current
                let after = Content(
                    circulatingMg: before.circulatingMg,
                    unabsorbedMg: before.unabsorbedMg + (bolusAt[date] ?? 0),
                    undeliveredMg: before.undeliveredMg + (undeliveredAt[date] ?? 0),
                )
                activeRate = max(0, activeRate + (rateDeltaAt[date] ?? 0))
                built.append(Knot(date: date, before: before, after: after, rateMgPerMin: activeRate))
                current = after
                previousDate = date
            }
            knots = built
        }

        func content(at date: Date, includingDosesAtDate: Bool = true) -> Content {
            guard !knots.isEmpty else { return Content(circulatingMg: 0, unabsorbedMg: 0) }
            // Last knot at or before `date`.
            var lo = 0, hi = knots.count
            while lo < hi {
                let mid = (lo + hi) / 2
                if knots[mid].date <= date { lo = mid + 1 } else { hi = mid }
            }
            guard lo > 0 else { return Content(circulatingMg: 0, unabsorbedMg: 0) }
            let knot = knots[lo - 1]
            if knot.date == date {
                return includingDosesAtDate ? knot.after : knot.before
            }
            return Self.advance(
                knot.after,
                minutes: date.timeIntervalSince(knot.date) / 60,
                rateMgPerMin: knot.rateMgPerMin,
                kinetics: kinetics,
            )
        }

        /// A conservative horizon after the last event, including its absorption tail.
        var end: Date? {
            guard let last = knots.last, kinetics.vmaxMgPerMin > 0, kinetics.ka > 0 else { return nil }
            let total = last.after.remainingMg
            return last.date.addingTimeInterval((total / kinetics.vmaxMgPerMin + 30 / kinetics.ka) * 60)
        }

        /// Where the last circulating tail reaches zero, for chart extents.
        var circulationEnd: Date? {
            guard let last = knots.last, kinetics.vmaxMgPerMin > 0, kinetics.ka > 0 else { return nil }
            let content = last.after
            let flux = content.unabsorbedMg * kinetics.ka
            if content.circulatingMg > 0 || flux > kinetics.vmaxMgPerMin {
                var lo = flux > kinetics.vmaxMgPerMin ? log(flux / kinetics.vmaxMgPerMin) / kinetics.ka : 0
                var hi = lo + content.remainingMg / kinetics.vmaxMgPerMin + 60
                for _ in 0 ..< 60 where hi - lo > 0.01 {
                    let mid = (lo + hi) / 2
                    if Self.advance(content, minutes: mid, rateMgPerMin: 0, kinetics: kinetics).circulatingMg > 0 { lo = mid } else { hi = mid }
                }
                return last.date.addingTimeInterval(hi * 60)
            }
            // The final knot already has zero circulating mass (e.g. a slow sip whose rate stayed
            // under Vmax); find the last segment that actually had circulating drug.
            for index in stride(from: knots.count - 2, through: 0, by: -1) {
                let startKnot = knots[index]
                let endKnot = knots[index + 1]
                let span = endKnot.date.timeIntervalSince(startKnot.date) / 60
                guard span > 0 else { continue }
                if startKnot.after.circulatingMg > 0
                    || startKnot.after.unabsorbedMg * kinetics.ka > kinetics.vmaxMgPerMin
                    || startKnot.rateMgPerMin > kinetics.vmaxMgPerMin {
                    var lo = 0.0
                    var hi = span
                    for _ in 0 ..< 60 where hi - lo > 0.01 {
                        let mid = (lo + hi) / 2
                        if Self.advance(startKnot.after, minutes: mid, rateMgPerMin: startKnot.rateMgPerMin, kinetics: kinetics).circulatingMg > 0 {
                            lo = mid
                        } else {
                            hi = mid
                        }
                    }
                    return startKnot.date.addingTimeInterval(hi * 60)
                }
            }
            return nil
        }

        /// First date after the last logged dose starts with at most `targetMg` left
        /// (gut and unconsumed span included). Future doses must be excluded by the caller
        /// for a current estimate.
        func dateUntilRemaining(_ targetMg: Double) -> Date? {
            guard targetMg > 0, let last = doses.last, let end else { return nil }
            var lo = last.timestamp.timeIntervalSinceReferenceDate
            var hi = end.timeIntervalSinceReferenceDate
            guard content(at: end).remainingMg <= targetMg else { return nil }
            for _ in 0 ..< 60 where hi - lo > 1 {
                let mid = (lo + hi) / 2
                if content(at: Date(timeIntervalSinceReferenceDate: mid)).remainingMg > targetMg { lo = mid } else { hi = mid }
            }
            return Date(timeIntervalSinceReferenceDate: hi)
        }

        /// Whole-blood estimate in g/dL (numerically percent BAC). Only alcohol
        /// callers use this, with the catalog's blood-based Vd, not the separate
        /// total-body-water Vd fitted to the Michaelis-Menten model.
        func bloodAlcoholGramsPerDeciliter(at date: Date, weightKg: Double, vdLitersPerKg: Double) -> Double? {
            guard weightKg.isFinite, weightKg > 0, vdLitersPerKg.isFinite, vdLitersPerKg > 0 else { return nil }
            return content(at: date).circulatingMg / (vdLitersPerKg * weightKg) / 10_000
        }

        /// Exact closed-form peak minutes for a single dose consumed uniformly over
        /// `consumptionDurationMinutes` (0 for bolus). Returns 0 when absorption flux
        /// never outpaces elimination (`r * (1 - exp(-ka * T)) <= Vmax`).
        static func singleDosePeakMinutes(
            doseMg: Double,
            kinetics k: ZeroOrderKinetics,
            consumptionDurationMinutes duration: Double,
        ) -> Double {
            guard duration > 0 else { return PKModel.zeroOrderPeakMinutes(doseMg: doseMg, kinetics: k) }
            guard doseMg > 0, k.ka > 0, k.bioavailability > 0, k.vmaxMgPerMin > 0 else { return 0 }
            let rate = k.bioavailability * doseMg / duration
            let peakFlux = rate * (1 - exp(-k.ka * duration))
            guard peakFlux > k.vmaxMgPerMin else { return 0 }
            return duration + log(peakFlux / k.vmaxMgPerMin) / k.ka
        }

        /// Analytically exact advancement across a constant-rate segment. Because gut mass
        /// moves monotonically toward `rate / ka`, `ka * gut - Vmax` crosses zero at most once
        /// at `tStar`. Splitting there yields two monotone sub-segments on which flooring
        /// circulation at zero is exact.
        private static func advance(
            _ content: Content,
            minutes: Double,
            rateMgPerMin rate: Double,
            kinetics k: ZeroOrderKinetics,
        ) -> Content {
            guard minutes > 0 else { return content }
            let flux0 = k.ka * content.unabsorbedMg
            let denom = flux0 - rate
            if k.ka > 0, abs(denom) > 1e-12 {
                let ratio = (k.vmaxMgPerMin - rate) / denom
                if ratio > 0, ratio < 1 {
                    let tStar = -log(ratio) / k.ka
                    if tStar > 0, tStar < minutes {
                        let mid = advanceMonotone(content, minutes: tStar, rateMgPerMin: rate, kinetics: k)
                        return advanceMonotone(mid, minutes: minutes - tStar, rateMgPerMin: rate, kinetics: k)
                    }
                }
            }
            return advanceMonotone(content, minutes: minutes, rateMgPerMin: rate, kinetics: k)
        }

        private static func advanceMonotone(
            _ content: Content,
            minutes: Double,
            rateMgPerMin rate: Double,
            kinetics k: ZeroOrderKinetics,
        ) -> Content {
            guard minutes > 0 else { return content }
            let delivered = min(content.undeliveredMg, rate * minutes)
            let decay = exp(-k.ka * minutes)
            let gutSteady = k.ka > 0 ? rate / k.ka : 0
            let gut = content.unabsorbedMg * decay + gutSteady * (1 - decay)
            let absorbed = max(0, content.unabsorbedMg + rate * minutes - gut)
            return Content(
                circulatingMg: max(0, content.circulatingMg + absorbed - k.vmaxMgPerMin * minutes),
                unabsorbedMg: max(0, gut),
                undeliveredMg: max(0, content.undeliveredMg - delivered),
            )
        }
    }
}
