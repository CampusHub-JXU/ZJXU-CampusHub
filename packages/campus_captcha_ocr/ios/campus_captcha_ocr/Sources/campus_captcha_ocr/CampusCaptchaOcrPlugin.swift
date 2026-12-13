import Flutter
import Foundation

/// 本地（离线）验证码 OCR 插件的 iOS 实现，通道与 Android 完全一致：
/// `edu.zjxu.jxucampushub/captcha_ocr` / 方法 `recognize`，参数
/// `bytes`（PNG/JPEG 字节）+ `expectedLength`（4 或 6）。
///
/// - 引擎见 [DdddocrEngine]：ddddocr `common_old` 字母数字裁剪版（`.ort`）+
///   ONNX Runtime iOS，模型随包分发，全程内存、不触网、不记录图片或答案。
/// - 输入 ≤ 512KB；先只读像素尺寸过 `OcrSizeBudget`，**超界在任何解码 / 张量分配
///   之前**回 `image_too_large`（不做扭曲缩放）。
/// - 单实例最多 1 个未完成识别（[RecognitionAdmission]）：已有在途请求时立即回
///   `busy`，不排队、不保留输入字节；Dart 侧超时不代表原生已停止。
/// - detach 后迟到回调一律丢弃，每次调用最多回复一次；清理排到同一串行队列上，
///   排在已接受任务之后，不阻塞调用线程。
@objc(CampusCaptchaOcrPlugin)
public class CampusCaptchaOcrPlugin: NSObject, FlutterPlugin {

    static let channelName = "edu.zjxu.jxucampushub/captcha_ocr"

    private static let methodRecognize = "recognize"
    private static let argBytes = "bytes"
    private static let argExpectedLength = "expectedLength"

    private static let maxInputBytes = 512 * 1024
    private static let supportedLengths: Set<Int> = [4, 6]

    private static let errInvalidArgs = "invalid_args"
    private static let errImageTooLarge = "image_too_large"
    private static let errDecodeFailed = "decode_failed"
    private static let errInferenceFailed = "inference_failed"
    private static let errNotAttached = "not_attached"
    private static let errBusy = "busy"

    private static let modelResource = "common_old_alnum"
    private static let modelExtension = "ort"
    private static let charsetResource = "charset_alnum"
    private static let charsetExtension = "txt"
    private static let resourceBundleName = "campus_captcha_ocr"

    /// 推理与引擎生命周期都在这个串行队列上执行（单槽位，天然串行）。
    private let workQueue = DispatchQueue(
        label: "edu.zjxu.jxucampushub.captcha_ocr",
        qos: .userInitiated
    )
    private let admission = RecognitionAdmission()
    private let stateLock = NSLock()

    /// 只在 [workQueue] 上读写。
    private var engine: DdddocrEngine?
    private var detached = false

    public static func register(with registrar: FlutterPluginRegistrar) {
        let channel = FlutterMethodChannel(
            name: channelName,
            binaryMessenger: registrar.messenger()
        )
        let instance = CampusCaptchaOcrPlugin()
        registrar.addMethodCallDelegate(instance, channel: channel)
    }

