import Foundation

/// ddddocr 1.6.1 的 CTC 解码（纯 Swift，不引用 UIKit / CoreGraphics → 可在 macOS 上
/// 用 `swiftc` 自检，固定向量见 `tool/captcha_ocr_selftest`）。
///
/// 行为与 Android `CtcDecoder.kt` / `ddddocr/core/ocr_engine.py` 一致：
/// 1. 每帧在类别轴 argmax；
/// 2. 折叠连续相同的索引；
/// 3. 丢弃 blank（约定为索引 0，对应空字符）；
/// 4. 用字符集映射为字符，并做 **ASCII 字母数字后置过滤** —— 不在集合内的字符
///    **直接删除**，绝不重排 / 纠正（它只会让结果变短，不会把误识字符改成合法字符）。
enum CtcDecoder {
    /// blank 的类别索引，与 ddddocr 的 `charset[0] == ""` 约定一致。
    static let blankIndex = 0

    /// 每帧 argmax；返回长度 T 的原始索引序列（不折叠、不去 blank）。
    static func argmaxPerFrame(_ logits: [[Float]]) -> [Int] {
        var out = [Int](repeating: 0, count: logits.count)
        for (t, row) in logits.enumerated() {
            var bestIndex = 0
            var bestValue = -Float.infinity
            for (c, value) in row.enumerated() where value > bestValue {
                bestValue = value
                bestIndex = c
            }
            out[t] = bestIndex
        }
        return out
    }

    /// CTC 折叠：跳过连续重复索引与 blank。
    static func collapse(_ indices: [Int], blankIndex: Int = CtcDecoder.blankIndex) -> [Int] {
        var out: [Int] = []
        out.reserveCapacity(indices.count)
        var previous = -1
        for index in indices {
            if index != previous && index != blankIndex {
                out.append(index)
            }
            previous = index
        }
        return out
    }

    /// 字符集映射 + ASCII 字母数字后置过滤；越界 / blank 索引丢弃。
    static func mapAsciiAlnum(_ indices: [Int], charset: [Character]) -> String {
        var out = ""
        out.reserveCapacity(indices.count)
        for index in indices {
            guard index > 0, index < charset.count else { continue }
            let character = charset[index]
            if isAsciiAlnum(character) {
                out.append(character)
            }
        }
        return out
    }

    static func isAsciiAlnum(_ character: Character) -> Bool {
        guard let scalar = character.unicodeScalars.first,
            character.unicodeScalars.count == 1
        else {
            return false
        }
        let value = scalar.value
        return (value >= 48 && value <= 57)  // 0-9
            || (value >= 65 && value <= 90)  // A-Z
            || (value >= 97 && value <= 122)  // a-z
    }

    /// 完整解码：argmax → 折叠 → 去 blank → 字符集映射 → 字母数字过滤。
    static func decode(_ logits: [[Float]], charset: [Character]) -> String {
        mapAsciiAlnum(collapse(argmaxPerFrame(logits)), charset: charset)
    }

    /// ddddocr 的 `confidence`：对所有 T 帧（含 blank 帧）取 max-softmax 再求均值。
    /// 它不是逐字符置信度；不同长度图不可直接横向比较。
    static func meanMaxSoftmax(_ logits: [[Float]]) -> Double {
        if logits.isEmpty { return 0.0 }
        var total = 0.0
        for row in logits {
            if row.isEmpty { continue }
            var max = -Float.infinity
            for value in row where value > max {
                max = value
            }
            var denominator = 0.0
            for value in row {
                denominator += exp(Double(value - max))
            }
            if denominator > 0.0 {
                total += 1.0 / denominator
            }
        }
        return total / Double(logits.count)
    }
}
