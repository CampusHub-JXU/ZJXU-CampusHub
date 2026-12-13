import Foundation
#if canImport(OnnxRuntimeBindings)
import OnnxRuntimeBindings  // Swift Package Manager
#elseif canImport(onnxruntime_objc)
import onnxruntime_objc  // CocoaPods
#endif

/// 本地验证码 OCR 引擎：ddddocr `common_old` 字母数字裁剪版（`.ort` 格式）+
/// ONNX Runtime iOS（CPU，Swift Package；来源与版本见 `Package.swift` 顶部说明）。
///
/// - 模型与字符集随插件资源包分发（与 Android 侧 asset 逐字节一致），离线推理，
///   不下载、不触网、不落临时文件、不记录图片或答案。
/// - `.ort` 由 ORT v1.30.0 导出，iOS 运行时是 1.28.0（可加载、logits 与 1.30.0 一致，
///   见 `THIRD_PARTY_NOTICES.md` 与 CI 的模型可加载性检查）；两侧升级须同步复测。
/// - session 懒加载并跨调用复用；单线程（intra-op 1）。本类**只在插件的串行队列上
///   使用**（不像 Android 那样加锁）：`recognize` 与 `close` 都在同一队列上执行。
final class DdddocrEngine {
    struct Output {
        let text: String
        let confidence: Double
    }

    enum EngineError: Error, CustomStringConvertible {
        case resourcesMissing(String)
        case charsetInvalid(String)
        case modelLoadFailed(String)
        case inferenceFailed(String)
        case outputShapeInvalid(String)

        var description: String {
            switch self {
            case .resourcesMissing(let detail): return "resources missing: \(detail)"
            case .charsetInvalid(let detail): return "charset invalid: \(detail)"
            case .modelLoadFailed(let detail): return "model load failed: \(detail)"
            case .inferenceFailed(let detail): return "inference failed: \(detail)"
            case .outputShapeInvalid(let detail): return "unexpected output \(detail)"
            }
        }
    }

    /// 模型输出类别数：blank + 62 个 ASCII 字母数字（裁剪后的分类层宽度）。
    private static let expectedCharsetSize = 63

    /// 输出帧数相对输入宽度的容差倍数：超过即视为异常输出而拒绝，
    /// 避免因畸形输出无限放大帧数组。
    private static let maxFramesPerInputColumn = 4

    private struct Runtime {
        let session: ORTSession
        let charset: [Character]
        let inputName: String
        let outputName: String
    }

    private let modelURL: URL
    private let charsetURL: URL

    private var runtime: Runtime?

    /// ORT 要求 environment 比 session 活得久：单独持有，`close()` 里先清 session。
    private var environment: ORTEnv?

    init(modelURL: URL, charsetURL: URL) {
        self.modelURL = modelURL
        self.charsetURL = charsetURL
    }

    /// 同步识别（调用方负责放在工作队列上）。
    func recognize(_ image: RgbaImage) throws -> Output {
        let runtime = try currentRuntime()
        let tensor = try DdddocrPreprocessor.toInputTensor(image)

        let shape: [NSNumber] = [1, 1, NSNumber(value: DdddocrPreprocessor.targetHeight),
                                 NSNumber(value: tensor.width)]
        let mutable = NSMutableData(length: tensor.values.count * MemoryLayout<Float>.size)
        guard let tensorData = mutable else {
            throw EngineError.inferenceFailed("input buffer allocation failed")
        }
        tensor.values.withUnsafeBufferPointer { buffer in
            guard let base = buffer.baseAddress else { return }
            tensorData.replaceBytes(
                in: NSRange(location: 0, length: tensorData.length),
                withBytes: base,
                length: tensorData.length
            )
        }

        let input: ORTValue
        do {
            input = try ORTValue(
                tensorData: tensorData,
                elementType: .float,
                shape: shape
            )
        } catch {
            throw EngineError.inferenceFailed(Self.describe(error))
        }

        let outputs: [String: ORTValue]
        do {
            outputs = try runtime.session.run(
                withInputs: [runtime.inputName: input],
                outputNames: [runtime.outputName],
                runOptions: nil
            )
        } catch {
            throw EngineError.inferenceFailed(Self.describe(error))
        }
        guard let output = outputs[runtime.outputName] else {
            throw EngineError.inferenceFailed("model returned no requested output")
        }

        let floatBuffer: [Float]
        do {
            floatBuffer = try Self.floats(from: output)
        } catch {
            throw EngineError.inferenceFailed(Self.describe(error))
        }
        let logits = try Self.logits(
            from: floatBuffer,
            classes: runtime.charset.count,
            inputWidth: tensor.width
        )
        return Output(
            text: CtcDecoder.decode(logits, charset: runtime.charset),
            confidence: CtcDecoder.meanMaxSoftmax(logits)
        )
    }

    /// 释放 session / env；资源包里的模型文件本身在 App bundle，不动它。
    func close() {
        runtime = nil
        environment = nil
    }

    private func currentRuntime() throws -> Runtime {
        if let runtime { return runtime }
        return try initialize()
    }

