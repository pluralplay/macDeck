import AppKit

/// Converts a picture into the device's boot-logo bitmap.
enum BootLogo {
    private static let colorSpace = CGColorSpaceCreateDeviceRGB()

    /// The picture aspect-filled onto the landscape logo canvas (what the user sees).
    static func canvas(from image: CGImage, model: DeviceModel) -> CGImage {
        let w = model.logoWidth, h = model.logoHeight
        let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: colorSpace,
                            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        ctx.setFillColor(CGColor(gray: 0, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        let k = max(CGFloat(w) / CGFloat(image.width), CGFloat(h) / CGFloat(image.height))
        let dw = CGFloat(image.width) * k, dh = CGFloat(image.height) * k
        ctx.interpolationQuality = .high
        ctx.draw(image, in: CGRect(x: (CGFloat(w) - dw) / 2, y: (CGFloat(h) - dh) / 2, width: dw, height: dh))
        return ctx.makeImage()!
    }

    /// Raw BGR888 rows, top to bottom, after the model's rotation.
    static func bitmap(from image: CGImage, model: DeviceModel) -> Data {
        let src = canvas(from: image, model: model)
        let quarter = ((model.rotationDegrees / 90) % 4 + 4) % 4
        let (ow, oh) = quarter % 2 == 0 ? (src.width, src.height) : (src.height, src.width)
        var rgba = [UInt8](repeating: 0, count: ow * oh * 4)
        rgba.withUnsafeMutableBytes { buf in
            let ctx = CGContext(data: buf.baseAddress, width: ow, height: oh, bitsPerComponent: 8, bytesPerRow: ow * 4,
                                space: colorSpace, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
            ctx.translateBy(x: CGFloat(ow) / 2, y: CGFloat(oh) / 2)
            ctx.rotate(by: -CGFloat(quarter) * .pi / 2)
            ctx.draw(src, in: CGRect(x: -CGFloat(src.width) / 2, y: -CGFloat(src.height) / 2,
                                     width: CGFloat(src.width), height: CGFloat(src.height)))
        }
        // CGContext memory starts at the top row; convert RGBX → BGR.
        var out = Data(count: ow * oh * 3)
        out.withUnsafeMutableBytes { (dst: UnsafeMutableRawBufferPointer) in
            var j = 0
            for i in stride(from: 0, to: rgba.count, by: 4) {
                dst[j] = rgba[i + 2]; dst[j + 1] = rgba[i + 1]; dst[j + 2] = rgba[i]
                j += 3
            }
        }
        return out
    }
}
