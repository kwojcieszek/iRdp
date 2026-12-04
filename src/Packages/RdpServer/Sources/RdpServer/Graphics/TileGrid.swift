import Darwin

/// Splits a desktop into 64×64 pixel tiles, numbered row by row. The last column and row are narrower
/// when the size is not a multiple of 64 (1280×720: 20×12 tiles, 1920×1080: 30×17 tiles).
struct TileGrid: Equatable {
    static let tileSize = 64

    let size: DesktopSize
    let columns: Int
    let rows: Int

    init(size: DesktopSize) {
        self.size = size
        columns = (size.width + Self.tileSize - 1) / Self.tileSize
        rows = (size.height + Self.tileSize - 1) / Self.tileSize
    }

    var tileCount: Int { columns * rows }

    var allTiles: Set<Int> { Set(0..<tileCount) }

    /// Pixel rectangle of a tile, clipped to the desktop: (left, top, width, height).
    func frame(ofTile index: Int) -> (left: Int, top: Int, width: Int, height: Int) {
        let left = (index % columns) * Self.tileSize
        let top = (index / columns) * Self.tileSize
        return (left, top, min(Self.tileSize, size.width - left), min(Self.tileSize, size.height - top))
    }

    /// Tiles touched by any of the regions (clipped to the desktop).
    func tiles(intersecting regions: [ScreenRegion]) -> Set<Int> {
        var result = Set<Int>()
        for region in regions {
            let left = max(0, region.x), top = max(0, region.y)
            let right = min(size.width, region.x + region.width), bottom = min(size.height, region.y + region.height)
            guard right > left, bottom > top else { continue }
            for row in (top / Self.tileSize)...((bottom - 1) / Self.tileSize) {
                for column in (left / Self.tileSize)...((right - 1) / Self.tileSize) {
                    result.insert(row * columns + column)
                }
            }
        }
        return result
    }

    /// Tiles whose pixels differ between two frames of this size. With `candidates`, only those tiles are compared.
    func changedTiles(_ frame: ScreenFrame, comparedTo previous: ScreenFrame, candidates: Set<Int>? = nil, stoppingAfter limit: Int = .max) -> Set<Int> {
        var changed = Set<Int>()
        frame.pixels.withUnsafeBytes { current in
            let indices = candidates.map { $0.sorted() } ?? Array(0..<tileCount)
            for index in indices where index < tileCount {
                let tile = self.frame(ofTile: index)
                if ScreenUpdateEncoder.tileChanged(current, previous, frame: frame, left: tile.left, top: tile.top, width: tile.width, height: tile.height) {
                    changed.insert(index)
                    if changed.count >= limit { break }
                }
            }
        }
        return changed
    }

    /// Rectangles (exclusive right/bottom) covering the tiles, merging horizontal runs in each tile row.
    func rectangles(covering tiles: Set<Int>) -> [(left: Int, top: Int, right: Int, bottom: Int)] {
        var result: [(Int, Int, Int, Int)] = []
        for row in 0..<rows {
            var column = 0
            while column < columns {
                guard tiles.contains(row * columns + column) else { column += 1; continue }
                let start = column
                while column < columns, tiles.contains(row * columns + column) { column += 1 }
                let left = start * Self.tileSize
                let top = row * Self.tileSize
                result.append((left, top, min(column * Self.tileSize, size.width), min(top + Self.tileSize, size.height)))
            }
        }
        return result
    }
}
