import Foundation

/// One line piece drawn inside a single history row. Row geometry: the row spans
/// `top ... bottom`, the commit node sits at the vertical middle.
struct GraphSegment: Equatable, Sendable {
    enum Part: Sendable {
        case full    // lane `fromLane` straight from top edge to bottom edge (pass-through)
        case upper   // from top edge at `fromLane` into the node at `toLane` (line coming from a child)
        case lower   // from the node at `fromLane` down to the bottom edge at `toLane` (line towards a parent)
    }
    // Keep the two byte-sized fields adjacent. Wide histories store hundreds of
    // thousands of segments and need no padding between these flags.
    var part: Part
    /// Parent is not part of the loaded history: the line fades out towards the bottom.
    var fades: Bool
    var fromLane: Int
    var toLane: Int
    var colorIndex: Int

    init(part: Part, fromLane: Int, toLane: Int, colorIndex: Int, fades: Bool = false) {
        self.part = part
        self.fades = fades
        self.fromLane = fromLane
        self.toLane = toLane
        self.colorIndex = colorIndex
    }
}

struct GraphRow: Equatable, Sendable {
    var nodeLane: Int
    var colorIndex: Int
    var segments: [GraphSegment]
    /// Number of lanes touched by this row (max lane index + 1).
    var laneCount: Int
    var isMerge: Bool
}

struct GraphLayout: Equatable, Sendable {
    var rows: [GraphRow] = []
    var maxLanes: Int = 1

    static let empty = GraphLayout()

    /// Assigns lanes to commits listed in topological order (children before parents).
    /// Runs in O(n · lanes).
    static func compute(_ commits: [Commit], paletteSize: Int = 8) -> GraphLayout {
        struct Lane { var sha: String; var color: Int }

        var known = Set<String>(minimumCapacity: commits.count)
        for c in commits { known.insert(c.id) }

        var lanes: [Lane?] = []
        var nextColor = 0
        var rows: [GraphRow] = []
        rows.reserveCapacity(commits.count)
        var maxLanes = 1

        func newColor() -> Int {
            let used = Set(lanes.compactMap { $0?.color })
            for k in 0..<paletteSize {
                let c = (nextColor + k) % paletteSize
                if !used.contains(c) { nextColor = c + 1; return c }
            }
            let c = nextColor % paletteSize
            nextColor += 1
            return c
        }

        func freeLane(excluding: Set<Int>) -> Int {
            for i in lanes.indices where lanes[i] == nil && !excluding.contains(i) { return i }
            lanes.append(nil)
            return lanes.count - 1
        }

        for commit in commits {
            var segments: [GraphSegment] = []
            // Pass-throughs precede arrivals in drawing order. Emit them during the
            // match scan, before allocating a lane for a new tip.
            var matching: [Int] = []
            for i in lanes.indices {
                guard let lane = lanes[i] else { continue }
                if lane.sha == commit.id {
                    matching.append(i)
                } else {
                    segments.append(GraphSegment(part: .full, fromLane: i, toLane: i, colorIndex: lane.color))
                }
            }

            // Node lane + color.
            let nodeLane: Int
            let nodeColor: Int
            if let first = matching.first {
                nodeLane = first
                nodeColor = lanes[first]!.color
            } else {
                let color = newColor()
                nodeLane = freeLane(excluding: [])
                lanes[nodeLane] = Lane(sha: commit.id, color: color)
                nodeColor = color
            }

            // Lines arriving at the node from children.
            for m in matching {
                segments.append(GraphSegment(part: .upper, fromLane: m, toLane: nodeLane, colorIndex: lanes[m]!.color))
            }

            // Free every lane that ended in this node.
            var freedHere = Set<Int>()
            for m in matching { lanes[m] = nil; freedHere.insert(m) }
            lanes[nodeLane] = nil
            freedHere.insert(nodeLane)

            // Lines towards the parents.
            var fadeDrawn = false
            for (idx, parent) in commit.parents.enumerated() {
                guard known.contains(parent) else {
                    if !fadeDrawn {
                        segments.append(GraphSegment(part: .lower, fromLane: nodeLane, toLane: nodeLane, colorIndex: nodeColor, fades: true))
                        fadeDrawn = true
                    }
                    continue
                }
                // A first parent already tracked by a lane to the right keeps this lane (lines converge at the
                // parent's row); otherwise a line towards an already-tracked parent joins that lane.
                if let existing = lanes.indices.first(where: { lanes[$0]?.sha == parent }), idx > 0 || existing < nodeLane {
                    segments.append(GraphSegment(part: .lower, fromLane: nodeLane, toLane: existing, colorIndex: lanes[existing]!.color))
                } else if idx == 0 {
                    lanes[nodeLane] = Lane(sha: parent, color: nodeColor)
                    segments.append(GraphSegment(part: .lower, fromLane: nodeLane, toLane: nodeLane, colorIndex: nodeColor))
                } else {
                    let target = freeLane(excluding: freedHere)
                    let color = newColor()
                    lanes[target] = Lane(sha: parent, color: color)
                    segments.append(GraphSegment(part: .lower, fromLane: nodeLane, toLane: target, colorIndex: color))
                }
            }

            // Trim trailing empty lanes.
            while let last = lanes.last, last == nil { lanes.removeLast() }

            var touched = nodeLane + 1
            for s in segments { touched = max(touched, s.fromLane + 1, s.toLane + 1) }
            maxLanes = max(maxLanes, touched)
            rows.append(GraphRow(nodeLane: nodeLane, colorIndex: nodeColor, segments: segments,
                                 laneCount: touched, isMerge: commit.parents.count > 1))
        }
        return GraphLayout(rows: rows, maxLanes: maxLanes)
    }
}
