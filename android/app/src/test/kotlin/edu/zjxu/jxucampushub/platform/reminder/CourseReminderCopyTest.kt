package edu.zjxu.jxucampushub.platform.reminder

import java.util.TimeZone
import org.junit.Assert.assertEquals
import org.junit.Test

class CourseReminderCopyTest {
    private val zone = TimeZone.getTimeZone("Asia/Shanghai")
    private val start = 105 * 60_000L

    @Test fun upcomingClassKeepsTimeAndRoomInBothLayouts() {
        val text = courseReminderCopy(" 数学 ", " 教学楼 203 ", start, start - 1, zone)
        assertEquals("课前提醒", text.phase)
        assertEquals("数学", text.title)
        assertEquals("09:45 开课  ·  教学楼 203", text.compact)
        assertEquals("上课时间　09:45\n上课地点　教学楼 203", text.expanded)
    }

    @Test fun onTimeOrDelayedDeliveryNeverClaimsClassIsUpcoming() {
        for (now in listOf(start, start + 60_000)) {
            val text = courseReminderCopy("课程", "  ", start, now, zone)
            assertEquals("已到上课时间", text.phase)
            assertEquals("09:45 开课  ·  地点待定", text.compact)
        }
    }
}
