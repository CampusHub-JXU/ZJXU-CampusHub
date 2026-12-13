import Foundation

/// 单实例「最多一个未完成识别」准入槽（纯 Swift，与 Android `RecognitionAdmission.kt` 同义）。
///
/// - 已有在途请求时 [tryAcquire] 返回 nil，调用方必须**立即**回 `busy`：
///   不排队、不保留输入字节（[Request] 不持有任何图像数据）。
/// - Dart 侧超时不代表原生已停止：请求会一直占用槽位，直到原生完成 / 失败 / detach；
///   期间的新调用一律 `busy`，不得因为 Dart 超时就把槽位当作空闲。
/// - detach 时 [deactivateCurrent] 失活并清空当前请求；此后到达的完成 / 失败回调
///   因 [Request.claimReply] 返回 false 而**不回调**（迟到不回调）。
/// - [release] 只允许当前占用者释放：旧请求的迟到释放不会清掉后来取得的新请求。
final class RecognitionAdmission {
    /// 单个在途识别。不持有 bytes / 图像 / 引擎引用。
    final class Request {
        private let lock = NSLock()
        private var active = true
        private var replied = false

        var isActive: Bool {
            lock.lock()
            defer { lock.unlock() }
            return active
        }

        /// detach 时失活；失活后 [claimReply] 一律 false。
        func markInactive() {
            lock.lock()
            active = false
            lock.unlock()
        }

        /// 认领唯一一次回调：只有第一个调用者、且请求仍在途、且未 detach 时返回 true。
        func claimReply(detached: Bool) -> Bool {
            lock.lock()
            defer { lock.unlock() }
            if replied { return false }
            replied = true
            return active && !detached
        }
    }

    private let lock = NSLock()
    private var slot: Request?

    /// 占用槽位；已有在途请求时返回 nil（调用方立即回 busy，不排队）。
    func tryAcquire() -> Request? {
        lock.lock()
        defer { lock.unlock() }
        if slot != nil { return nil }
        let request = Request()
        slot = request
        return request
    }

    /// 释放槽位；只有当前占用者能释放，迟到释放不会清掉新请求。
    func release(_ request: Request) {
        lock.lock()
        defer { lock.unlock() }
        if slot === request {
            slot = nil
        }
    }

    /// detach：失活并清空当前请求，返回被失活者（空闲时为 nil）。
    @discardableResult
    func deactivateCurrent() -> Request? {
        lock.lock()
        defer { lock.unlock() }
        let current = slot
        slot = nil
        current?.markInactive()
        return current
    }

    var hasActiveRequest: Bool {
        lock.lock()
        defer { lock.unlock() }
        return slot != nil
    }
}
