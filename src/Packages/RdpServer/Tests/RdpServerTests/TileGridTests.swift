import RdpProtocol
import Testing
@testable import RdpServer

struct TileGridTests {
    private func frame(_ size: DesktopSize, painting points: [(Int, Int)] = [], regions: [ScreenRegion]? = nil) -> ScreenFrame {
        var pixels = [UInt8](repeating: 0, count: size.width * size.height * 4)
        for (x, y) in points { pixels[(y * size.width + x) * 4] = 255 }
        return ScreenFrame(width: size.width, height: size.height, bytesPerRow: size.width * 4, pixels: pixels, dirtyRegions: regions)
    }

    @Test(arguments: [
        (1280, 720, 20, 12), (1920, 1080, 30, 17), (2560, 1440, 40, 23), (3840, 2160, 60, 34),
        (1366, 768, 22, 12), (1440, 900, 23, 15), (1600, 900, 25, 15), (1680, 1050, 27, 17), (2560, 1600, 40, 25),
    ])
    func gridMatchesResolution(width: Int, height: Int, columns: Int, rows: Int) {
        let grid = TileGrid(size: DesktopSize(width: width, height: height))
        #expect(grid.columns == columns && grid.rows == rows)
        let last = grid.frame(ofTile: grid.tileCount - 1)
        #expect(last.left + last.width == width && last.top + last.height == height)
        #expect(last.width == (width % 64 == 0 ? 64 : width % 64))
        #expect(last.height == (height % 64 == 0 ? 64 : height % 64))
    }

    @Test func regionsMapToTouchedTiles() {
        let grid = TileGrid(size: DesktopSize(width: 1920, height: 1080))
        #expect(grid.tiles(intersecting: [ScreenRegion(x: 63, y: 0, width: 2, height: 1)]) == [0, 1])
        #expect(grid.tiles(intersecting: [ScreenRegion(x: 1900, y: 1070, width: 100, height: 100)]) == [16 * 30 + 29])
        #expect(grid.tiles(intersecting: [ScreenRegion(x: -10, y: -10, width: 5, height: 5)]).isEmpty)
    }

    @Test func detectorFollowsFrameSize() {
        let detector = TileChangeDetector()
        let small = DesktopSize(width: 1280, height: 720), large = DesktopSize(width: 1920, height: 1080)
        #expect(detector.changedTiles(frame(small, painting: [(1279, 719)]), comparedTo: frame(small)) == [12 * 20 - 1])
        #expect(detector.grid.columns == 20)
        #expect(detector.changedTiles(frame(large, painting: [(1919, 1079)]), comparedTo: frame(large)) == [17 * 30 - 1])
        #expect(detector.grid.columns == 30 && detector.grid.rows == 17)
    }

    @Test func dirtyRegionsLimitComparedTiles() {
        let detector = TileChangeDetector()
        let size = DesktopSize(width: 640, height: 480)
        // Pixels changed in tiles 0 and 9, but only tile 0 is reported dirty.
        let current = frame(size, painting: [(0, 0), (600, 0)], regions: [ScreenRegion(x: 0, y: 0, width: 10, height: 10)])
        #expect(detector.changedTiles(current, comparedTo: frame(size)) == [0])
    }

    @Test func stopsTrustingRegionsThatMissChanges() {
        let detector = TileChangeDetector()
        let size = DesktopSize(width: 640, height: 480)
        let previous = frame(size)
        let wrong = frame(size, painting: [(600, 400)], regions: [ScreenRegion(x: 0, y: 0, width: 1, height: 1)])
        for _ in 1..<TileChangeDetector.verificationInterval {
            #expect(detector.changedTiles(wrong, comparedTo: previous).isEmpty)
        }
        #expect(detector.changedTiles(wrong, comparedTo: previous) == [6 * 10 + 9], "the periodic full comparison finds it")
        #expect(!detector.usesDirtyRegions)
        #expect(detector.changedTiles(wrong, comparedTo: previous) == [6 * 10 + 9])
    }

    @Test func coalescedFramesKeepEarlierChanges() {
        let size = DesktopSize(width: 128, height: 128)
        let first = frame(size, regions: [ScreenRegion(x: 0, y: 0, width: 1, height: 1)])
        let second = frame(size, regions: [ScreenRegion(x: 100, y: 100, width: 1, height: 1)])
        #expect(second.coalescing(first).dirtyRegions?.count == 2)
        #expect(second.coalescing(frame(size)).dirtyRegions == nil, "unknown changes stay unknown")
    }

    @Test func encoderSendsOnlyDirtyTiles() throws {
        let encoder = ScreenUpdateEncoder(bitsPerPixel: 32)
        let size = DesktopSize(width: 1280, height: 720)
        _ = encoder.encode(frame(size))
        let pdus = encoder.encode(frame(size, painting: [(700, 300)], regions: [ScreenRegion(x: 690, y: 290, width: 20, height: 20)]))
        let rects = try pdus.flatMap { pdu in try FastPathUpdate.parsePdu(pdu).flatMap { try BitmapUpdate.parse($0.data).rectangles } }
        #expect(rects.count == 1)
        #expect(rects.first?.destLeft == 700 && rects.first?.destTop == 300)
    }
}
