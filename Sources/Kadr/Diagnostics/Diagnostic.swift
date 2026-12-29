import Foundation

/// Something that will make an export differ from what a ``Video`` seems to ask for,
/// found by ``Video/diagnose()`` before rendering.
///
/// ```swift
/// for diagnostic in await video.diagnose() {
///     print(diagnostic)
/// }
/// // warning [frameRateDowngrade] clip [1]: beach.mov is 59.94 fps and the export is 30 fps, … Fix: …
/// ```
///
/// Match on ``kind`` and ``severity``, which are stable. The wording of ``message``
/// and ``fix`` may improve in any release. Added in 1.4.
public struct Diagnostic: Sendable, Hashable, CustomStringConvertible {

    /// How much a diagnostic matters.
    public enum Severity: Int, Sendable, Hashable, Comparable, CustomStringConvertible {
        /// Worth knowing; the export does what was asked.
        case info
        /// The export will run, but won't be what the composition seems to ask for.
        case warning
        /// The export will fail.
        case error

        public static func < (lhs: Severity, rhs: Severity) -> Bool { lhs.rawValue < rhs.rawValue }

        public var description: String {
            switch self {
            case .info: "info"
            case .warning: "warning"
            case .error: "error"
            }
        }
    }

    /// What was found.
    ///
    /// A struct rather than an enum, so new checks can ship in a minor release
    /// without breaking anyone's exhaustive `switch`.
    public struct Kind: RawRepresentable, Sendable, Hashable, CustomStringConvertible {
        public let rawValue: String
        public init(rawValue: String) { self.rawValue = rawValue }
        public var description: String { rawValue }

        /// A `VideoClip`'s file is missing, isn't a file URL, has no video track, or
        /// can't be read. The export will throw.
        public static let unreadableSource = Kind(rawValue: "unreadableSource")
        /// A clip is of a type kadr can't render: not one of kadr's clips and not a
        /// ``RenderableClip``. The export will throw. Added in 1.5.
        public static let unsupportedClip = Kind(rawValue: "unsupportedClip")
        /// An overlay is of a type kadr can't draw: not one of kadr's overlays and not
        /// an ``OverlayRenderable``. The export will throw. Added in 1.5.
        public static let unsupportedOverlay = Kind(rawValue: "unsupportedOverlay")
        /// The `Video` has overlays (or a watermark) and this is an iOS Simulator
        /// before 27.0, where an overlay export throws. See <doc:KnownPlatformIssues>.
        public static let overlaysOnSimulator = Kind(rawValue: "overlaysOnSimulator")
        /// A source plays more frames a second than the preset exports, so frames are dropped.
        public static let frameRateDowngrade = Kind(rawValue: "frameRateDowngrade")
        /// A source's frames aren't evenly spaced. They're resampled to the preset's
        /// rate, which can look like stutter.
        public static let variableFrameRate = Kind(rawValue: "variableFrameRate")
        /// A source is HDR (HLG or PQ) and the export is SDR, so it's converted.
        public static let hdrToSDR = Kind(rawValue: "hdrToSDR")
        /// ``Video/compositor(_:)-(MultiInputCompositor)`` was set on a composition the
        /// engine wouldn't run it for: one with every clip on one track. Reported by
        /// kadr 1.4 only; since 1.5 the compositor runs on every composition.
        public static let ignoredCompositor = Kind(rawValue: "ignoredCompositor")
        /// A source's shape differs from the preset's by more than 10%, so filling the
        /// frame crops it.
        public static let aspectFillCrop = Kind(rawValue: "aspectFillCrop")
        /// A clip's filters or compositors were rendered in a pass of their own before
        /// the export: one extra encode. Reported by kadr 1.4 only; since 1.5 they run
        /// per frame in the compositor, with no extra encode.
        public static let filterPreRender = Kind(rawValue: "filterPreRender")
    }

    public let kind: Kind
    public let severity: Severity
    /// One sentence on what will happen.
    public let message: String
    /// One sentence on what to change, with the modifier to use, or `nil` when there
    /// is nothing to change.
    public let fix: String?
    /// The clip it concerns, when it concerns one.
    public let clip: ClipReference?

    public init(kind: Kind, severity: Severity, message: String, fix: String? = nil, clip: ClipReference? = nil) {
        self.kind = kind
        self.severity = severity
        self.message = message
        self.fix = fix
        self.clip = clip
    }

    /// The line a person or an agent reads:
    /// `warning [frameRateDowngrade] clip [1]: … Fix: …`.
    public var description: String {
        var line = "\(severity) [\(kind)]"
        if let clip { line += " clip \(clip)" }
        line += ": \(message)"
        if let fix { line += " Fix: \(fix)" }
        return line
    }
}

/// Where a clip sits in a ``Video``: its ``ClipID`` if it has one, and its position in
/// the builder either way.
///
/// `path` is `[2]` for the third clip of the `Video`, and `[3, 0]` for the first clip
/// inside a ``Track`` that is the fourth. ``Transition``s count, since they're in
/// ``Video/clips``. Added in 1.4.
public struct ClipReference: Sendable, Hashable, CustomStringConvertible {
    public let id: ClipID?
    public let path: [Int]

    public init(id: ClipID?, path: [Int]) {
        self.id = id
        self.path = path
    }

    /// `[2]`, `[3].clips[0]`, or `"intro" [2]` for a clip with an ID.
    public var description: String {
        var text = path.first.map { "[\($0)]" } ?? ""
        for index in path.dropFirst() { text += ".clips[\(index)]" }
        if let id { text = "\"\(id)\" " + text }
        return text
    }
}