    private func initialize() throws -> Runtime {
        let loadedCharset = try loadCharset()
        let env: ORTEnv
        do {
            env = try ORTEnv(loggingLevel: .warning)
        } catch {
            throw EngineError.modelLoadFailed(Self.describe(error))
        }
        let options: ORTSessionOptions
        do {
            options = try ORTSessionOptions()
            // 单线程：验证码是 200x60 量级的小图，多线程开销大于收益；
            // 与 Android 侧 `setIntraOpNumThreads(1)` 对齐。
            try options.setIntraOpNumThreads(1)
        } catch {
            throw EngineError.modelLoadFailed(Self.describe(error))
        }
        // 模型在 App 资源包里（只读），ORT 直接按路径读取，不需要拷到临时目录。
        let created: ORTSession
        do {
            created = try ORTSession(
                env: env,
                modelPath: modelURL.path,
                sessionOptions: options
            )
        } catch {
            throw EngineError.modelLoadFailed(Self.describe(error))
        }

        let names: (input: String, output: String)
        do {
            names = (try inputName(of: created), try outputName(of: created))
        } catch {
            throw EngineError.modelLoadFailed(Self.describe(error))
        }

        let newRuntime = Runtime(
            session: created,
            charset: loadedCharset,
            inputName: names.input,
            outputName: names.output
        )
        environment = env
        runtime = newRuntime
        return newRuntime
    }

    private func inputName(of session: ORTSession) throws -> String {
        let names: [String]
        do {
            names = try session.inputNames()
        } catch {
            throw EngineError.modelLoadFailed(Self.describe(error))
        }
        guard let name = names.first else {
            throw EngineError.modelLoadFailed("model declares no input")
        }
        return name
    }

    private func outputName(of session: ORTSession) throws -> String {
        let names: [String]
        do {
            names = try session.outputNames()
        } catch {
            throw EngineError.modelLoadFailed(Self.describe(error))
        }
        guard let name = names.first, names.count == 1 else {
            throw EngineError.modelLoadFailed("model must declare exactly one output")
        }
        return name
    }

    private func loadCharset() throws -> [Character] {
        guard FileManager.default.fileExists(atPath: charsetURL.path) else {
            throw EngineError.resourcesMissing("charset \(charsetURL.lastPathComponent)")
        }
        let raw: String
        do {
            raw = try String(contentsOf: charsetURL, encoding: .utf8)
        } catch {
            throw EngineError.charsetInvalid(Self.describe(error))
        }
        // 资源存的是去掉 blank 后的 62 个字母数字；索引 0 约定为 blank。
        let table: [Character] = ["\u{0}"] + Array(raw)
        guard table.count == Self.expectedCharsetSize else {
            throw EngineError.charsetInvalid(
                "charset size \(table.count) != \(Self.expectedCharsetSize)"
            )
        }
        return table
    }

    private static func floats(from value: ORTValue) throws -> [Float] {
        let data: NSMutableData
        do {
            data = try value.tensorData()
        } catch {
            throw EngineError.outputShapeInvalid(Self.describe(error))
        }
        let stride = MemoryLayout<Float>.size
        guard data.length > 0, data.length % stride == 0 else {
            throw EngineError.outputShapeInvalid("byte length \(data.length)")
        }
        let count = data.length / stride
        var floats = [Float](repeating: 0, count: count)
        floats.withUnsafeMutableBytes { raw in
            guard let base = raw.baseAddress else { return }
            data.getBytes(base, length: data.length)
        }
        return floats
    }

    /// 读出 time-major `(T, 1, C)` 输出。ONNX metadata 声明的是 `[1, seqlen]`，与
    /// 运行时形状不符，因此不依赖声明维度：按「总量 / C」推帧数，与 ddddocr
    /// `output.shape[1] == 1` 分支的语义一致（layout 解释不变）。
    ///
    /// 防御性上界（避免 overflow / 异常分配，转 Int 前全部先验证）。
    private static func logits(
        from buffer: [Float],
        classes: Int,
        inputWidth: Int
    ) throws -> [[Float]] {
        let capacity = Int64(buffer.count)
        guard classes > 0, capacity > 0, capacity % Int64(classes) == 0 else {
            throw EngineError.outputShapeInvalid(
                "element count \(capacity) for \(classes) classes"
            )
        }
        let frames = capacity / Int64(classes)
        let maxFrames = Int64(max(1, inputWidth)) * Int64(maxFramesPerInputColumn)
        guard frames <= maxFrames else {
            throw EngineError.outputShapeInvalid(
                "frame count \(frames) (capacity \(capacity), classes \(classes)) "
                    + "for input width \(inputWidth)"
            )
        }
        guard frames <= Int64(Int32.max) else {
            throw EngineError.outputShapeInvalid("frame count \(frames) overflows Int")
        }
        var rows: [[Float]] = []
        rows.reserveCapacity(Int(frames))
        var offset = 0
        for _ in 0..<Int(frames) {
            rows.append(Array(buffer[offset..<(offset + classes)]))
            offset += classes
        }
        return rows
    }

    private static func describe(_ error: Error) -> String {
        let nsError = error as NSError
        return "\(nsError.domain)(\(nsError.code)): \(nsError.localizedDescription)"
    }
}
