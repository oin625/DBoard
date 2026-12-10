import Foundation
import XCTest
@testable import DBoard

final class HealthLegacyRecordsTests: XCTestCase {
    func testRestartDropsLegacyExerciseFieldsAndKeepsOtherHealthData() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("health.json")
        let now = try XCTUnwrap(HealthCalendar.date("2026-11-18")).addingTimeInterval(12 * 3600)
        let stamp = now.timeIntervalSince1970
        let water = HealthWater(at: stamp - 120, ml: 350)
        let breakRecord = HealthBreak(startedAt: stamp - 600, endedAt: stamp - 300)
        let records = HealthDay(deskSeconds: 900, longestDeskSeconds: 600, water: [water], breaks: [breakRecord])
        let original = HealthDocument(days: ["2026-11-17": HealthDay(), "2026-11-18": records],
                                     mode: .paused, cupFilled: true, checkpointAt: stamp)
        var legacy = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(original)) as? [String: Any])
        var settings = try XCTUnwrap(legacy["settings"] as? [String: Any])
        settings["weeklyExerciseGoal"] = 3
        legacy["settings"] = settings
        var days = try XCTUnwrap(legacy["days"] as? [String: [String: Any]])
        days["2026-11-17"]?["exercise"] = [["id": "manual", "at": stamp - 86400, "title": "散步", "minutes": 20]]
        days["2026-11-18"]?["exercise"] = [["id": "plan", "at": stamp + 3600, "title": "跑步", "minutes": 30, "endsAt": stamp + 5400]]
        legacy["days"] = days
        try JSONSerialization.data(withJSONObject: legacy).write(to: url)

        let store = HealthStore(url: url, now: now)
        XCTAssertTrue(store.restart(at: now, screenLocked: false))
        XCTAssertEqual(store.document, original)
        XCTAssertEqual(HealthHistory.allDays(in: store.document, at: now).map(\.id), ["2026-11-18"])
        XCTAssertFalse(store.summary(at: now).contains("运动"))
        let saved = try Data(contentsOf: url)
        XCTAssertEqual(try JSONDecoder().decode(HealthDocument.self, from: saved), original)
        let text = String(decoding: saved, as: UTF8.self)
        XCTAssertFalse(text.contains("\"exercise\""))
        XCTAssertFalse(text.contains("weeklyExerciseGoal"))
    }
}
