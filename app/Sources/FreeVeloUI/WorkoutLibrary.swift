import Foundation
import VeloCore

/// The rider's own workouts as FIT files in the app's folder: imported copies, so the Edge can be
/// unplugged, and those made in the editor.
struct WorkoutLibrary {
    let folder: URL

    static var standard: WorkoutLibrary {
#if os(macOS)
        WorkoutLibrary(folder: URL.applicationSupportDirectory
            .appending(path: "FreeVelo/Workouts", directoryHint: .isDirectory))
#else
        // In Documents, which the Files app shows, so that workouts can be copied in and out.
        WorkoutLibrary(folder: URL.documentsDirectory
            .appending(path: "Workouts", directoryHint: .isDirectory))
#endif
    }

    func load() -> [Workout] {
        fitFiles(in: folder)
            .compactMap { try? read($0) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// Imports files, or every FIT file directly inside chosen folders. The sources are only read.
    func importFiles(_ urls: [URL]) -> (imported: [Workout], problems: [String]) {
        var imported: [Workout] = []
        var problems: [String] = []
        for url in urls {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }

            let isFolder = (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true
            let files = isFolder ? fitFiles(in: url) : [url]
            if files.isEmpty { problems.append("\(url.lastPathComponent): no FIT files found.") }

            for file in files {
                do {
                    imported.append(try add(file))
                } catch {
                    problems.append("\(file.lastPathComponent): \(error.localizedDescription)")
                }
            }
        }
        return (imported, problems)
    }

    /// Writes a workout, over the file `id` names if given, and otherwise as a new file.
    func save(_ workout: Workout, replacing id: String?) throws -> Workout {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let data = FITWorkoutEncoder.encode(workout)
        let target = id.map { folder.appending(path: $0) }
            ?? freeURL(for: Self.fileStem(workout.name), holding: data)
        try data.write(to: target, options: .atomic)
        return try read(target)
    }

    /// The FIT file for a workout. A stored file is copied as it is, which keeps everything in it.
    func fileData(for workout: Workout) -> Data {
        (try? Data(contentsOf: folder.appending(path: workout.id)))
            ?? FITWorkoutEncoder.encode(workout)
    }

    /// A workout name made safe to use as a file name, without extension.
    static func fileStem(_ name: String) -> String {
        let cleaned = name
            .components(separatedBy: CharacterSet(charactersIn: "/\\:").union(.controlCharacters))
            .joined(separator: "-")
            .trimmingCharacters(in: CharacterSet(charactersIn: ". ").union(.whitespaces))
        return cleaned.isEmpty ? "Workout" : String(cleaned.prefix(60))
    }

    func remove(_ workout: Workout) throws {
        try FileManager.default.removeItem(at: folder.appending(path: workout.id))
    }

    private func add(_ source: URL) throws -> Workout {
        let data = try Data(contentsOf: source)
        let stem = source.deletingPathExtension().lastPathComponent
        // Reject anything that cannot be decoded before copying it.
        _ = try FITWorkoutDecoder.decode(data, id: stem, fallbackName: stem)

        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let target = freeURL(for: stem, holding: data)
        try data.write(to: target, options: .atomic)
        return try read(target)
    }

    /// Never names a file that holds a different workout.
    private func freeURL(for stem: String, holding data: Data) -> URL {
        var target = folder.appending(path: "\(stem).fit")
        var number = 2
        while let existing = try? Data(contentsOf: target), existing != data {
            target = folder.appending(path: "\(stem) \(number).fit")
            number += 1
        }
        return target
    }

    private func read(_ url: URL) throws -> Workout {
        try FITWorkoutDecoder.decode(
            Data(contentsOf: url), id: url.lastPathComponent,
            fallbackName: url.deletingPathExtension().lastPathComponent)
    }

    private func fitFiles(in folder: URL) -> [URL] {
        let contents = try? FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)
        return (contents ?? [])
            .filter { $0.pathExtension.lowercased() == "fit" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }
}
