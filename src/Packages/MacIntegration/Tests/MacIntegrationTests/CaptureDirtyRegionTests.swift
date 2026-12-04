import CoreGraphics
import RdpServer
import ScreenCaptureKit
import Testing
@testable import MacIntegration

struct CaptureDirtyRegionTests {
    private func info(dirty: [CGRect], content: CGRect, scaleFactor: Double) -> [SCStreamFrameInfo: Any] {
        [.dirtyRects: dirty.map { $0.dictionaryRepresentation }, .contentRect: content.dictionaryRepresentation, .scaleFactor: scaleFactor]
    }

    @Test func scalesToFrameSize() throws {
        let regions = try #require(ScreenCaptureFrameSource.dirtyRegions(
            from: info(dirty: [CGRect(x: 100, y: 50, width: 10, height: 10)], content: CGRect(x: 0, y: 0, width: 1920, height: 1080), scaleFactor: 1),
            frameSize: DesktopSize(width: 1280, height: 720)))
        #expect(regions.count == 1)
        let region = regions[0]
        #expect(region.x <= 66 && region.y <= 33 && region.x + region.width >= 74 && region.y + region.height >= 40)
    }

    @Test func retinaIncludesPointAndPixelReadings() throws {
        let regions = try #require(ScreenCaptureFrameSource.dirtyRegions(
            from: info(dirty: [CGRect(x: 400, y: 200, width: 20, height: 20)], content: CGRect(x: 0, y: 0, width: 1512, height: 982), scaleFactor: 2),
            frameSize: DesktopSize(width: 1512, height: 982)))
        #expect(regions.count == 2)
        #expect(regions.contains { $0.x <= 400 && $0.x + $0.width >= 420 })
        #expect(regions.contains { $0.x <= 200 && $0.x + $0.width >= 210 })
    }

    @Test func letterboxedCaptureHasNoRegions() {
        #expect(ScreenCaptureFrameSource.dirtyRegions(
            from: info(dirty: [], content: CGRect(x: 0, y: 0, width: 1920, height: 1080), scaleFactor: 1),
            frameSize: DesktopSize(width: 1024, height: 768)) == nil)
    }
}
