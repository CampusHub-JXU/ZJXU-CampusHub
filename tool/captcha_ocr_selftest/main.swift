// 验证码 OCR 纯 Swift 内核的自检入口（macOS `swiftc` 直接编译运行，不依赖 Flutter / ORT）：
//
//   swiftc -O \
//     packages/campus_captcha_ocr/ios/campus_captcha_ocr/Sources/campus_captcha_ocr/OcrSizeBudget.swift \
//     packages/campus_captcha_ocr/ios/campus_captcha_ocr/Sources/campus_captcha_ocr/CtcDecoder.swift \
//     packages/campus_captcha_ocr/ios/campus_captcha_ocr/Sources/campus_captcha_ocr/DdddocrPreprocessor.swift \
//     tool/captcha_ocr_selftest/main.swift -o captcha_ocr_selftest && ./captcha_ocr_selftest
//
// 固定向量与 Android `CtcDecoderTest.kt` / `OcrSizeBudgetTest.kt` 一一对应：
// 双平台解码与预处理必须给同一答案。CI 见 `.github/workflows/ios-darwin-checks.yml`。
import Foundation

var failures: [String] = []
var checks = 0

func expect(_ condition: Bool, _ label: String) {
    checks += 1
    if !condition {
        failures.append(label)
    }
}

func expectEqual<T: Equatable>(_ actual: T, _ expected: T, _ label: String) {
    checks += 1
    if actual != expected {
        failures.append("\(label): expected \(expected), got \(actual)")
    }
}

func expectClose(_ actual: Double, _ expected: Double, _ label: String, tolerance: Double = 1e-9) {
    checks += 1
    if abs(actual - expected) > tolerance {
        failures.append("\(label): expected \(expected), got \(actual)")
    }
}

// MARK: - CtcDecoder（对应 CtcDecoderTest.kt）

// 索引：0=blank, 1='A', 2='b', 3='2', 4='掀', 5='-', 6='Z'
let charset: [Character] = ["\u{0}", "A", "b", "2", "掀", "-", "Z"]

func frame(_ at: Int, classes: Int = 7) -> [Float] {
    var row = [Float](repeating: 0, count: classes)
    row[at] = 1.0
    return row
}

expectEqual(
    CtcDecoder.argmaxPerFrame([[0.1, 0.9, 0.2], [0.8, 0.1, 0.3]]),
    [1, 0],
    "argmaxPerFrame picks highest per frame"
)
expectEqual(
    CtcDecoder.collapse([1, 1, 0, 1, 4, 4, 5]),
    [1, 1, 4, 5],
    "collapse drops consecutive duplicates and blank"
)
expectEqual(
    CtcDecoder.collapse([1, 0, 1]),
    [1, 1],
    "collapse keeps non-consecutive repeats across blank"
)
expectEqual(CtcDecoder.collapse([0, 0, 3, 0, 0]), [3], "collapse drops blank frames")
expectEqual(
    CtcDecoder.mapAsciiAlnum([1, 4, 5, 6], charset: charset),
    "AZ",
    "mapAsciiAlnum deletes non-alnum and shortens output"
)
expectEqual(
    CtcDecoder.mapAsciiAlnum([1, 2, 3], charset: charset),
    "Ab2",
    "mapAsciiAlnum keeps case"
)
expectEqual(
    CtcDecoder.mapAsciiAlnum([0, 1, 99, -1], charset: charset),
    "A",
    "mapAsciiAlnum ignores blank and out-of-range indices"
)
expectEqual(
    CtcDecoder.decode(
        [frame(0), frame(1), frame(1), frame(4), frame(5), frame(2), frame(6), frame(6)],
        charset: charset
    ),
    "AbZ",
    "decode end-to-end fixed vector"
)
expectEqual(
    CtcDecoder.decode([frame(1), frame(2), frame(3), frame(6), frame(4)], charset: charset),
    "Ab2Z",
    "decode does not gate length natively"
)
expectEqual(
    CtcDecoder.decode([frame(0), frame(0), frame(0)], charset: charset),
    "",
    "decode all-blank yields empty string"
)
expectClose(
    CtcDecoder.meanMaxSoftmax([[Float](repeating: 0, count: 7), [Float](repeating: 0, count: 7)]),
    1.0 / 7.0,
    "meanMaxSoftmax uniform rows"
)
let expectedConfidence =
    (1.0 / (1.0 + Double(7 - 1) * exp(-1.0)) + 1.0 / 7.0) / 2.0
