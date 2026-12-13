// swift-tools-version: 5.9
//
// 本地（离线）验证码 OCR 插件的 iOS 实现。
//
// Flutter 3.50 起 Swift Package Manager 默认开启：本插件只提供这份 SPM 清单，不再
// 提供 podspec（Flutter 会为它走 SPM，其余仍用 CocoaPods 的插件继续走 Podfile）。
// 构建产物名必须是插件名 dasherize 后的 `campus-captcha-ocr`（flutter_tools 按此
// 生成 product 依赖，见 build_swift_package.dart::generateDependencies）。
//
// ## ONNX Runtime 的来源（2026-12）
//
// 官方 Apple 二进制当前不可用：`download.onnxruntime.ai` 自 2026-11-20 起 TLS 证书
// 错误且全量 404，微软的 `onnxruntime-swift-package-manager` 仓库也已下线，因此
// `onnxruntime-c` / `onnxruntime-objc` 两个 pod 现在整包安装失败（CocoaPods 路线走不通）。
// 这里改用 masicai 维护的镜像包：ORG 1.28.0 的官方 pod 归档被原样重打包成
// library-format xcframework 挂在 GitHub Release 上，仍可下载。模型 `.ort` 由 ORT
// 1.30.0 导出，但 1.28.0 运行时可以正常加载并给出逐位一致的 logits（2026-12-13 实测：
// Windows 版 1.28.0 与 1.30.0 对同一输入输出 checksum 完全相同）。官方恢复分发后，
// 应切回官方 SPM 包 / pod 并复测，版本尽量与 `tools/ocr_slim` 的导出工具齐平。
//
// ## 资源
//
// 模型与字符集随本包 Resources 分发，与 Android 侧 `android/src/main/assets/captcha_ocr/`
// 是同一批文件的副本（CI 的 `ios-darwin-checks` 会逐文件比对 SHA-256，禁止漂移）。
// 不使用 `.process` 之外的打包方式：文件落在 bundle 根目录，插件按文件名直接取。
import PackageDescription

let package = Package(
    name: "campus_captcha_ocr",
    platforms: [
        .iOS("15.5")
    ],
    products: [
        .library(name: "campus-captcha-ocr", targets: ["campus_captcha_ocr"])
    ],
    dependencies: [
        .package(
            url: "https://github.com/masicai/onnxruntime-swift-package-manager",
            exact: "1.28.1"
        )
    ],
    targets: [
        .target(
            name: "campus_captcha_ocr",
            dependencies: [
                .product(
                    name: "onnxruntime",
                    package: "onnxruntime-swift-package-manager"
                )
            ],
            path: "Sources/campus_captcha_ocr",
            resources: [
                .process("Resources")
            ]
        )
    ]
)
