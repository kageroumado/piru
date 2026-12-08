import Foundation

extension PKModel {
    /// All doses of one capacity-limited substance share one clearing enzyme.
    /// Between doses the gut empties exponentially and circulation loses at most
    /// one `Vmax`. Clearance stops at zero; idle time cannot pay for a later dose.
    /// Uses the same first-order absorption / zero-order approximation as
    /// `zeroOrderBodyContent` (Norberg 2000, doi:10.1046/j.1365-2125.2000.00194.x).
    nonisolated struct ZeroOrderCourse: Hashable, Sendable {
        nonisolated struct Dose: Hashable, Sendable {
            let timestamp: Date
            let amountMg: Double
        }

        nonisolated struct Content: Hashable, Sendable {
            let circulatingMg: Double
            let unabsorbedMg: Double

            var remainingMg: Double { circulatingMg + unabsorbedMg }
        }

        let kinetics: ZeroOrderKinetics
        let doses: [Dose]
        private let contents: [Content]

        init(doses: [Dose], kinetics: ZeroOrderKinetics) {
            self.kinetics = kinetics
            self.doses = doses.filter { $0.amountMg.isFinite && $0.amountMg > 0 }
                .sorted { $0.timestamp < $1.timestamp }
            var contents: [Content] = []
            var previous = Content(circulatingMg: 0, unabsorbedMg: 0)
            var previousDate = self.doses.first?.timestamp ?? .distantPast
            for dose in self.doses {
                let content = Self.advance(previous, minutes: dose.timestamp.timeIntervalSince(previousDate) / 60, kinetics: kinetics)
                previous = Content(
                    circulatingMg: content.circulatingMg,
                    unabsorbedMg: content.unabsorbedMg + kinetics.bioavailability * dose.amountMg,
                )
                contents.append(previous)
                previousDate = dose.timestamp
            }
            self.contents = contents
        }

        func content(at date: Date, includingDosesAtDate: Bool = true) -> Content {
            // Last dose at or before the requested date, including simultaneous doses.
            var lo = 0, hi = doses.count
            while lo < hi {
                let mid = (lo + hi) / 2
                if doses[mid].timestamp < date || (includingDosesAtDate && doses[mid].timestamp == date) { lo = mid + 1 } else { hi = mid }
            }
            guard lo > 0 else { return Content(circulatingMg: 0, unabsorbedMg: 0) }
            let index = lo - 1
            return Self.advance(contents[index], minutes: date.timeIntervalSince(doses[index].timestamp) / 60, kinetics: kinetics)
        }

        /// A conservative horizon after the last dose, including its absorption tail.
        var end: Date? {
            guard let last = doses.last, kinetics.vmaxMgPerMin > 0, kinetics.ka > 0 else { return nil }
            let total = contents.last?.remainingMg ?? 0
            return last.timestamp.addingTimeInterval((total / kinetics.vmaxMgPerMin + 30 / kinetics.ka) * 60)
        }

        /// Where the last circulating tail reaches zero, for chart extents.
        var circulationEnd: Date? {
            guard let last = doses.last, let content = contents.last,
                  kinetics.vmaxMgPerMin > 0, kinetics.ka > 0 else { return nil }
            let flux = content.unabsorbedMg * kinetics.ka
            var lo = flux > kinetics.vmaxMgPerMin ? log(flux / kinetics.vmaxMgPerMin) / kinetics.ka : 0
            var hi = lo + content.remainingMg / kinetics.vmaxMgPerMin + 60
            for _ in 0 ..< 60 where hi - lo > 0.01 {
                let mid = (lo + hi) / 2
                if Self.advance(content, minutes: mid, kinetics: kinetics).circulatingMg > 0 { lo = mid } else { hi = mid }
            }
            return last.timestamp.addingTimeInterval(hi * 60)
        }

        /// First date after the last logged dose with at most `targetMg` left
        /// (gut included). Future doses must be excluded by the caller for a current estimate.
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

        private static func advance(_ content: Content, minutes: Double, kinetics: ZeroOrderKinetics) -> Content {
            let gut = content.unabsorbedMg * exp(-kinetics.ka * minutes)
            let absorbed = content.unabsorbedMg - gut
            // Absorption flux only decreases between doses, so once circulation
            // reaches zero it cannot rise again until another dose arrives.
            return Content(
                circulatingMg: max(0, content.circulatingMg + absorbed - kinetics.vmaxMgPerMin * minutes),
                unabsorbedMg: gut,
            )
        }
    }
}
