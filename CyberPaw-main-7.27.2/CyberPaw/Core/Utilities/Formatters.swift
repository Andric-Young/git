import Foundation

enum CyberPawFormatters {
    static func timerString(seconds: Int) -> String {
        let minutes = max(seconds, 0) / 60
        let remainder = max(seconds, 0) % 60
        return String(format: "%02d:%02d", minutes, remainder)
    }

    static func shortDuration(seconds: Int) -> String {
        let safeSeconds = max(seconds, 0)
        let hours = safeSeconds / 3600
        let minutes = (safeSeconds % 3600) / 60
        let remainder = safeSeconds % 60

        if hours > 0 {
            return remainder > 0 ? "\(hours)h \(minutes)m \(remainder)s" : "\(hours)h \(minutes)m"
        }

        if minutes > 0 {
            return remainder > 0 ? "\(minutes)m \(remainder)s" : "\(minutes)m"
        }

        return "\(safeSeconds)s"
    }
}

