import XCTest

/// Pixel measures on XCUITest screenshots (prompt 319's device passes): what the person would see in
/// a part of the screen, compared between two moments. Only Snappet's own screens are measured.
enum ScreenshotPixels {
    /// Mean absolute difference per colour channel (0–255) of two screenshots inside `rect` (points).
    static func meanDifference(_ a: XCUIScreenshot, _ b: XCUIScreenshot, in rect: CGRect) throws -> Double {
        let pa = try pixels(a, in: rect), pb = try pixels(b, in: rect)
        XCTAssertEqual(pa.count, pb.count)
        var sum = 0.0
        for i in 0 ..< min(pa.count, pb.count) where i % 4 != 3 { sum += abs(Double(pa[i]) - Double(pb[i])) }
        return sum / Double(max(1, min(pa.count, pb.count) / 4 * 3))
    }

    /// The RGBA bytes of `rect` (points) of a screenshot.
    static func pixels(_ shot: XCUIScreenshot, in rect: CGRect) throws -> [UInt8] {
        let image = shot.image
        let cg = try XCTUnwrap(image.cgImage)
        let s = image.scale
        let crop = CGRect(x: rect.minX * s, y: rect.minY * s, width: rect.width * s, height: rect.height * s)
            .integral.intersection(CGRect(x: 0, y: 0, width: cg.width, height: cg.height))
        let part = try XCTUnwrap(cg.cropping(to: crop))
        let w = part.width, h = part.height
        var out = [UInt8](repeating: 0, count: w * h * 4)
        let ctx = try XCTUnwrap(CGContext(data: &out, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                          space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        ctx.draw(part, in: CGRect(x: 0, y: 0, width: w, height: h))
        return out
    }
}
