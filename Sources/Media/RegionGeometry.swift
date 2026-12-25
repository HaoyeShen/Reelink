import AppKit
import CoreGraphics

/// Pure coordinate conversion helpers between AppKit (global bottom-left origin)
/// and ScreenCaptureKit (display-local upper-left origin, in logical points).
enum RegionGeometry {
    static let minimumSide: CGFloat = 64

    /// Converts a selection rect given in a screen's local AppKit coordinates (bottom-left origin)
    /// into a ScreenCaptureKit `sourceRect` (upper-left origin, clamped to the display).
    static func localAppKitToSourceRect(_ localRect: CGRect, displaySize: CGSize) -> CGRect {
        let normalized = localRect.standardized
        let flippedY = displaySize.height - normalized.maxY
        let raw = CGRect(x: normalized.origin.x, y: flippedY, width: normalized.width, height: normalized.height)
        return clamp(raw, to: displaySize)
    }

    /// Converts a global AppKit rect (bottom-left of primary screen) into a Region for the target display.
    static func globalAppKitToRegion(_ globalRect: CGRect, screenFrame: CGRect, displayID: CGDirectDisplayID) -> Region {
        let normalized = globalRect.standardized
        let localX = normalized.minX - screenFrame.minX
        let localTopY = screenFrame.maxY - normalized.maxY
        let rect = clamp(
            CGRect(x: localX, y: localTopY, width: normalized.width, height: normalized.height),
            to: screenFrame.size
        )
        return Region(displayID: displayID, rect: rect, displaySize: screenFrame.size)
    }

    /// Converts a ScreenCaptureKit `Region` (display-local top-left origin) back to global AppKit coordinates.
    static func regionToGlobalAppKit(_ region: Region, screenFrame: CGRect) -> CGRect {
        let clamped = clamp(region.rect, to: screenFrame.size)
        return CGRect(
            x: screenFrame.minX + clamped.minX,
            y: screenFrame.maxY - clamped.maxY,
            width: clamped.width,
            height: clamped.height
        )
    }

    /// Converts a ScreenCaptureKit `Region` (display-local top-left origin) to local AppKit coordinates (bottom-left).
    static func sourceRectToLocalAppKit(_ sourceRect: CGRect, displaySize: CGSize) -> CGRect {
        let clamped = clamp(sourceRect, to: displaySize)
        return CGRect(
            x: clamped.minX,
            y: displaySize.height - clamped.maxY,
            width: clamped.width,
            height: clamped.height
        )
    }

    /// Converts a ScreenCaptureKit global Quartz display rect (primary upper-left origin) to global AppKit rect.
    static func quartzGlobalToAppKit(_ quartzRect: CGRect, primaryDisplayHeight: CGFloat) -> CGRect {
        CGRect(
            x: quartzRect.minX,
            y: primaryDisplayHeight - quartzRect.maxY,
            width: quartzRect.width,
            height: quartzRect.height
        )
    }

    /// Clamps a source rect to fit within [0, 0, displaySize.width, displaySize.height] with a minimum size.
    static func clamp(_ rect: CGRect, to displaySize: CGSize) -> CGRect {
        let maxW = max(2, displaySize.width)
        let maxH = max(2, displaySize.height)
        let minW = min(minimumSide, maxW)
        let minH = min(minimumSide, maxH)
        let w = min(maxW, max(minW, rect.width.rounded()))
        let h = min(maxH, max(minH, rect.height.rounded()))
        let x = min(maxW - w, max(0, rect.minX.rounded()))
        let y = min(maxH - h, max(0, rect.minY.rounded()))
        return CGRect(x: x, y: y, width: w, height: h)
    }

    /// Builds a centered preset region on a given display.
    static func centeredPreset(pixelWidth: CGFloat, pixelHeight: CGFloat, scale: CGFloat, displayID: CGDirectDisplayID, displaySize: CGSize) -> Region {
        let effectiveScale = max(1, scale)
        let targetW = min(displaySize.width, pixelWidth / effectiveScale)
        let targetH = min(displaySize.height, pixelHeight / effectiveScale)
        let x = ((displaySize.width - targetW) / 2).rounded()
        let y = ((displaySize.height - targetH) / 2).rounded()
        return Region(
            displayID: displayID,
            rect: clamp(CGRect(x: x, y: y, width: targetW, height: targetH), to: displaySize),
            displaySize: displaySize
        )
    }

    /// Scales a region stored for an old display size to stay valid if resolution changed.
    static func sanitize(_ region: Region, for displaySize: CGSize) -> Region {
        Region(displayID: region.displayID, rect: clamp(region.rect, to: displaySize), displaySize: displaySize)
    }
}
