import Foundation

/// 解码后的位图：RGBA 8-bit、行主序、无 padding。
struct RgbaImage {
    let width: Int
    let height: Int
    /// `width * height * 4` 字节，顺序 R,G,B,A。
    let pixels: [UInt8]
}

/// ddddocr 1.6.1 默认模型的图像预处理（纯 Swift，无 CoreGraphics 依赖 → 可自检）。
///
/// 对齐 `core/ocr_engine.py::_preprocess_image`，与 Android `DdddocrPreprocessor.kt`
/// 逐行等价：
/// 1. resize：`target_height = 64`，`target_width = max(1, W * 64 / H)`，Lanczos-3；
/// 2. 灰度：PIL `convert('L')` 的 ITU-R 601-2 luma（`299/587/114`）；
/// 3. 归一化：`float32 / 255.0`，**无 mean/std**；
/// 4. 维度：`(1, 1, 64, W')` CHW。
///
/// 偏差说明（与 Android 一致）：PIL 是「先对 RGB resize 再转 L」，本实现是「先转 L 再
/// resize」。Luma 与卷积都是线性运算，数学上等价，仅 8-bit 量化时机不同（最多 ±1 灰阶）。
///
/// 分配安全：进入本对象前必须已过 `OcrSizeBudget`；本对象在**每次分配前**用同一预算
/// 复核，拒绝时抛 `OcrSizeBudgetException`，由调用方映射为 `image_too_large`。
enum DdddocrPreprocessor {
    static let targetHeight = OcrSizeBudget.targetHeight
    private static let lanczosA = 3.0

    /// 归一化后的输入张量：`values` 长度 = `width * 64`，planar CHW（单通道）。
    struct InputTensor {
        let values: [Float]
        let width: Int
    }

    /// 把 RGBA 位图转成 `(1,1,64,W')` 的 float32 CHW 输入张量。
    static func toInputTensor(_ image: RgbaImage) throws -> InputTensor {
        let sourceWidth = image.width
        let sourceHeight = image.height

        let decision = OcrSizeBudget.evaluate(width: sourceWidth, height: sourceHeight)
        guard decision.allowed else {
            throw OcrSizeBudgetException(
                message:
                    "preprocessing rejected \(sourceWidth)x\(sourceHeight) "
                    + "(reason=\(decision.rejection?.rawValue ?? "none"), "
                    + "source=\(decision.sourcePixels)px, "
                    + "intermediate=\(decision.intermediatePixels)px)"
            )
        }
        let targetWidth = decision.targetWidth

        let grayscale = try grayscale(image)
        let horizontal = try resizeHorizontal(
            source: grayscale,
            sourceWidth: sourceWidth,
            sourceHeight: sourceHeight,
            targetWidth: targetWidth
        )
        let resized = try resizeVertical(
            source: horizontal,
            width: targetWidth,
            sourceHeight: sourceHeight,
            targetHeight: targetHeight
        )

        let tensorPixels = Int64(targetWidth) * Int64(targetHeight)
        guard tensorPixels <= OcrSizeBudget.maxTensorPixels else {
            throw OcrSizeBudgetException(
                message: "tensor \(tensorPixels) pixels exceeds \(OcrSizeBudget.maxTensorPixels)"
            )
        }
        var values = [Float](repeating: 0, count: Int(tensorPixels))
        for index in values.indices {
            values[index] = Float(resized[index]) / 255.0
        }
        return InputTensor(values: values, width: targetWidth)
    }

    /// RGBA → 8-bit luma（PIL `convert('L')` 的 ITU-R 601-2 系数）。
    private static func grayscale(_ image: RgbaImage) throws -> [Int] {
        let width = image.width
        let height = image.height
        let pixelCount = Int64(width) * Int64(height)
        guard pixelCount <= OcrSizeBudget.maxSourcePixels else {
            throw OcrSizeBudgetException(
                message: "source \(pixelCount) pixels exceeds \(OcrSizeBudget.maxSourcePixels)"
            )
        }
        guard image.pixels.count >= Int(pixelCount) * 4 else {
            throw OcrSizeBudgetException(message: "pixel buffer shorter than \(pixelCount) pixels")
        }
        let count = Int(pixelCount)
        var out = [Int](repeating: 0, count: count)
        for index in 0..<count {
            let base = index * 4
            let red = Int(image.pixels[base])
            let green = Int(image.pixels[base + 1])
            let blue = Int(image.pixels[base + 2])
            let luma = (Double(red * 299 + green * 587 + blue * 114) / 1000.0).rounded()
            out[index] = min(max(Int(luma), 0), 255)
        }
        return out
    }

