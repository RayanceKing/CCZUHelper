//
//  CCZUHelperShortcuts.swift
//  CCZUHelper
//
//  Created by rayanceking on 2025/12/6.
//

import AppIntents
import Combine

/// CCZUHelper 快捷指令提供者
struct CCZUHelperShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: GetTodayScheduleIntent(),
            phrases: [
                "Get my \(.applicationName) schedule for today",
                "Show today's classes in \(.applicationName)",
                "What classes do I have today in \(.applicationName)",
                "\(.applicationName)今天有什么课",
                "\(.applicationName)今天的课程"
            ],
            shortTitle: "intent.short.today_schedule",
            systemImageName: "calendar.badge.clock"
        )
        
        AppShortcut(
            intent: GetTomorrowScheduleIntent(),
            phrases: [
                "Get my \(.applicationName) schedule for tomorrow",
                "Show tomorrow's classes in \(.applicationName)",
                "\(.applicationName)明天有什么课",
                "\(.applicationName)明天的课程"
            ],
            shortTitle: "intent.short.tomorrow_schedule",
            systemImageName: "calendar"
        )

        AppShortcut(
            intent: GetScheduleForSpecificDateIntent(),
            phrases: [
                "Get my \(.applicationName) schedule for a date",
                "Show classes in \(.applicationName) on a date",
                "\(.applicationName)查询某天课程",
                "\(.applicationName)查询指定日期课表"
            ],
            shortTitle: "intent.short.schedule_for_date",
            systemImageName: "calendar.badge.magnifyingglass"
        )
        
        AppShortcut(
            intent: GetExamScheduleIntent(),
            phrases: [
                "Get my \(.applicationName) exams",
                "Show my exam schedule in \(.applicationName)",
                "\(.applicationName)考试安排",
                "\(.applicationName)查看考试"
            ],
            shortTitle: "intent.short.get_exams",
            systemImageName: "doc.text.magnifyingglass"
        )
        
        AppShortcut(
            intent: GetGradesIntent(),
            phrases: [
                "Get my \(.applicationName) grades",
                "Show my grades in \(.applicationName)",
                "\(.applicationName)我的成绩",
                "\(.applicationName)查看成绩"
            ],
            shortTitle: "intent.short.get_grades",
            systemImageName: "chart.bar.doc.horizontal"
        )
        
        AppShortcut(
            intent: GetGPAIntent(),
            phrases: [
                "Get my \(.applicationName) GPA",
                "Show my GPA in \(.applicationName)",
                "\(.applicationName)我的绩点",
                "\(.applicationName)查看GPA"
            ],
            shortTitle: "intent.short.get_gpa",
            systemImageName: "star.circle"
        )
        
        AppShortcut(
            intent: ReserveLibrarySeatIntent(),
            phrases: [
                "Reserve a library seat in \(.applicationName)",
                "Book a library seat in \(.applicationName)",
                "\(.applicationName)预约图书馆座位",
                "\(.applicationName)预约座位"
            ],
            shortTitle: "intent.short.reserve_library_seat",
            systemImageName: "chair.fill"
        )

        AppShortcut(
            intent: OpenScheduleIntent(),
            phrases: [
                "Open schedule in \(.applicationName)",
                "\(.applicationName)打开课表",
                "\(.applicationName)打开课程表"
            ],
            shortTitle: "intent.short.open_schedule",
            systemImageName: "calendar.badge.plus"
        )
        
        AppShortcut(
            intent: OpenGradesIntent(),
            phrases: [
                "Open grades in \(.applicationName)",
                "\(.applicationName)打开成绩",
                "\(.applicationName)打开成绩查询"
            ],
            shortTitle: "intent.short.open_grades",
            systemImageName: "chart.bar.xaxis"
        )
    }
}
