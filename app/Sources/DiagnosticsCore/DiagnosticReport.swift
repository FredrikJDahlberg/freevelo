import Foundation
import VeloCore

/// The findings as Markdown, to keep or to send to somebody. It leaves out the serial number and
/// system ID, which are in the log.
public enum DiagnosticReport {
    private static let leftOut: Set<String> = ["2A25", "2A23"]

    @MainActor
    public static func text(
        session: DiagnosticSession, checks: CheckRunner, date: Date = Date()
    ) -> String {
        var lines = ["# Trainer Diagnostics report", ""]
        lines.append("Made \(stamp(date)).")
        guard let profile = session.profile else {
            return (lines + ["", "No trainer has been connected."]).joined(separator: "\n") + "\n"
        }
        lines += ["", "## Trainer", "", "- Name: \(profile.name)"]
        if profile.isSimulated {
            lines.append("- **This is the simulated trainer, not a real one.**")
        }
        for uuid in ["2A29", "2A24", "2A27", "2A26", "2A28"] {
            if let value = profile.information(uuid) {
                lines.append("- \(GATT.name(uuid) ?? uuid): \(value)")
            }
        }
        if let features = profile.values[GATT.feature] {
            lines.append("- Features: \(FTMSText.features(features)) `\(FTMSText.hex(features))`")
        }
        if let range = profile.values[GATT.powerRange] {
            lines.append("- Power range: \(FTMSText.powerRange(range))")
        }

        lines += ["", "## Checks"]
        let reports = CheckKind.allCases.compactMap { checks.reports[$0] }
        if reports.isEmpty { lines += ["", "None were run."] }
        for report in reports {
            lines += ["", "### \(report.kind.title)", "", "Started \(stamp(report.startedAt))."
                + (report.wasStopped ? " Stopped before it was done." : ""), ""]
            lines += report.results.map { result in
                let word = switch result.verdict {
                case .information: "Note"
                case .passed: "Passed"
                case .warning: "Warning"
                case .failed: "Failed"
                }
                return "- \(word): \(result.title). \(result.detail)"
            }
        }

        lines += ["", "## Services", ""]
        for service in profile.services {
            lines.append("- \(name(service.uuid))")
            lines += service.characteristics.map { characteristic in
                let value = leftOut.contains(characteristic.uuid) ? nil : profile.values[characteristic.uuid]
                return "  - \(name(characteristic.uuid)): "
                    + characteristic.properties.sorted().joined(separator: ", ")
                    + (value.map { " `\(FTMSText.hex($0))`" } ?? "")
            }
        }

        let problems = session.traffic.filter { $0.kind == .problem }
        if !problems.isEmpty {
            lines += ["", "## Problems", ""]
            lines += problems.suffix(50).map { "- \(stamp($0.time)): \($0.text)" }
        }
        return lines.joined(separator: "\n") + "\n"
    }

    private static func name(_ uuid: String) -> String {
        GATT.name(uuid).map { "\($0) (`\(uuid)`)" } ?? "`\(uuid)`"
    }

    private static func stamp(_ date: Date) -> String {
        date.formatted(Date.ISO8601FormatStyle(dateTimeSeparator: .space, timeZone: .current))
    }
}
