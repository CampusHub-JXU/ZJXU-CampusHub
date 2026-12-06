package com.github.sisong

object HPatch {
    fun patch(
        oldFileName: String,
        diffFileName: String,
        outNewFileName: String,
        cacheMemory: Long,
        threadNum: Int,
        isChecksumNewData: Boolean,
    ): Int = 0
}
