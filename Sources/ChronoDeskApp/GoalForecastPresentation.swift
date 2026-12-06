import Foundation
import ChronoDeskCore

enum GoalForecastPresentation {
    static func text(_ forecast: GoalForecast, calendar: LocalDayCalendar = LocalDayCalendar()) -> String {
        switch forecast.state {
        case .disabled: return "目标已关闭"
        case .deleted: return "今天的记录已删除"
        case .unconfirmed: return "暂无工作记录"
        case .unavailable: return "记录暂不可用"
        case .notStarted: return "开始记录后可预计"
        case .ended: return "已手动结束，暂不预计"
        case .locked: return "解锁后更新预计"
        case .beyondDay: return "预计将跨日，暂不显示时刻"
        case .met: return "已达标"
        case .estimated:
            guard let date = forecast.estimatedAt else { return "暂不能预计" }
            let rounded = Date(timeIntervalSince1970: ceil(date.timeIntervalSince1970 / 60) * 60)
            guard calendar.dateString(rounded) == calendar.dateString(date) else { return "预计午夜前达标" }
            let formatter = DateFormatter()
            formatter.dateFormat = "HH:mm"
            formatter.timeZone = calendar.calendar.timeZone
            return "预计 \(formatter.string(from: rounded)) 达标"
        }
    }
}
