import CairnCore
import MapKit

/// Paints the offline mountain map. MapKit asks for tiles, and each one is drawn on the phone from its own data.
final class TopoOverlay: MKTileOverlay {
    let look: MapLook
    let night: Bool
    private let composer: MapComposer
    private static let queue = DispatchQueue(label: "cairn.tiles", qos: .userInitiated, attributes: .concurrent)
    private static let slots = DispatchSemaphore(value: 3)

    init(composer: MapComposer, look: MapLook, night: Bool) {
        self.composer = composer
        self.look = look
        self.night = night
        super.init(urlTemplate: nil)
        canReplaceMapContent = true
        tileSize = CGSize(width: MapScene.size, height: MapScene.size)
        minimumZ = 5
        maximumZ = 18
    }

    override func loadTile(at p: MKTileOverlayPath, result: @escaping (Data?, Error?) -> Void) {
        let (composer, look, night) = (composer, look, night)
        Self.queue.async {
            Self.slots.wait()
            defer { Self.slots.signal() }
            let scene = composer.scene(z: p.z, x: p.x, y: p.y, look: look, night: night)
            result(TilePainter.image(scene, scale: p.contentScaleFactor).pngData(), nil)
        }
    }
}

enum TilePainter {
    static func image(_ scene: MapScene, scale: CGFloat) -> UIImage {
        let f = UIGraphicsImageRendererFormat()
        f.scale = scale
        f.opaque = true
        return UIGraphicsImageRenderer(size: CGSize(width: MapScene.size, height: MapScene.size), format: f).image { r in paint(scene, r.cgContext) }
    }

    static func paint(_ scene: MapScene, _ c: CGContext) {
        let all = CGRect(x: 0, y: 0, width: MapScene.size, height: MapScene.size)
        c.setFillColor(color(scene.background))
        c.fill(all)
        c.setLineJoin(.round)
        for op in scene.ops {
            switch op {
            case let .fill(parts, ink):
                c.addPath(path(parts, close: true))
                c.setFillColor(color(ink))
                c.fillPath(using: .evenOdd)
            case let .stroke(parts, width, ink, dash):
                c.addPath(path(parts, close: false))
                c.setStrokeColor(color(ink))
                c.setLineWidth(width)
                c.setLineCap(dash.isEmpty ? .round : .butt)
                c.setLineDash(phase: 0, lengths: dash.map { CGFloat($0) })
                c.strokePath()
            case let .shade(values, side, dark, light, strength):
                if let i = shade(values, side, dark, light, strength) {
                    c.interpolationQuality = .high
                    UIImage(cgImage: i).draw(in: all)
                }
            case let .text(s, at, size, ink, halo, angle, bold):
                let font = UIFont.systemFont(ofSize: size, weight: bold ? .semibold : .medium)
                let front = NSAttributedString(string: s, attributes: [.font: font, .foregroundColor: UIColor(cgColor: color(ink))])
                let back = NSAttributedString(string: s, attributes: [.font: font, .strokeColor: UIColor(cgColor: color(halo)), .strokeWidth: 28])
                let b = front.size()
                c.saveGState()
                c.translateBy(x: at.x, y: at.y)
                c.rotate(by: angle * .pi / 180)
                let o = CGPoint(x: -b.width / 2, y: -b.height / 2)
                back.draw(at: o)
                front.draw(at: o)
                c.restoreGState()
            case let .dot(at, radius, ink, ring):
                let r = CGRect(x: at.x - radius, y: at.y - radius, width: radius * 2, height: radius * 2)
                c.setLineDash(phase: 0, lengths: [])
                c.setFillColor(color(ink))
                c.setStrokeColor(color(ring))
                c.setLineWidth(1)
                c.fillEllipse(in: r)
                c.strokeEllipse(in: r)
            case let .letter(s, at, ink, back):
                c.setFillColor(color(back))
                c.addPath(CGPath(roundedRect: CGRect(x: at.x - 6.5, y: at.y - 6.5, width: 13, height: 13), cornerWidth: 3, cornerHeight: 3, transform: nil))
                c.fillPath()
                let t = NSAttributedString(string: s, attributes: [.font: UIFont.systemFont(ofSize: 10, weight: .bold), .foregroundColor: UIColor(cgColor: color(ink))])
                let b = t.size()
                t.draw(at: CGPoint(x: at.x - b.width / 2, y: at.y - b.height / 2))
            }
        }
    }

    private static func color(_ i: Ink) -> CGColor { UIColor(hex: i.rgb, alpha: i.alpha).cgColor }

    private static func path(_ parts: [[MapScene.P]], close: Bool) -> CGPath {
        let p = CGMutablePath()
        for part in parts where part.count > 1 {
            p.addLines(between: part.map { CGPoint(x: $0.x, y: $0.y) })
            if close { p.closeSubpath() }
        }
        return p
    }

    private static func shade(_ v: [Float], _ side: Int, _ dark: Ink, _ light: Ink, _ strength: Double) -> CGImage? {
        var px = [UInt8](repeating: 0, count: side * side * 4)
        for (k, s) in v.enumerated() {
            let i = s < 0 ? dark : light, a = min(1, Double(abs(s)) * strength)
            px[k * 4] = UInt8(Double(i.rgb >> 16 & 255) * a)
            px[k * 4 + 1] = UInt8(Double(i.rgb >> 8 & 255) * a)
            px[k * 4 + 2] = UInt8(Double(i.rgb & 255) * a)
            px[k * 4 + 3] = UInt8(255 * a)
        }
        guard let d = CGDataProvider(data: Data(px) as CFData) else { return nil }
        return CGImage(width: side, height: side, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: side * 4, space: CGColorSpaceCreateDeviceRGB(),
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue), provider: d, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }
}
