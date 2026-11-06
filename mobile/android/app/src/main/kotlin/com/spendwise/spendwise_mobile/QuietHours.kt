package com.spendwise.spendwise_mobile

import java.util.Calendar

object QuietHours {
    fun deferUntilEnd(proposedTimeMillis: Long, startMinute: Int, endMinute: Int): Long {
        require(startMinute in 0 until 1440 && endMinute in 0 until 1440)
        if (startMinute == endMinute) return proposedTimeMillis
        val calendar = Calendar.getInstance().apply { timeInMillis = proposedTimeMillis }
        val minute = calendar.get(Calendar.HOUR_OF_DAY) * 60 + calendar.get(Calendar.MINUTE)
        val isQuiet = if (startMinute < endMinute) {
            minute in startMinute until endMinute
        } else {
            minute >= startMinute || minute < endMinute
        }
        if (!isQuiet) return proposedTimeMillis
        calendar.set(Calendar.HOUR_OF_DAY, endMinute / 60)
        calendar.set(Calendar.MINUTE, endMinute % 60)
        calendar.set(Calendar.SECOND, 0)
        calendar.set(Calendar.MILLISECOND, 0)
        if (calendar.timeInMillis <= proposedTimeMillis) {
            calendar.add(Calendar.DAY_OF_YEAR, 1)
        }
        return calendar.timeInMillis
    }
}
