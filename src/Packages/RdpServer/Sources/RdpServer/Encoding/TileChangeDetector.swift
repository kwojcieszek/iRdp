import os

/// Finds the 64×64 tiles that changed between two frames. The tile grid follows the size of the current frame.
/// Dirty regions from the capture source limit which tiles are compared; every `verificationInterval` frames
/// the whole frame is compared instead, and if the regions missed a change they are no longer trusted.
final class TileChangeDetector {
    private static let logger = Logger(subsystem: "com.irdp", category: "capture")
    static let verificationInterval = 30

    private(set) var grid = TileGrid(size: DesktopSize(width: 0, height: 0))
    private(set) var usesDirtyRegions = true
    private var framesSinceVerification = 0

    /// The grid for a frame size, rebuilt when the size changes.
    func grid(for size: DesktopSize) -> TileGrid {
        if grid.size != size { grid = TileGrid(size: size) }
        return grid
    }

    func changedTiles(_ frame: ScreenFrame, comparedTo previous: ScreenFrame, stoppingAfter limit: Int = .max) -> Set<Int> {
        let grid = grid(for: frame.size)
        guard usesDirtyRegions, let regions = frame.dirtyRegions else {
            return grid.changedTiles(frame, comparedTo: previous, stoppingAfter: limit)
        }
        let candidates = grid.tiles(intersecting: regions)
        framesSinceVerification += 1
        guard framesSinceVerification >= Self.verificationInterval else {
            return grid.changedTiles(frame, comparedTo: previous, candidates: candidates, stoppingAfter: limit)
        }
        framesSinceVerification = 0
        let changed = grid.changedTiles(frame, comparedTo: previous)
        if !changed.isSubset(of: candidates) {
            usesDirtyRegions = false
            Self.logger.warning("capture dirty regions missed \(changed.subtracting(candidates).count) changed tiles; comparing whole frames from now on")
        }
        return changed
    }
}
