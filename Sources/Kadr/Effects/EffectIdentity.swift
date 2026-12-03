import Foundation

/// A stable, namespaced name for an effect type, such as `"kadr.crop"` or
/// `"com.example.grain"`, so a saved project can say which effect it holds.
///
/// Names starting with `kadr.` are reserved for kadr's own effects. Added in 1.5.
public struct EffectTypeID: RawRepresentable, Hashable, Sendable, Codable, ExpressibleByStringLiteral, CustomStringConvertible {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public init(stringLiteral value: String) { self.rawValue = value }
    public var description: String { rawValue }

    public init(from decoder: Decoder) throws {
        rawValue = try decoder.singleValueContainer().decode(String.self)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }
}

/// An effect that can be saved and opened again: it names its type, and its
/// parameters are public and `Codable`.
///
/// kadr itself only defines the identity. Saving is kadr-persistence's job: it keeps a
/// registry from ``typeID`` to a decoder, and keeps an effect it can't decode as it
/// was, rather than dropping it. Added in 1.5.
public protocol IdentifiedEffect: VideoEffect, Codable {
    static var typeID: EffectTypeID { get }
}
