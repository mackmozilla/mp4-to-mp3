import Foundation

/// Times shown to the person using the app.
///
/// Under an hour the text is `mm:ss.s` (for example `01:23.4`).
/// Longer videos use `h:mm:ss.s` so the same field can still be edited exactly.
enum TimeCode {
    static func format(_ seconds: Double) -> String {
        guard seconds.isFinite else { return "00:00.0" }
        let tenthsTotal = Int((max(0, seconds) * 10).rounded())
        let tenths = tenthsTotal % 10
        var whole = tenthsTotal / 10
        let secs = whole % 60
        whole /= 60
        let mins = whole % 60
        let hours = whole / 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d.%d", hours, mins, secs, tenths)
        }
        return String(format: "%02d:%02d.%d", mins, secs, tenths)
    }

    /// Accepts `mm:ss.s`, `h:mm:ss.s`, or a plain number of seconds.
    /// A comma is treated as a decimal point.
    static func parse(_ raw: String) -> Double? {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.isEmpty { return nil }
        text = text.replacingOccurrences(of: ",", with: ".")
        if text.hasSuffix(".") {
            text.removeLast()
        }
        let pieces = text.split(separator: ":", omittingEmptySubsequences: false).map(String.init)
        switch pieces.count {
        case 1:
            return nonNegative(Double(pieces[0]))
        case 2:
            guard let minutes = Int(pieces[0]), minutes >= 0 else { return nil }
            guard let seconds = secondsComponent(pieces[1]) else { return nil }
            return Double(minutes) * 60 + seconds
        case 3:
            guard let hours = Int(pieces[0]), hours >= 0 else { return nil }
            guard let minutes = Int(pieces[1]), (0..<60).contains(minutes) else { return nil }
            guard let seconds = secondsComponent(pieces[2]) else { return nil }
            return Double(hours) * 3600 + Double(minutes) * 60 + seconds
        default:
            return nil
        }
    }

    static func ffmpeg(_ seconds: Double) -> String {
        String(format: "%.3f", max(0, seconds))
    }

    private static func secondsComponent(_ text: String) -> Double? {
        guard let value = Double(text), value.isFinite, value >= 0, value < 60 else { return nil }
        return value
    }

    private static func nonNegative(_ value: Double?) -> Double? {
        guard let value, value.isFinite, value >= 0 else { return nil }
        return value
    }
}
