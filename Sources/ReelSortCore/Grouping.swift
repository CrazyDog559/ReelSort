import Foundation

/// Puts look-alikes together. A picture joins the group holding its closest match, if that is close enough.
struct Grouper {
    struct Cluster { var id: UUID; var prints: [[Float]]; var lastDate: Date?; var isExisting: Bool }
    var clusters: [Cluster]
    let threshold: Double

    init(threshold: Double, existing: [Library.Group] = []) {
        self.threshold = threshold
        clusters = existing.map { Cluster(id: $0.id, prints: $0.prints.map(Library.unpack), lastDate: nil, isExisting: true) }
    }

    mutating func place(_ print: [Float], date: Date?) -> UUID {
        guard !print.isEmpty else { return UUID() }
        var best: (index: Int, distance: Double)?
        for (i, c) in clusters.enumerated() {
            guard var d = c.prints.map({ VisualAnalysis.distance($0, print) }).min() else { continue }
            // Shots taken within a minute of each other are more likely to be the same scene.
            if let a = c.lastDate, let b = date, abs(a.timeIntervalSince(b)) < 60 { d *= 0.9 }
            if d < (best?.distance ?? .infinity) { best = (i, d) }
        }
        if let best, best.distance <= threshold {
            // Only the first few members define the look, so a group can't drift into something else.
            if clusters[best.index].prints.count < 3, !clusters[best.index].isExisting { clusters[best.index].prints.append(print) }
            clusters[best.index].lastDate = date ?? clusters[best.index].lastDate
            return clusters[best.index].id
        }
        let c = Cluster(id: UUID(), prints: [print], lastDate: date, isExisting: false)
        clusters.append(c)
        return c.id
    }
}
