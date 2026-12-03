import CoreImage.CIFilterBuiltins
import SwiftUI

struct ShareCardView: View {
    let count: Int
    let date: Date
    let qr: UIImage?

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            Text(L.text("app.title")).font(.headline).foregroundStyle(Theme.redInk)
            Image("FilmJoin").resizable().scaledToFit().frame(maxWidth: 300).frame(maxWidth: .infinity)
            Text(L.format("milestone.title", count)).font(.system(size: 38, weight: .heavy, design: .rounded))
                .foregroundStyle(Theme.ink).lineLimit(3).minimumScaleFactor(0.65)
            HStack {
                VStack(alignment: .leading, spacing: 5) {
                    Text(date.formatted(date: .abbreviated, time: .omitted))
                    Text(L.text("milestone.tag"))
                }.font(.footnote.weight(.medium)).foregroundStyle(Theme.muted)
                Spacer()
                if let qr { Image(uiImage: qr).interpolation(.none).resizable().frame(width: 64, height: 64).padding(5).background(.white) }
            }
        }
        .padding(24).frame(width: 360)
        .background(Theme.paper)
        .overlay(alignment: .top) {
            Rectangle().fill(LinearGradient(colors: [Theme.accent, Theme.yellow], startPoint: .leading, endPoint: .trailing))
                .frame(height: 5)
        }
    }

    @MainActor static func image(count: Int) -> UIImage? {
        let renderer = ImageRenderer(content: ShareCardView(count: count, date: Date(), qr: qrCode()))
        renderer.scale = 3
        return renderer.uiImage
    }

    private static func qrCode() -> UIImage? {
        guard let link = Launch.storeURL else { return nil }
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(link.absoluteString.utf8)
        guard let image = filter.outputImage, let cg = CIContext().createCGImage(image, from: image.extent) else { return nil }
        return UIImage(cgImage: cg)
    }
}
