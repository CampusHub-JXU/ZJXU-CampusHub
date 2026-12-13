import Foundation

/// 尺寸预算拒绝原因（与 Android `OcrSizeBudget.Rejection` 一一对应）。
enum OcrSizeBudgetRejection: String {
    case nonPositiveDimensions = "NON_POSITIVE_DIMENSIONS"
    case sourcePixels = "SOURCE_PIXELS"
    case normalizedWidth = "NORMALIZED_WIDTH"
    case intermediatePixels = "INTERMEDIATE_PIXELS"
}

/// 一次预算判定结果。
///
/// `allowed == false` 时 `targetWidth == 0` 且 `rejection` 非空。
struct OcrSizeBudgetResult {
    let allowed: Bool
    let targetWidth: Int
    let sourcePixels: Int64
    let intermediatePixels: Int64
    let rejection: OcrSizeBudgetRejection?
}

/// 预处理拒绝（预算复核未通过）。调用方必须映射为通道错误 `image_too_large`。
struct OcrSizeBudgetException: Error, CustomStringConvertible {
    let message: String
    var description: String { message }
}

/// 尺寸预算（纯 Swift，无 UIKit/CoreGraphics 依赖 → 可在 macOS 上用 `swiftc` 自检）。
///
/// 目的：在图像解码与预处理分配**之前**判定一张验证码图是否在处理预算内，
/// 避免「通过像素门但宽高比极端」的图把归一化宽度 / 中间缓冲 / 输出张量放大到 OOM。
///
/// 规则与 Android 实现逐条一致（顺序即判定优先级，全部先用 Int64 计算）：
/// 1. 宽高必须为正；
/// 2. 源像素 `W * H <= maxSourcePixels`；
/// 3. 归一化宽度 `W' = max(1, W * 64 / H) <= maxNormalizedWidth`；超界**直接拒绝**，
///    不做扭曲缩放（4/6 位校园验证码远低于此值）；
/// 4. 横向中间缓冲 `W' * H <= maxIntermediatePixels`（防御性复核）。
enum OcrSizeBudget {
    /// ddddocr 归一化目标高度。
    static let targetHeight = 64

    /// 源图像素上界（与 Android `MAX_SOURCE_PIXELS` 一致）。
    static let maxSourcePixels: Int64 = 2_000_000

    /// 归一化宽度 `W'` 上界；超过即拒绝，不缩放。
    static let maxNormalizedWidth: Int64 = 1024

    /// 横向 resize 中间缓冲像素上界。
    static let maxIntermediatePixels: Int64 = 2_000_000

    /// 最终 `(1,1,64,W')` 张量元素数上界。
    static let maxTensorPixels: Int64 = 1024 * 64

    /// `W * H`（Int64，不溢出）。
    static func sourcePixels(width: Int, height: Int) -> Int64 {
        Int64(width) * Int64(height)
    }

    /// `max(1, W * 64 / H)`；调用方须先确认宽高为正。
    static func normalizedWidth(width: Int, height: Int) -> Int64 {
        let scaled = Int64(width) * Int64(targetHeight) / Int64(height)
        return scaled < 1 ? 1 : scaled
    }

    /// 规则 4 的算术本体：`W' * H > maxIntermediatePixels`。
    static func exceedsIntermediateBudget(targetWidth: Int, sourceHeight: Int) -> Bool {
        Int64(targetWidth) * Int64(sourceHeight) > maxIntermediatePixels
    }

    static func evaluate(width: Int, height: Int) -> OcrSizeBudgetResult {
        guard width > 0, height > 0 else {
            return OcrSizeBudgetResult(
                allowed: false,
                targetWidth: 0,
                sourcePixels: 0,
                intermediatePixels: 0,
                rejection: .nonPositiveDimensions
            )
        }
        let pixels = sourcePixels(width: width, height: height)
        if pixels > maxSourcePixels {
            return OcrSizeBudgetResult(
                allowed: false,
                targetWidth: 0,
                sourcePixels: pixels,
                intermediatePixels: 0,
                rejection: .sourcePixels
            )
        }
        let targetWidth = normalizedWidth(width: width, height: height)
        if targetWidth > maxNormalizedWidth {
            return OcrSizeBudgetResult(
                allowed: false,
                targetWidth: 0,
                sourcePixels: pixels,
                intermediatePixels: 0,
                rejection: .normalizedWidth
            )
        }
        let intermediate = targetWidth * Int64(height)
        if exceedsIntermediateBudget(targetWidth: Int(targetWidth), sourceHeight: height) {
            return OcrSizeBudgetResult(
                allowed: false,
                targetWidth: 0,
                sourcePixels: pixels,
                intermediatePixels: intermediate,
                rejection: .intermediatePixels
            )
        }
        return OcrSizeBudgetResult(
            allowed: true,
            targetWidth: Int(targetWidth),
            sourcePixels: pixels,
            intermediatePixels: intermediate,
            rejection: nil
        )
    }
}
