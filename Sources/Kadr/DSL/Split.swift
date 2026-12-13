import Foundation
import CoreMedia

/// Clips side by side or one above another, each playing in its own part of the
/// frame at the same time, written as one line in a ``Video`` builder.
///
/// ```swift
/// let video = Video {
///     Split(.horizontal) {
///         VideoClip(url: host).trimmed(to: 0...10)
///         VideoClip(url: guest).trimmed(to: 0...10)
///     }
///     .spacing(0.01)
/// }
/// ```
///
/// Each clip in the block is a pane: it fills its part of the frame and is cut off
/// at its edges. To play several clips one after another in a pane, with transitions
/// between them, put them in a ``Track``. A ``Transition`` between two panes has
/// nothing to join, so it's left out.
///
/// A split is not a clip of its own: the builder splices its ``clips`` in place, a
/// ``Track`` per pane placed in its ``Region``. Like a Track, it plays alongside the
/// main timeline, from ``startTime``. Clips declared after it draw over it. Added in 1.6.
public struct Split: Sendable {

    /// Which way the panes are laid out.
    public enum Axis: Sendable, Hashable {
        /// Side by side, the first on the left.
        case horizontal
        /// One above another, the first at the top.
        case vertical
    }

    /// Which way the panes are laid out.
    public let axis: Axis

    /// The panes, in order.
    public let panes: [any Clip]

    /// When the panes start playing.
    public let startTime: CMTime

    /// The gap between neighbouring panes, as a fraction of the frame's shorter side.
    /// Half of it is left at the frame's edges too. Set via ``spacing(_:)``.
    public private(set) var gap: Double = 0

    /// Each pane's share of the frame, or `nil` for equal shares. Set via
    /// ``sizes(_:)``.
    public private(set) var weights: [Double]?

    /// Panes laid out along `axis`, starting at `time`.
    public init(_ axis: Axis = .horizontal, at time: CMTime = .zero, @VideoBuilder _ content: () -> [any Clip]) {
        self.axis = axis
        self.startTime = time
        self.panes = content().filter { !($0 is any TransitionClip) }
    }

    /// Panes laid out along `axis`, starting `time` seconds in.
    public init(_ axis: Axis = .horizontal, at time: TimeInterval, @VideoBuilder _ content: () -> [any Clip]) {
        self.init(axis, at: CMTime(seconds: time, preferredTimescale: 600), content)
    }

    /// Leaves a gap of `gap` between neighbouring panes, as a fraction of the frame's
    /// shorter side, and half of it at the frame's edges. What's below shows through.
    public func spacing(_ gap: Double) -> Split {
        var copy = self
        copy.gap = max(gap, 0)
        return copy
    }

    /// Gives the panes shares of the frame in proportion to `weights`: `.sizes(2, 1)`
    /// makes the first pane twice as wide as the second. A pane without a weight gets
    /// a share of `1`.
    public func sizes(_ weights: Double...) -> Split {
        var copy = self
        copy.weights = weights
        return copy
    }

    /// The part of the frame each pane is placed in.
    public var regions: [Region] {
        let shares = panes.indices.map { index in
            max(weights.flatMap { $0.indices.contains(index) ? $0[index] : nil } ?? 1, 0)
        }
        let total = shares.reduce(0, +)
        guard total > 0 else { return panes.map { _ in .full } }
        var offset = 0.0
        return shares.map { share in
            let start = offset / total, length = share / total
            offset += share
            let region = axis == .horizontal
                ? Region(x: start, y: 0, width: length, height: 1)
                : Region(x: 0, y: start, width: 1, height: length)
            return region.inset(by: gap / 2)
        }
    }

    /// The clips the split adds to a timeline: a ``Track`` per pane, placed in its
    /// region.
    public var clips: [any Clip] {
        zip(panes, regions).map { Pane.track(for: $0, in: $1, from: startTime) }
    }
}

/// Clips in a grid, filling it row by row, each playing in its own cell of the frame
/// at the same time, written as one line in a ``Video`` builder.
///
/// ```swift
/// let video = Video {
///     Grid(columns: 2) {
///         VideoClip(url: a).trimmed(to: 0...6)
///         VideoClip(url: b).trimmed(to: 0...6)
///         VideoClip(url: c).trimmed(to: 0...6)
///         VideoClip(url: d).trimmed(to: 0...6)
///     }
///     .spacing(0.01)
/// }
/// ```
///
/// There are as many rows as the clips need. Each clip fills its cell and is cut off
/// at its edges; put clips in a ``Track`` to play them one after another in a cell.
/// Like ``Split``, a grid is spliced in place as its ``clips``, and plays alongside
/// the main timeline from ``startTime``. Added in 1.6.
public struct Grid: Sendable {

    /// How many cells there are across.
    public let columns: Int

    /// The clips, one per cell, in reading order.
    public let cells: [any Clip]

    /// When the cells start playing.
    public let startTime: CMTime

    /// The gap between neighbouring cells, as a fraction of the frame's shorter side.
    /// Half of it is left at the frame's edges too. Set via ``spacing(_:)``.
    public private(set) var gap: Double = 0

    /// Clips in a grid `columns` wide, starting at `time`.
    public init(columns: Int, at time: CMTime = .zero, @VideoBuilder _ content: () -> [any Clip]) {
        self.columns = max(columns, 1)
        self.startTime = time
        self.cells = content().filter { !($0 is any TransitionClip) }
    }

    /// Clips in a grid `columns` wide, starting `time` seconds in.
    public init(columns: Int, at time: TimeInterval, @VideoBuilder _ content: () -> [any Clip]) {
        self.init(columns: columns, at: CMTime(seconds: time, preferredTimescale: 600), content)
    }

    /// Leaves a gap of `gap` between neighbouring cells, as a fraction of the frame's
    /// shorter side, and half of it at the frame's edges. What's below shows through.
    public func spacing(_ gap: Double) -> Grid {
        var copy = self
        copy.gap = max(gap, 0)
        return copy
    }

    /// How many rows the clips fill.
    public var rows: Int {
        max((cells.count + columns - 1) / columns, 1)
    }

    /// The part of the frame each cell is placed in.
    public var regions: [Region] {
        let width = 1 / Double(columns), height = 1 / Double(rows)
        return cells.indices.map { index in
            Region(
                x: Double(index % columns) * width, y: Double(index / columns) * height,
                width: width, height: height
            )
            .inset(by: gap / 2)
        }
    }

    /// The clips the grid adds to a timeline: a ``Track`` per cell, placed in its
    /// region.
    public var clips: [any Clip] {
        zip(cells, regions).map { Pane.track(for: $0, in: $1, from: startTime) }
    }
}

/// How ``Split`` and ``Grid`` turn a pane into a Track.
enum Pane {
    /// A Track pane keeps its clips, start offset, effects and opacity, and is moved to
    /// `start` and placed in `region`. Any other clip becomes a Track of its own. A
    /// clip with a region of its own keeps it.
    static func track(for pane: any Clip, in region: Region, from start: CMTime) -> Track {
        if let track = pane as? Track {
            return track.with {
                $0.startTime = CMTimeAdd(start, track.startTime ?? .zero)
                $0.region = track.region ?? region
            }
        }
        return Track(at: start) { pane }.placed(in: region)
    }
}

extension VideoBuilder {
    /// A ``Split``, spliced in place as its ``Split/clips``.
    public static func buildExpression(_ expression: Split) -> [any Clip] {
        expression.clips
    }

    /// A ``Grid``, spliced in place as its ``Grid/clips``.
    public static func buildExpression(_ expression: Grid) -> [any Clip] {
        expression.clips
    }
}
