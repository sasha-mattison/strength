import Foundation

public enum CSVExport {
    public static let header = ["date", "workout", "exercise", "set", "type", "weight", "unit", "reps", "rpe", "note"]

    public static func make(_ rows: [ExportRow], timeZone: TimeZone = .current) -> String {
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.timeZone = timeZone
        df.dateFormat = "yyyy-MM-dd HH:mm"

        var lines = [header.joined(separator: ",")]
        for r in rows {
            lines.append([
                df.string(from: r.set.loggedAt),
                r.session.dayName,
                r.exercise.name,
                String(r.set.setIndex + 1),
                r.set.setType.rawValue,
                Fmt.weight(r.set.weight),
                r.set.unit.rawValue,
                String(r.set.reps),
                r.session.rpe.map(String.init) ?? "",
                r.set.note ?? "",
            ].map(escape).joined(separator: ","))
        }
        return lines.joined(separator: "\n") + "\n"
    }

    static func escape(_ field: String) -> String {
        guard field.contains(where: { $0 == "," || $0 == "\"" || $0 == "\n" || $0 == "\r" }) else { return field }
        return "\"" + field.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }
}
