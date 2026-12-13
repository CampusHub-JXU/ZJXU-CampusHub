import CoreGraphics
import Foundation
import ImageIO

/// 把 PNG / JPEG 字节解码成 [`RgbaImage`]。
///
/// - 只读尺寸（`CGImageSourceCopyPropertiesAtIndex`）时不触发像素解码：预算门必须在
///   真正解码前判定，超界直接拒绝，不扭曲缩放。
/// - 解码结果统一绘制成 RGBA8（`premultipliedLast` + `byteOrder32Big`），与 Android
///   `BitmapFactory` 的 ARGB_8888 语义等价（灰阶只读 R/G/B）。
/// - 全程内存，不落临时文件。
enum CaptchaImageDecoder {
    /// 只读像素尺寸，不解码像素数据。
    static func pixelDimensions(of data: Data) -> (width: Int, height: Int)? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else {
            return nil
        }
        guard CGImageSourceGetCount(source) > 0 else { return nil }
        guard
            let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil)
                as NSDictionary?
        else {
            return nil
        }
        guard
            let width = (properties[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue,
            let height = (properties[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue,
            width > 0,
            height > 0
        else {
            return nil
        }
        return (width, height)
    }

    /// 解码为 RGBA8 位图；尺寸超界或格式无法解码时返回 nil。
    static func decodeRgba(_ data: Data) -> RgbaImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else {
            return nil
        }
        guard CGImageSourceGetCount(source) > 0 else { return nil }
        // 解码前先按预算拦一次：超界图绝不做像素解码 / 缓冲区分配。
        guard let dimensions = pixelDimensions(of: data) else { return nil }
        let decision = OcrSizeBudget.evaluate(
            width: dimensions.width,
            height: dimensions.height
        )
        guard decision.allowed else { return nil }

        guard let cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            return nil
        }
        let width = cgImage.width
        let height = cgImage.height
        guard width > 0, height > 0 else { return nil }

        // 解码后的实际尺寸同样要过预算（EXIF 旋转 / 缩放标记等可能导致漂移）。
        let actual = OcrSizeBudget.evaluate(width: width, height: height)
        guard actual.allowed else { return nil }

        let byteCount = width * height * 4
        guard let buffer = calloc(byteCount, 1) else { return nil }
        defer { free(buffer) }

        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo =
            CGImageAlphaInfo.premultipliedLast.rawValue
            | CGBitmapInfo.byteOrder32Big.rawValue
        guard
            let context = CGContext(
                data: buffer,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: width * 4,
                space: colorSpace,
                bitmapInfo: bitmapInfo
            )
        else {
            return nil
        }
        context.interpolationQuality = .none
        context.draw(
            cgImage,
            in: CGRect(x: 0, y: 0, width: width, height: height)
        )

        let pointer = buffer.assumingMemoryBound(to: UInt8.self)
        let pixels = [UInt8](
            UnsafeBufferPointer(start: pointer, count: byteCount)
        )
        return RgbaImage(width: width, height: height, pixels: pixels)
    }
}
