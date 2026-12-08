import Foundation

/// Projects a shared clearance course onto a chart's scale. Each occasion uses
/// its own dose weights, so a cleared occasion cannot rescale another one's
/// curve. The underlying mass always comes from the complete course.
nonisolated struct ZeroOrderDisplayCurve: Sendable {
    private struct Scale: Sendable {
        let start: Date
        var amountMg: Double
        var weight: Double
    }

    let course: PKModel.ZeroOrderCourse
    private let scales: [Scale]

    /// Weights are parallel to `course.doses`, in chronological order.
    init(course: PKModel.ZeroOrderCourse, weights: [Double]) {
        self.course = course
        guard weights.count == course.doses.count else {
            scales = []
            return
        }
        var scales: [Scale] = []
        for (index, dose) in course.doses.enumerated() {
            let startsOccasion = index == 0 || (
                dose.timestamp > course.doses[index - 1].timestamp
                    && course.content(at: dose.timestamp, includingDosesAtDate: false).circulatingMg == 0
            )
            let weight = weights[index].isFinite ? max(0, weights[index]) : 0
            if startsOccasion {
                scales.append(Scale(start: dose.timestamp, amountMg: dose.amountMg, weight: weight))
            } else {
                scales[scales.count - 1].amountMg += dose.amountMg
                scales[scales.count - 1].weight += weight
            }
        }
        self.scales = scales
    }

    func value(at date: Date) -> Double {
        var lo = 0, hi = scales.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if scales[mid].start <= date { lo = mid + 1 } else { hi = mid }
        }
        guard lo > 0 else { return 0 }
        let scale = scales[lo - 1]
        return course.content(at: date).circulatingMg * scale.weight / scale.amountMg
    }
}