expectClose(
    CtcDecoder.meanMaxSoftmax([frame(1), [Float](repeating: 0, count: 7)]),
    expectedConfidence,
    "meanMaxSoftmax includes blank frames"
)
expectEqual(CtcDecoder.meanMaxSoftmax([]), 0.0, "meanMaxSoftmax empty logits")

// MARK: - OcrSizeBudget（对应 OcrSizeBudgetTest.kt）

let allowedEdge = OcrSizeBudget.evaluate(width: 1, height: 2_000_000)
expect(allowedEdge.allowed, "budget allows 1x2000000")
expectEqual(allowedEdge.targetWidth, 1, "budget targetWidth for 1x2000000")

let normal = OcrSizeBudget.evaluate(width: 200, height: 60)
expect(normal.allowed, "budget allows 200x60")
expectEqual(normal.targetWidth, 213, "budget targetWidth for 200x60")

let zero = OcrSizeBudget.evaluate(width: 0, height: 10)
expect(!zero.allowed, "budget rejects zero width")
expectEqual(
    zero.rejection?.rawValue,
    "NON_POSITIVE_DIMENSIONS",
    "budget zero-width rejection"
)

let huge = OcrSizeBudget.evaluate(width: 2_000, height: 2_000)
expect(!huge.allowed, "budget rejects 2000x2000")
expectEqual(huge.rejection?.rawValue, "SOURCE_PIXELS", "budget source-pixels rejection")

let wide = OcrSizeBudget.evaluate(width: 20_000, height: 100)
expect(!wide.allowed, "budget rejects 20000x100")
expectEqual(wide.rejection?.rawValue, "NORMALIZED_WIDTH", "budget normalized-width rejection")
expect(
    OcrSizeBudget.exceedsIntermediateBudget(targetWidth: 1_025, sourceHeight: 2_000),
    "budget intermediate rule arithmetic"
)

// MARK: - DdddocrPreprocessor

func solidRgba(width: Int, height: Int, red: UInt8, green: UInt8, blue: UInt8) -> RgbaImage {
    var pixels = [UInt8](repeating: 0, count: width * height * 4)
    for index in 0..<(width * height) {
        pixels[index * 4] = red
        pixels[index * 4 + 1] = green
        pixels[index * 4 + 2] = blue
        pixels[index * 4 + 3] = 255
    }
    return RgbaImage(width: width, height: height, pixels: pixels)
}

let white = try DdddocrPreprocessor.toInputTensor(solidRgba(width: 200, height: 60, red: 255, green: 255, blue: 255))
expectEqual(white.width, 213, "preprocessor keeps W' = max(1, W*64/H)")
expectEqual(white.values.count, 213 * 64, "preprocessor tensor is 64 rows x W'")
expect(white.values.allSatisfy { abs($0 - 1.0) < 1e-6 }, "preprocessor normalises white to 1.0")

let red = try DdddocrPreprocessor.toInputTensor(solidRgba(width: 1, height: 1, red: 255, green: 0, blue: 0))
expectEqual(red.width, 64, "preprocessor upscales 1x1 to width 64")
expectEqual(red.values.count, 64 * 64, "preprocessor 1x1 tensor size")
let redLuma = (Double(255 * 299) / 1000.0).rounded() / 255.0
expect(
    red.values.allSatisfy { abs(Double($0) - redLuma) < 1e-6 },
    "preprocessor ITU-R 601-2 luma for pure red"
)

var oversizedRejected = false
do {
    _ = try DdddocrPreprocessor.toInputTensor(
        solidRgba(width: 2_000, height: 2_000, red: 0, green: 0, blue: 0)
    )
} catch is OcrSizeBudgetException {
    oversizedRejected = true
} catch {
    failures.append("preprocessor oversized input threw \(error)")
}
expect(oversizedRejected, "preprocessor rejects oversized input before allocation")

// MARK: - 结果

if failures.isEmpty {
    print("captcha_ocr_selftest: OK (\(checks) checks)")
    exit(0)
}
for failure in failures {
    print("FAIL: \(failure)")
}
print("captcha_ocr_selftest: \(failures.count) of \(checks) checks failed")
exit(1)
