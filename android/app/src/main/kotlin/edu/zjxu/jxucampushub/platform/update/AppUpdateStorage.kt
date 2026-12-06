package edu.zjxu.jxucampushub.platform.update

import java.io.File

/**
 * 受管下载的磁盘余量探测。独立成对象是为了宿主测试可替换实现
 * （`tools/update_native_tests/stubs` 注入可控的 usableSpace）；
 * 生产实现只读 `java.io.File.usableSpace`，绝不估算 / 猜测。
 */
internal object AppUpdateStorage {
    fun usableSpaceBytes(dir: File): Long = dir.usableSpace
}