    private static func resizeHorizontal(
        source: [Int],
        sourceWidth: Int,
        sourceHeight: Int,
        targetWidth: Int
    ) throws -> [Int] {
        if targetWidth == sourceWidth { return source }
        let intermediatePixels = Int64(targetWidth) * Int64(sourceHeight)
        guard intermediatePixels <= OcrSizeBudget.maxIntermediatePixels else {
            throw OcrSizeBudgetException(
                message:
                    "intermediate \(intermediatePixels) pixels exceeds "
                    + "\(OcrSizeBudget.maxIntermediatePixels)"
            )
        }
        var out = [Int](repeating: 0, count: Int(intermediatePixels))
        let scale = Double(sourceWidth) / Double(targetWidth)
        let filterScale = scale < 1.0 ? 1.0 : scale
        let support = lanczosA * filterScale
        for y in 0..<sourceHeight {
            let sourceRow = y * sourceWidth
            let targetRow = y * targetWidth
            for x in 0..<targetWidth {
                let center = (Double(x) + 0.5) * scale - 0.5
                let left = Int((center - support).rounded(.up))
                let right = Int((center + support).rounded(.down))
                var sum = 0.0
                var weightSum = 0.0
                var i = left
                while i <= right {
                    let weight = lanczos(Double(i) - center, filterScale: filterScale)
                    if weight != 0.0 {
                        let clamped = min(max(i, 0), sourceWidth - 1)
                        sum += Double(source[sourceRow + clamped]) * weight
                        weightSum += weight
                    }
                    i += 1
                }
                out[targetRow + x] =
                    weightSum != 0.0
                    ? min(max(Int((sum / weightSum).rounded()), 0), 255)
                    : 0
            }
        }
        return out
    }

    private static func resizeVertical(
        source: [Int],
        width: Int,
        sourceHeight: Int,
        targetHeight: Int
    ) throws -> [Int] {
        if targetHeight == sourceHeight { return source }
        let outputPixels = Int64(width) * Int64(targetHeight)
        guard outputPixels <= OcrSizeBudget.maxTensorPixels else {
            throw OcrSizeBudgetException(
                message: "output \(outputPixels) pixels exceeds \(OcrSizeBudget.maxTensorPixels)"
            )
        }
        var out = [Int](repeating: 0, count: Int(outputPixels))
        let scale = Double(sourceHeight) / Double(targetHeight)
        let filterScale = scale < 1.0 ? 1.0 : scale
        let support = lanczosA * filterScale
        for x in 0..<width {
            for y in 0..<targetHeight {
                let center = (Double(y) + 0.5) * scale - 0.5
                let top = Int((center - support).rounded(.up))
                let bottom = Int((center + support).rounded(.down))
                var sum = 0.0
                var weightSum = 0.0
                var j = top
                while j <= bottom {
                    let weight = lanczos(Double(j) - center, filterScale: filterScale)
                    if weight != 0.0 {
                        let clamped = min(max(j, 0), sourceHeight - 1)
                        sum += Double(source[clamped * width + x]) * weight
                        weightSum += weight
                    }
                    j += 1
                }
                out[y * width + x] =
                    weightSum != 0.0
                    ? min(max(Int((sum / weightSum).rounded()), 0), 255)
                    : 0
            }
        }
        return out
    }

    /// PIL `Image.LANCZOS` 核：`sinc(x) * sinc(x/3)`，半径 3。
    private static func lanczos(_ x: Double, filterScale: Double) -> Double {
        let scaled = x / filterScale
        if scaled == 0.0 { return 1.0 }
        let absolute = abs(scaled)
        if absolute >= lanczosA { return 0.0 }
        let pix = Double.pi * scaled
        let pixDivided = pix / lanczosA
        return (sin(pix) / pix) * (sin(pixDivided) / pixDivided)
    }
}
