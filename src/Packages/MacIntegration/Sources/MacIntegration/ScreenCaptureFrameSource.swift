import CoreMedia
import CoreVideo
import Foundation
import os
import RdpServer
import ScreenCaptureKit

/// Captures a display with ScreenCaptureKit and delivers BGRA frames.
public final class ScreenCaptureFrameSource: NSObject, FrameSource, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    public enum CaptureError: Error, CustomStringConvertible {
        case displayNotFound(UInt32)

        public var description: String {
            switch self {
            case .displayNotFound(let id): "display \(id) is not available for capture"
            }
        }
    }

    private static let logger = Logger(subsystem: "com.irdp", category: "capture")

    public let desktopSize: DesktopSize
    private let displayID: UInt32
    private var framesPerSecond: Int
    private let queue = DispatchQueue(label: "com.irdp.capture", qos: .userInteractive)
    private let lock = NSLock()
    // Guarded by `lock`.
    private var stream: SCStream?
    private var onFrame: (@Sendable (ScreenFrame) -> Void)?
    // Only accessed on `queue`. Dirty rectangles describe changes since the previous delivered sample,
    // so they are only usable when that sample was turned into a frame.
    private var previousSampleDelivered = false

    public init(displayID: UInt32, desktopSize: DesktopSize, framesPerSecond: Int) {
        self.displayID = displayID
        self.desktopSize = desktopSize
        self.framesPerSecond = min(max(framesPerSecond, 1), 60)
    }

    public func start(onFrame: @escaping @Sendable (ScreenFrame) -> Void) async throws {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        guard let display = content.displays.first(where: { $0.displayID == displayID }) else {
            throw CaptureError.displayNotFound(displayID)
        }
        let filter = SCContentFilter(display: display, excludingWindows: [])
        let configuration = makeConfiguration(framesPerSecond: lock.withLock { self.framesPerSecond })
        let stream = SCStream(filter: filter, configuration: configuration, delegate: self)
        try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue)
        lock.withLock {
            self.stream = stream
            self.onFrame = onFrame
        }
        try await stream.startCapture()
        Self.logger.info("capturing display \(self.displayID) at \(self.desktopSize.width)x\(self.desktopSize.height)")
    }

    public func setFrameRate(_ framesPerSecond: Int) async {
        let clamped = min(max(framesPerSecond, 1), 60)
        let stream = lock.withLock { () -> SCStream? in
            self.framesPerSecond = clamped
            return self.stream
        }
        guard let stream else { return }
        let configuration = makeConfiguration(framesPerSecond: clamped)
        try? await stream.updateConfiguration(configuration)
    }

    private func makeConfiguration(framesPerSecond: Int) -> SCStreamConfiguration {
        let configuration = SCStreamConfiguration()
        configuration.width = desktopSize.width
        configuration.height = desktopSize.height
        configuration.pixelFormat = kCVPixelFormatType_32BGRA
        configuration.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(framesPerSecond))
        configuration.showsCursor = false
        configuration.queueDepth = 4
        configuration.colorSpaceName = CGColorSpace.sRGB
        return configuration
    }

    public func stop() async {
        let stream = lock.withLock { () -> SCStream? in
            defer {
                self.stream = nil
                self.onFrame = nil
            }
            return self.stream
        }
        try? await stream?.stopCapture()
    }

    public func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, sampleBuffer.isValid,
              let attachments = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
              let info = attachments.first,
              let rawStatus = info[.status] as? Int else { return }
        // Idle samples repeat the previous image and keep the dirty rectangle chain intact.
        if SCFrameStatus(rawValue: rawStatus) == .idle { return }
        let canUseDirtyRects = previousSampleDelivered
        previousSampleDelivered = false
        guard SCFrameStatus(rawValue: rawStatus) == .complete, let pixelBuffer = sampleBuffer.imageBuffer else { return }
        let displayTime = (info[.displayTime] as? UInt64) ?? mach_absolute_time()
        guard var frame = Self.makeFrame(from: pixelBuffer, displayTime: displayTime) else { return }
        previousSampleDelivered = true
        if canUseDirtyRects { frame.dirtyRegions = Self.dirtyRegions(from: info, frameSize: frame.size) }
        let handler = lock.withLock { onFrame }
        handler?(frame)
    }

    public func stream(_ stream: SCStream, didStopWithError error: any Error) {
        Self.logger.error("capture stopped: \(error.localizedDescription, privacy: .public)")
    }

    /// Maps ScreenCaptureKit dirty rectangles to frame pixels; nil when they cannot be mapped reliably.
    /// The rectangles are in the captured content's coordinates, which are points on some systems and
    /// pixels on others, so on Retina displays both readings are included. The encoder verifies them regularly.
    static func dirtyRegions(from info: [SCStreamFrameInfo: Any], frameSize: DesktopSize) -> [ScreenRegion]? {
        guard let rawRects = info[.dirtyRects] as? [Any],
              let rawContent = info[.contentRect], CFGetTypeID(rawContent as CFTypeRef) == CFDictionaryGetTypeID(),
              let content = CGRect(dictionaryRepresentation: rawContent as! CFDictionary),
              content.width > 0, content.height > 0 else { return nil }
        let scaleX = Double(frameSize.width) / content.width
        let scaleY = Double(frameSize.height) / content.height
        // Scaled to fit with letterboxing: the mapping is not a plain scale.
        guard abs(scaleX - scaleY) / scaleX < 0.01 else { return nil }
        let pixelDensity = max(1, (info[.scaleFactor] as? Double) ?? 1)
        let readings = pixelDensity > 1 ? [1, 1 / pixelDensity] : [1.0]
        var regions: [ScreenRegion] = []
        for raw in rawRects {
            guard CFGetTypeID(raw as CFTypeRef) == CFDictionaryGetTypeID(),
                  let rect = CGRect(dictionaryRepresentation: raw as! CFDictionary) else { return nil }
            for factor in readings {
                // One pixel of margin absorbs rounding and filtering at the scaled edges.
                let left = Int((rect.minX * factor * scaleX).rounded(.down)) - 1
                let top = Int((rect.minY * factor * scaleY).rounded(.down)) - 1
                let right = Int((rect.maxX * factor * scaleX).rounded(.up)) + 1
                let bottom = Int((rect.maxY * factor * scaleY).rounded(.up)) + 1
                regions.append(ScreenRegion(x: left, y: top, width: right - left, height: bottom - top))
            }
        }
        return regions.count <= 256 ? regions : nil
    }

    static func makeFrame(from pixelBuffer: CVPixelBuffer, displayTime: UInt64) -> ScreenFrame? {
        CVPixelBufferLockBaseAddress(pixelBuffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(pixelBuffer) else { return nil }
        let width = CVPixelBufferGetWidth(pixelBuffer)
        let height = CVPixelBufferGetHeight(pixelBuffer)
        let sourceStride = CVPixelBufferGetBytesPerRow(pixelBuffer)
        let rowLength = width * 4
        let pixels = [UInt8](unsafeUninitializedCapacity: rowLength * height) { buffer, count in
            guard let destination = buffer.baseAddress else { return }
            for row in 0..<height {
                memcpy(destination + row * rowLength, base + row * sourceStride, rowLength)
            }
            count = rowLength * height
        }
        return ScreenFrame(width: width, height: height, bytesPerRow: rowLength, pixels: pixels, displayTime: displayTime)
    }
}