    public func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
        guard call.method == Self.methodRecognize else {
            result(FlutterMethodNotImplemented)
            return
        }
        handleRecognize(call, result: result)
    }

    /// 引擎 detach：失活在途请求，把引擎关闭排到同一队列（排在已接受任务之后），
    /// 迟到回调一律不再回复。
    public func detachFromEngine(for registrar: FlutterPluginRegistrar) {
        setDetached()
        admission.deactivateCurrent()
        workQueue.async { [weak self] in
            self?.engine?.close()
            self?.engine = nil
        }
    }

    private func handleRecognize(
        _ call: FlutterMethodCall,
        result: @escaping FlutterResult
    ) {
        let arguments = call.arguments as? [String: Any]
        let bytes: Data? =
            (arguments?[Self.argBytes] as? FlutterStandardTypedData)?.data
            ?? (arguments?[Self.argBytes] as? Data)
        let expectedLength = (arguments?[Self.argExpectedLength] as? NSNumber)?.intValue ?? -1

        guard let imageBytes = bytes, !imageBytes.isEmpty else {
            result(
                FlutterError(
                    code: Self.errInvalidArgs,
                    message: "bytes must be a non-empty image",
                    details: nil
                )
            )
            return
        }
        guard imageBytes.count <= Self.maxInputBytes else {
            result(
                FlutterError(
                    code: Self.errInvalidArgs,
                    message: "bytes exceeds \(Self.maxInputBytes)",
                    details: nil
                )
            )
            return
        }
        guard Self.supportedLengths.contains(expectedLength) else {
            result(
                FlutterError(
                    code: Self.errInvalidArgs,
                    message: "unsupported expectedLength",
                    details: nil
                )
            )
            return
        }
        guard !isDetached else {
            result(
                FlutterError(
                    code: Self.errNotAttached,
                    message: "plugin is not attached",
                    details: nil
                )
            )
            return
        }
        // 单实例最多一个未完成识别：不排队、不保留 bytes，立即回 busy。
        guard let request = admission.tryAcquire() else {
            result(
                FlutterError(
                    code: Self.errBusy,
                    message: "a recognition is already in progress",
                    details: nil
                )
            )
            return
        }

        workQueue.async { [weak self] in
            guard let self else { return }
            self.runRecognition(request, result: result, bytes: imageBytes)
        }
    }

    /// 在串行队列上执行：只读尺寸 → 预算门 → 解码 → 推理。
    private func runRecognition(
        _ request: RecognitionAdmission.Request,
        result: @escaping FlutterResult,
        bytes: Data
    ) {
        guard let dimensions = CaptchaImageDecoder.pixelDimensions(of: bytes) else {
            fail(request, result: result, code: Self.errDecodeFailed, message: "image bounds unavailable")
            return
        }
        // 预算门在任何解码 / 张量分配之前：超界直接 image_too_large，不扭曲缩放。
        let budget = OcrSizeBudget.evaluate(width: dimensions.width, height: dimensions.height)
        guard budget.allowed else {
            fail(
                request,
                result: result,
                code: Self.errImageTooLarge,
                message:
                    "image \(dimensions.width)x\(dimensions.height) exceeds size budget "
                    + "(\(budget.rejection?.rawValue ?? "unknown"))"
            )
            return
        }
        guard let image = CaptchaImageDecoder.decodeRgba(bytes) else {
            fail(request, result: result, code: Self.errDecodeFailed, message: "image decode failed")
            return
        }

        let activeEngine: DdddocrEngine
        do {
            activeEngine = try engineOrCreate()
        } catch {
            fail(
                request,
                result: result,
                code: Self.errInferenceFailed,
                message: String(describing: error)
            )
            return
        }

        let output: DdddocrEngine.Output
        do {
            output = try activeEngine.recognize(image)
        } catch let error as OcrSizeBudgetException {
            // 预处理复核拒绝（正常路径已在上面拦下）：仍映射为 image_too_large。
            fail(request, result: result, code: Self.errImageTooLarge, message: error.message)
            return
        } catch {
            fail(
                request,
                result: result,
                code: Self.errInferenceFailed,
                message: String(describing: error)
            )
            return
        }

        var candidates: [[String: Any]] = []
        if !output.text.isEmpty {
            candidates.append(["text": output.text, "confidence": output.confidence])
        }
        complete(request, result: result, candidates: candidates)
    }

    private func engineOrCreate() throws -> DdddocrEngine {
        if let engine { return engine }
        guard
            let bundle = Self.resourcesBundle(),
            let modelURL = bundle.url(
                forResource: Self.modelResource,
                withExtension: Self.modelExtension
            ),
            let charsetURL = bundle.url(
                forResource: Self.charsetResource,
                withExtension: Self.charsetExtension
            )
        else {
            throw DdddocrEngine.EngineError.resourcesMissing(
                "\(Self.modelResource).\(Self.modelExtension) / "
                    + "\(Self.charsetResource).\(Self.charsetExtension)"
            )
        }
        let created = DdddocrEngine(modelURL: modelURL, charsetURL: charsetURL)
        engine = created
        return created
    }

    private func complete(
        _ request: RecognitionAdmission.Request,
        result: @escaping FlutterResult,
        candidates: [[String: Any]]
    ) {
        admission.release(request)
        DispatchQueue.main.async { [weak self] in
            guard let self, request.claimReply(detached: self.isDetached) else { return }
            result(candidates)
        }
    }

    private func fail(
        _ request: RecognitionAdmission.Request,
        result: @escaping FlutterResult,
        code: String,
        message: String
    ) {
        admission.release(request)
        DispatchQueue.main.async { [weak self] in
            guard let self, request.claimReply(detached: self.isDetached) else { return }
            result(FlutterError(code: code, message: message, details: nil))
        }
    }

    private var isDetached: Bool {
        stateLock.lock()
        defer { stateLock.unlock() }
        return detached
    }

    private func setDetached() {
        stateLock.lock()
        detached = true
        stateLock.unlock()
    }

    /// 资源包查找（兼容两种构建方式）：
    /// - Swift Package Manager（当前唯一路径）：资源在 `Bundle.module` 根目录；
    /// - CocoaPods（官方 ORT 恢复分发后再用）：资源在插件资源 bundle 内或 App 主 bundle。
    private static func resourcesBundle() -> Bundle? {
        var owners: [Bundle] = []
        #if SWIFT_PACKAGE
        owners.append(Bundle.module)
        #endif
        owners.append(Bundle.main)
        owners.append(Bundle(for: CampusCaptchaOcrPlugin.self))
        for owner in owners {
            if let url = owner.url(forResource: resourceBundleName, withExtension: "bundle"),
                let bundle = Bundle(url: url)
            {
                return bundle
            }
            if owner.url(forResource: modelResource, withExtension: modelExtension) != nil {
                return owner
            }
        }
        return nil
    }
}
