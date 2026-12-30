import CoreGraphics

/// The page inside the player card is never laid out again: the card is only clipped, scaled and moved,
/// so YouTube keeps working at full size inside the mini window.
enum MiniPlayerGeometry {
    static let widthLimits: ClosedRange<CGFloat> = 0.38...0.96
    static let defaultWidth: CGFloat = 0.56

    struct Placement { var clip: CGRect; var scale: CGFloat; var center: CGPoint }

    static func lerp(_ a: CGFloat, _ b: CGFloat, _ t: CGFloat) -> CGFloat { a + (b - a) * t }

    /// - Parameters:
    ///   - card: full-size card on screen
    ///   - video: video box inside the card
    ///   - mini: where the video ends up on screen when minimized
    ///   - t: 0 = expanded, 1 = minimized
    static func placement(card: CGRect, video: CGRect, mini: CGRect, t: CGFloat) -> Placement {
        let scale = lerp(1, mini.width / video.width, t)
        let clip = CGRect(x: video.minX * t, y: video.minY * t,
                          width: lerp(card.width, video.width, t), height: lerp(card.height, video.height, t))
        let videoX = lerp(card.minX + video.minX, mini.minX, t)
        let videoY = lerp(card.minY + video.minY, mini.minY, t)
        let origin = CGPoint(x: videoX + (clip.minX - video.minX) * scale, y: videoY + (clip.minY - video.minY) * scale)
        return Placement(clip: clip, scale: scale,
                         center: CGPoint(x: origin.x + clip.width * scale / 2, y: origin.y + clip.height * scale / 2))
    }

    /// Keeps the mini window inside `bounds` and within its size limits, preserving the video's proportions.
    static func constrain(_ mini: CGRect, in bounds: CGRect, heightPerWidth: CGFloat) -> CGRect {
        let maxWidth = min(bounds.width * widthLimits.upperBound, bounds.height * 0.6 / heightPerWidth)
        let minWidth = min(bounds.width * widthLimits.lowerBound, maxWidth)
        let width = min(max(mini.width, minWidth), maxWidth)
        let height = width * heightPerWidth
        return CGRect(x: min(max(mini.minX, bounds.minX), max(bounds.minX, bounds.maxX - width)),
                      y: min(max(mini.minY, bounds.minY), max(bounds.minY, bounds.maxY - height)),
                      width: width, height: height)
    }

    /// Resizes around a focus point, as a pinch does.
    static func scale(_ mini: CGRect, by factor: CGFloat, around focus: CGPoint) -> CGRect {
        CGRect(x: focus.x - (focus.x - mini.minX) * factor, y: focus.y - (focus.y - mini.minY) * factor,
               width: mini.width * factor, height: mini.height * factor)
    }
}
