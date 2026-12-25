package edu.zjxu.jxucampushub.platform.reminder

import java.util.TimeZone
import org.junit.Assert.assertEquals
import org.junit.Test

class CourseReminderCopyTest {
    private val zone = TimeZone.getTimeZone("Asia/Shanghai")
    private val start = 105 * 60_000L

    @Test fun roundsUpAndRefreshesAtTheNextMinuteBoundary() {
        val text = courseReminderCopy(" 数学 ", " 教学楼 203 ", start, start - 299_300, zone)
        assertEquals("5分钟", text.remaining)
        assertEquals("数学", text.title)
        assertEquals("数学·5分钟", text.chip)
        assertEquals("09:45  ·  教学楼 203", text.details)
        assertEquals(start - 240_000, text.nextUpdate)
        val next = courseReminderCopy("数学", "", start, text.nextUpdate!!, zone)
        assertEquals("4分钟", next.remaining)
        assertEquals("09:45  ·  地点待定", next.details)
    }

    @Test fun islandSeparatesShortCourseNameFromMinutes() {
        val text = courseReminderCopy("线性代数 B", "铭德楼 240", start, start - 1_200_000, zone)
        assertEquals("线性代数", text.shortTitle)
        assertEquals("20分钟", text.remaining)
        assertEquals("线性代数 B", text.title)
    }

    @Test fun lastMinuteAndLateDeliveryNeverClaimExtraMinutes() {
        for (delta in listOf(60_000L, 1L, 0L, -60_000L)) {
            val text = courseReminderCopy("课程", "", start, start - delta, zone)
            assertEquals(if (delta > 0) "即将上课" else "已到上课时间", text.remaining)
            assertEquals(null, text.nextUpdate)
        }
    }
}
