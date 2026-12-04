import Darwin

/// A captured screen image in 32-bit BGRA format, rows ordered top to bottom.
public struct ScreenFrame: Sendable {
    /// Above this many dirty regions a frame is treated as changed anywhere.
    static let maximumDirtyRegions = 256

    public let width: Int
    public let height: Int
    public let bytesPerRow: Int
    public let pixels: [UInt8]
    /// When the image was shown on the display (`mach_continuous_time`/`mach_absolute_time` ticks), for latency statistics.
    public let displayTime: UInt64
    /// Areas that may differ from the previous captured frame, as reported by the capture source.
    /// `nil` when unknown: then every pixel may have changed.
    public var dirtyRegions: [ScreenRegion]?

    public init(width: Int, height: Int, bytesPerRow: Int, pixels: [UInt8], displayTime: UInt64 = mach_absolute_time(), dirtyRegions: [ScreenRegion]? = nil) {
        precondition(bytesPerRow >= width * 4 && pixels.count >= bytesPerRow * height, "invalid frame layout")
        self.width = width
        self.height = height
        self.bytesPerRow = bytesPerRow
        self.pixels = pixels
        self.displayTime = displayTime
        self.dirtyRegions = dirtyRegions
    }

    public var size: DesktopSize { DesktopSize(width: width, height: height) }

    /// This frame replacing `older`, which was never encoded: its changes are carried over.
    func coalescing(_ older: ScreenFrame) -> ScreenFrame {
        var result = self
        if let mine = dirtyRegions, let theirs = older.dirtyRegions, older.size == size, mine.count + theirs.count <= Self.maximumDirtyRegions {
            result.dirtyRegions = mine + theirs
        } else {
            result.dirtyRegions = nil
        }
        return result
    }
}
