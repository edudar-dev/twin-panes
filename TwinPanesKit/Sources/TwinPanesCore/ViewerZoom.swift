/// Per-viewer zoom factor expressed in integer percent so repeated steps never drift.
public struct ViewerZoom: Equatable, Hashable, Codable, Sendable {
    public static let defaultPercent = 100
    public static let minPercent = 30
    public static let maxPercent = 500
    public static let stepPercent = 10
    public static let minScaledFontSize: Double = 4

    public static let actualSize = ViewerZoom(percent: defaultPercent)

    /// Clamped zoom percentage in `minPercent...maxPercent`.
    public let percent: Int

    public init(percent: Int) {
        self.percent = min(max(percent, Self.minPercent), Self.maxPercent)
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        self.init(percent: try container.decode(Int.self))
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(percent)
    }

    /// Multiplicative scale relative to 100% (`1.0` at actual size).
    public var scale: Double { Double(percent) / Double(Self.defaultPercent) }

    /// Whether this zoom level is at 100% (actual size).
    public var isActualSize: Bool { percent == Self.defaultPercent }

    /// Returns a zoom stepped up by `stepPercent`, clamped at `maxPercent`.
    public func zoomedIn() -> ViewerZoom {
        ViewerZoom(percent: percent + Self.stepPercent)
    }

    /// Returns a zoom stepped down by `stepPercent`, clamped at `minPercent`.
    public func zoomedOut() -> ViewerZoom {
        ViewerZoom(percent: percent - Self.stepPercent)
    }

    /// Scales a base font point size by `scale`, floored at `minimum`.
    public func scaledFontSize(
        base: Double, minimum: Double = ViewerZoom.minScaledFontSize
    ) -> Double {
        max(minimum, base * scale)
    }
}
