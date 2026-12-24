import Foundation

/// Responder-chain actions for per-viewer zoom (`View › Zoom In / Zoom Out / Actual Size`).
@objc public protocol ViewerZoomActions {
    @objc optional func zoomIn(_ sender: Any?)
    @objc optional func zoomOut(_ sender: Any?)
    @objc optional func resetZoom(_ sender: Any?)
}
