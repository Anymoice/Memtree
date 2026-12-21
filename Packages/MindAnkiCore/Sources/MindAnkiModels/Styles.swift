import Foundation

// MARK: - Node formatting

/// Node-level character style (applies to the whole node text in the outline
/// and the mind map). Stored as an integer bit mask in `outline_nodes.text_style`.
public struct NodeTextStyle: OptionSet, Codable, Sendable, Hashable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }

    public static let bold = NodeTextStyle(rawValue: 1 << 0)
    public static let italic = NodeTextStyle(rawValue: 1 << 1)
    public static let underline = NodeTextStyle(rawValue: 1 << 2)
    public static let strikethrough = NodeTextStyle(rawValue: 1 << 3)

    public static let all: [NodeTextStyle] = [.bold, .italic, .underline, .strikethrough]
}

/// Named palette slot for node text colour / highlight. Names (not RGB) are
/// stored so every theme and appearance (light / dark) can render its own tint.
public enum NodeColor: String, Codable, Sendable, CaseIterable, Hashable {
    case red, orange, yellow, green, teal, blue, purple, gray
}

/// Heading level of a node: 0 = body text, 1…3 = H1…H3.
public enum NodeHeading {
    public static let range = 0...3
    public static func clamp(_ level: Int) -> Int { min(max(level, range.lowerBound), range.upperBound) }
}

// MARK: - Mind map presentation (per document)

/// Overall shape of the mind map.
public enum MapStructure: String, Codable, Sendable, CaseIterable, Hashable {
    /// Root in the centre, branches split to both sides.
    case balanced
    /// Root on the left, branches grow to the right (logic chart).
    case right
    /// Root on the right, branches grow to the left.
    case left
    /// Root on top, branches grow downwards (organisation chart).
    case down
    /// Root on top-left, descendants listed in indented columns below (directory tree).
    case tree
}

/// How parent → child connectors are drawn.
public enum MapEdgeStyle: String, Codable, Sendable, CaseIterable, Hashable {
    /// Smooth cubic curves.
    case curve
    /// Orthogonal elbows with rounded corners.
    case elbow
    /// Straight segments.
    case straight
    /// Curves that taper from thick (near the root) to thin.
    case tapered
}

/// Built-in colour themes for the mind map. Palettes are defined by the app.
public enum MapTheme: String, Codable, Sendable, CaseIterable, Hashable {
    case mist, meadow, ink, amber, dusk, sakura
}
