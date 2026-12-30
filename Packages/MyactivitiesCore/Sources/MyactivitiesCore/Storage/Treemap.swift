import CoreGraphics

/// Découpe un rectangle en blocs de surface proportionnelle aux valeurs, aussi proches du carré que possible.
public enum Treemap {
    /// `values` va du plus grand au plus petit. Un bloc par valeur, dans le même ordre.
    public static func layout(_ values: [Double], in area: CGRect) -> [CGRect] {
        let total = values.reduce(0) { $0 + max($1, 0) }
        guard total > 0, area.width > 0, area.height > 0 else { return values.map { _ in CGRect(origin: area.origin, size: .zero) } }
        let scale = Double(area.width * area.height) / total, surfaces = values.map { max($0, 0) * scale }
        var blocks: [CGRect] = [], free = area, first = 0
        while first < surfaces.count {
            let side = Double(min(free.width, free.height))
            // Une bande grandit tant que ses blocs s'approchent du carré.
            var last = first, sum = surfaces[first], shape = worst(sum, surfaces[first], surfaces[first], side)
            while last + 1 < surfaces.count {
                let next = sum + surfaces[last + 1], candidate = worst(next, surfaces[first], surfaces[last + 1], side)
                if candidate > shape { break }
                last += 1; sum = next; shape = candidate
            }
            let thickness = side > 0 ? sum / side : 0, vertical = free.width >= free.height
            var offset = 0.0
            for surface in surfaces[first...last] {
                let length = thickness > 0 ? surface / thickness : 0
                blocks.append(vertical ? CGRect(x: free.minX, y: free.minY + offset, width: thickness, height: length) : CGRect(x: free.minX + offset, y: free.minY, width: length, height: thickness))
                offset += length
            }
            free = vertical ? CGRect(x: free.minX + thickness, y: free.minY, width: max(free.width - thickness, 0), height: free.height) : CGRect(x: free.minX, y: free.minY + thickness, width: free.width, height: max(free.height - thickness, 0))
            first = last + 1
        }
        return blocks
    }

    /// Rapport entre les côtés du bloc le plus allongé d'une bande.
    private static func worst(_ sum: Double, _ largest: Double, _ smallest: Double, _ side: Double) -> Double {
        guard sum > 0, smallest > 0 else { return .infinity }
        let thickness = sum / side
        return max(largest / (thickness * thickness), thickness * thickness / smallest)
    }
}
