import Foundation

/// What a Garmin device that mounts as a drive says about itself, in `Garmin/GarminDevice.xml`.
public struct GarminDevice: Equatable, Sendable {
    /// Where the file is, from the top of the drive.
    public static let descriptionPath = "Garmin/GarminDevice.xml"

    /// The model, such as "Edge 1030 Plus".
    public var name: String
    /// The folder, from the top of the drive, where the device picks up new workout files.
    public var workoutFolder: String
    /// The folder where the device keeps the activities it has recorded, if it says.
    public var activityFolder: String?

    /// Reads the description, or returns `nil` if it is not one of a device that takes FIT
    /// workouts.
    public init?(description data: Data) {
        let reader = Reader()
        let parser = XMLParser(data: data)
        parser.delegate = reader
        guard parser.parse(), let name = reader.model, let folder = reader.workoutFolder else {
            return nil
        }
        guard Self.staysOnDrive(folder) else { return nil }
        self.name = name
        workoutFolder = folder
        activityFolder = reader.activityFolder.flatMap { Self.staysOnDrive($0) ? $0 : nil }
    }

    private static func staysOnDrive(_ folder: String) -> Bool {
        let parts = folder.split(separator: "/")
        return !parts.isEmpty && !folder.hasPrefix("/") && !parts.contains("..")
    }

    private final class Reader: NSObject, XMLParserDelegate {
        var model: String?
        var workoutFolder: String?
        var activityFolder: String?

        private var path: [String] = []
        private var text = ""
        private var dataType = ""
        private var folder = ""
        private var direction = ""

        func parser(
            _ parser: XMLParser, didStartElement element: String, namespaceURI: String?,
            qualifiedName: String?, attributes: [String: String] = [:]
        ) {
            path.append(element)
            text = ""
            if element == "DataType" { dataType = "" }
            if element == "File" { (folder, direction) = ("", "") }
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) {
            text += string
        }

        func parser(
            _ parser: XMLParser, didEndElement element: String, namespaceURI: String?,
            qualifiedName: String?
        ) {
            let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
            let parent = path.dropLast().last
            switch (parent, element) {
            case ("Model", "Description") where model == nil && !value.isEmpty: model = value
            case ("DataType", "Name"): dataType = value
            case ("Location", "Path"): folder = value
            case ("File", "TransferDirection"): direction = value
            // FIT file type 5 is a workout.
            case ("DataType", "File")
                where dataType == "FIT_TYPE_5" && direction.hasPrefix("Input"):
                workoutFolder = folder
            // FIT file type 4 is an activity.
            case ("DataType", "File")
                where dataType == "FIT_TYPE_4" && direction.hasPrefix("Output"):
                activityFolder = folder
            default: break
            }
            path.removeLast()
            text = ""
        }
    }

    /// A workout name made into a file name, without extension, that any such drive accepts.
    public static func fileStem(_ name: String) -> String {
        let plain = name.folding(options: .diacriticInsensitive, locale: nil)
        let safe = plain.map { character in
            character.isASCII && (character.isLetter || character.isNumber || "-.".contains(character))
                ? character : "_"
        }
        let joined = String(safe).split(separator: "_").joined(separator: "_")
        let trimmed = String(joined.prefix(50)).trimmingCharacters(in: CharacterSet(charactersIn: "._-"))
        return trimmed.isEmpty ? "Workout" : trimmed
    }

    /// Copies a workout file into a folder on the device and returns where it went. Nothing
    /// already there is overwritten.
    public static func add(_ data: Data, named name: String, to folder: URL) throws -> URL {
        let files = FileManager.default
        try files.createDirectory(at: folder, withIntermediateDirectories: true)

        let stem = fileStem(name)
        var target = folder.appending(path: "\(stem).fit")
        var number = 2
        while files.fileExists(atPath: target.path) {
            // The same workout, still waiting to be picked up.
            if try Data(contentsOf: target) == data { return target }
            target = folder.appending(path: "\(stem)_\(number).fit")
            number += 1
        }
        do {
            try data.write(to: target, options: .withoutOverwriting)
            // Written out now, so that unplugging early loses as little as possible.
            let handle = try FileHandle(forWritingTo: target)
            defer { try? handle.close() }
            try handle.synchronize()
        } catch {
            try? files.removeItem(at: target)
            throw error
        }
        // macOS keeps a file's extra attributes on such a drive in a hidden "._" file, which is
        // of no use to the device.
        try? files.removeItem(at: folder.appending(path: "._\(target.lastPathComponent)"))
        return target
    }
}
