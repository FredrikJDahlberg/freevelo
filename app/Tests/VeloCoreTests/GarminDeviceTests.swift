import Foundation
import Testing
@testable import VeloCore

@Suite struct GarminDeviceTests {
    /// Laid out as on an Edge 1030 Plus, which lists TCX workouts too, and FIT ones both ways.
    private func description(
        model: String = "Edge 1030 Plus", inbox: String = "Garmin/NewFiles",
        direction: String = "InputToUnit"
    ) -> Data {
        func type(_ name: String, _ path: String, _ direction: String) -> String {
            """
            <DataType><Name>\(name)</Name><File>
              <Specification><Identifier>FIT</Identifier></Specification>
              <Location><Path>\(path)</Path><FileExtension>FIT</FileExtension></Location>
              <TransferDirection>\(direction)</TransferDirection>
            </File></DataType>
            """
        }
        return Data("""
            <?xml version="1.0" encoding="UTF-8"?>
            <Device xmlns="http://www.garmin.com/xmlschemas/GarminDevice/v2">
              <Model><PartNumber>006-B3570-00</PartNumber><Description>\(model)</Description></Model>
              <Extensions><Description>Something else</Description></Extensions>
              <MassStorageMode>
                \(type("FitnessWorkouts", "Garmin/Other", "InputToUnit"))
                \(type("FIT_TYPE_5", "Garmin/Workouts", "OutputFromUnit"))
                \(type("FIT_TYPE_5", inbox, direction))
                \(type("FIT_TYPE_6", "Garmin/Courses", "InputToUnit"))
              </MassStorageMode>
            </Device>
            """.utf8)
    }

    @Test func findsTheModelAndTheFolderForNewWorkouts() {
        let device = GarminDevice(description: description())
        #expect(device?.name == "Edge 1030 Plus")
        #expect(device?.workoutFolder == "Garmin/NewFiles")
    }

    @Test func findsTheFolderOfRecordedActivities() {
        let listed = String(decoding: description(), as: UTF8.self).replacingOccurrences(
            of: "FitnessWorkouts</Name><File>", with: """
            FIT_TYPE_4</Name><File><Location><Path>Garmin/Activities</Path></Location>
            <TransferDirection>OutputFromUnit</TransferDirection></File><File>
            """)
        #expect(GarminDevice(description: Data(listed.utf8))?.activityFolder == "Garmin/Activities")
        #expect(GarminDevice(description: description())?.activityFolder == nil)
    }

    @Test func ignoresDevicesThatTakeNoWorkouts() {
        #expect(GarminDevice(description: description(direction: "OutputFromUnit")) == nil)
        #expect(GarminDevice(description: Data("not XML".utf8)) == nil)
    }

    @Test(arguments: ["../elsewhere", "/tmp", "Garmin/../..", ""])
    func rejectsAFolderOffTheDrive(folder: String) {
        #expect(GarminDevice(description: description(inbox: folder)) == nil)
    }

    @Test func makesSafeFileNames() {
        #expect(GarminDevice.fileStem("Sweet Spot 3 × 10") == "Sweet_Spot_3_10")
        #expect(GarminDevice.fileStem("30/15: Täby?*") == "30_15_Taby")
        #expect(GarminDevice.fileStem("...") == "Workout")
        #expect(GarminDevice.fileStem(String(repeating: "a", count: 80)).count == 50)
    }

    @Test func addsFilesWithoutOverwriting() throws {
        let folder = FileManager.default.temporaryDirectory
            .appending(path: "garmin-\(UUID())/Garmin/NewFiles")
        defer { try? FileManager.default.removeItem(at: folder) }

        let first = try GarminDevice.add(Data([1]), named: "Intervals", to: folder)
        #expect(first.lastPathComponent == "Intervals.fit")
        // Sending the same workout again adds nothing.
        #expect(try GarminDevice.add(Data([1]), named: "Intervals", to: folder) == first)
        let second = try GarminDevice.add(Data([2]), named: "Intervals", to: folder)
        #expect(second.lastPathComponent == "Intervals_2.fit")
        #expect(try Data(contentsOf: first) == Data([1]))
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).count == 2)
    }
}
