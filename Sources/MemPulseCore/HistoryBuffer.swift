import Foundation

public struct HistoryBuffer: Sendable, Equatable {
    public let capacity: Int
    public private(set) var points: [HistoryPoint]

    public init(capacity: Int = 60) {
        self.capacity = max(2, capacity)
        self.points = []
        self.points.reserveCapacity(self.capacity)
    }

    public mutating func append(_ point: HistoryPoint) {
        points.append(point)
        if points.count > capacity {
            points.removeFirst(points.count - capacity)
        }
    }

    public mutating func append(snapshot: MemorySnapshot) {
        append(HistoryPoint(snapshot: snapshot))
    }

    public mutating func clear() {
        points.removeAll(keepingCapacity: true)
    }

    public var latest: HistoryPoint? {
        points.last
    }

    public var peakUsedPercent: Double {
        points.map(\.usedPercent).max() ?? 0
    }

    public var averageUsedPercent: Double {
        guard !points.isEmpty else { return 0 }
        return points.reduce(0.0) { $0 + $1.usedPercent } / Double(points.count)
    }

    public var peakPressurePercent: Double {
        points.map(\.pressurePercent).max() ?? 0
    }

    public var averagePressurePercent: Double {
        guard !points.isEmpty else { return 0 }
        return points.reduce(0.0) { $0 + $1.pressurePercent } / Double(points.count)
    }
}
