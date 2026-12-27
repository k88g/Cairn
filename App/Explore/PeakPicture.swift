import CairnCore
import SwiftUI

/// The checked photo of a summit. Without one, the summit's own terrain is drawn and labelled as a map, never passed off as a photo.
struct PeakPicture: View {
    let peak: Peak
    let contents: Library.Contents
    var small = false
    @State private var relief: UIImage?
    @State private var photo: UIImage?
    @Environment(\.colorScheme) private var scheme

    private var record: Library.Photo? { contents.photos[peak.id]?.first }

    var body: some View {
        // The empty frame sets the size, so a wide photo cannot push the layout about.
        Color.panel
            .overlay {
                if let p = photo ?? relief { Image(uiImage: p).resizable().scaledToFill() }
            }
            .clipped()
            .overlay(alignment: .bottomLeading) {
                if record == nil, !small {
                    Text("No checked photo yet. This is a map of the summit.")
                        .font(.footnote).foregroundStyle(Color.ink)
                        .padding(.horizontal, Gap.small).padding(.vertical, Gap.hair)
                        .background(Color.paper, in: RoundedRectangle(cornerRadius: 6)).padding(Gap.medium)
                }
            }
            .task(id: scheme) { await load() }
            .accessibilityLabel(record == nil ? "Map of \(peak.name)" : "Photo of \(peak.name)")
    }

    private func load() async {
        if let u = record?.url {
            let side: CGFloat = small ? 260 : 1200
            photo = await Task.detached { UIImage(contentsOfFile: u.path)?.preparingThumbnail(fitting: side) }.value
            if photo != nil { return }
        }
        let (c, at, night) = (contents.tiles, peak.coordinate, scheme == .dark)
        relief = await Task.detached { SummitMap.draw(c, at, night: night) }.value
    }
}

private extension UIImage {
    func preparingThumbnail(fitting side: CGFloat) -> UIImage? {
        let k = min(1, side / max(size.width, size.height))
        return preparingThumbnail(of: CGSize(width: size.width * k, height: size.height * k))
    }
}

enum SummitMap {
    /// Four tiles joined and cropped so the summit is in the middle.
    static func draw(_ c: TileStore, _ at: Coordinate, night: Bool) -> UIImage {
        let z = 14, n = Double(1 << z), s = sin(at.lat * .pi / 180), t = MapScene.size
        let x = (at.lon + 180) / 360 * n - 0.5, y = (0.5 - log((1 + s) / (1 - s)) / (4 * .pi)) * n - 0.5
        let f = UIGraphicsImageRendererFormat()
        f.scale = 2
        return UIGraphicsImageRenderer(size: CGSize(width: t, height: t), format: f).image { r in
            for i in 0...1 {
                for j in 0...1 {
                    let tx = Int(x.rounded(.down)) + i, ty = Int(y.rounded(.down)) + j
                    c.picture(TileKey(z: z, x: tx, y: ty), look: .topo, night: night, scale: 3).flatMap(UIImage.init(data:))?
                        .draw(in: CGRect(x: (Double(tx) - x) * t, y: (Double(ty) - y) * t, width: t, height: t))
                }
            }
            let g = r.cgContext, m = t / 2
            g.setStrokeColor(UIColor(hex: night ? 0xFF8557 : 0xC7401B).cgColor)
            g.setLineWidth(2)
            g.strokeEllipse(in: CGRect(x: m - 6, y: m - 6, width: 12, height: 12))
        }
    }
}
