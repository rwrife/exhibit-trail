import Foundation
import Testing
@testable import ExhibitTrailKit

private func backupDirectory() throws -> URL {
    let url = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
        .appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
    return url
}

private func backupSource(_ directory: URL, _ data: Data) throws -> URL {
    let url = directory.appendingPathComponent(UUID().uuidString)
    try data.write(to: url)
    return url
}

private let backupPNG = Data([137, 80, 78, 71, 13, 10, 26, 10, 1, 2, 3])

@Suite struct BackupTests {
    @Test func visitAndAssetsRoundTripWithOptIn() async throws {
        let root = try backupDirectory(); defer { try? FileManager.default.removeItem(at: root) }
        let source = try backupSource(root, backupPNG)
        let store = try VisitStore(directory: root.appendingPathComponent("source"))
        let stop = Stop(title: "Blue Room", note: "Quiet details", state: .viewed, viewedAt: 123)
        let visit = Visit(title: "Museum", stops: [stop])
        try await store.save(visit)
        let photoData = Data([255, 216, 255, 224, 1, 2])
        let photoURL = try backupSource(root, photoData)
        let photo = try await store.importAsset(from: photoURL, visitID: visit.id, stopID: stop.id,
                                                type: .jpeg, width: 20, height: 30)
        let map = try await store.importAsset(from: source, visitID: visit.id, type: .png, width: 100, height: 60)
        let floorPlan = FloorPlan(attachmentID: map.id, page: 0, width: 100, height: 60)
        try await store.setFloorPlan(floorPlan, visitID: visit.id)

        let backup = try await store.makeBackup(visitID: visit.id, includingAssets: true)
        let encoded = try backup.encoded()
        let decoded = try VisitBackup.decode(encoded)
        #expect(decoded.preview == VisitBackupPreview(title: "Museum", stopCount: 1, assetCount: 2,
                                                       includesAssets: true, includesFloorPlan: true, version: 1))

        let restored = try VisitStore(directory: root.appendingPathComponent("restored"))
        try await restored.restore(decoded)
        #expect(try await restored.visits() == [visit])
        #expect(try await restored.floorPlan(visitID: visit.id) == floorPlan)
        #expect(try await restored.attachmentData(id: photo.id) == photoData)
        #expect(try await restored.attachmentData(id: map.id) == backupPNG)

        let dataOnly = try await store.makeBackup(visitID: visit.id, includingAssets: false)
        #expect(dataOnly.assets.isEmpty)
        #expect(dataOnly.floorPlan == nil)
        let restoredWithoutAssets = try VisitStore(directory: root.appendingPathComponent("data-only"))
        try await restoredWithoutAssets.restore(try VisitBackup.decode(dataOnly.encoded()))
        #expect(try await restoredWithoutAssets.visits() == [visit])
        #expect(try await restoredWithoutAssets.floorPlan(visitID: visit.id) == nil)
        #expect(try await restoredWithoutAssets.attachments(visitID: visit.id).isEmpty)
    }

    @Test func validationRejectsVersionsEnumsDuplicatesReferencesAndOversizedData() throws {
        let stopID = "22222222-2222-2222-2222-222222222222"
        let visit = Visit(id: "11111111-1111-1111-1111-111111111111", title: "v",
                          stops: [Stop(id: stopID, title: "s")])
        let asset = BackupAsset(id: "33333333-3333-3333-3333-333333333333",
                                stopID: stopID, type: .png, width: 1, height: 1, data: backupPNG)
        let duplicate = VisitBackup(visit: visit, floorPlan: nil, assets: [asset, asset])
        #expect(throws: StorageError.invalidData) { _ = try duplicate.encoded() }
        let missingStop = BackupAsset(id: "44444444-4444-4444-4444-444444444444",
                                      stopID: "55555555-5555-5555-5555-555555555555",
                                      type: .png, width: 1, height: 1, data: backupPNG)
        #expect(throws: StorageError.invalidData) {
            _ = try VisitBackup(visit: visit, floorPlan: nil, assets: [missingStop]).encoded()
        }
        #expect(throws: StorageError.invalidData) {
            _ = try VisitBackup(version: 2, visit: visit, floorPlan: nil, assets: []).encoded()
        }
        let valid = VisitBackup(visit: visit, floorPlan: nil, assets: [asset])
        var object = try #require(JSONSerialization.jsonObject(with: valid.encoded()) as? [String: Any])
        var assets = try #require(object["assets"] as? [[String: Any]])
        assets[0]["filename"] = "../../outside.asset"
        object["assets"] = assets
        let traversal = try JSONSerialization.data(withJSONObject: object)
        #expect(throws: StorageError.unsafePath) { _ = try VisitBackup.decode(traversal) }

        let invalidEnum = Data(#"{"assets":[],"floorPlan":null,"version":1,"visit":{"id":"11111111-1111-1111-1111-111111111111","title":"v","createdAt":0,"stops":[{"id":"22222222-2222-2222-2222-222222222222","title":"s","priority":"invalid","pin":null,"note":"","state":"unknown","viewedAt":null}],"departureAt":null,"minutesPerStop":10,"transitionMinutes":5}}"#.utf8)
        #expect(throws: (any Error).self) { _ = try VisitBackup.decode(invalidEnum) }

        let tooLarge = Data(repeating: 0, count: VisitBackup.maximumArchiveBytes + 1)
        #expect(throws: StorageError.oversizedArchive) { _ = try VisitBackup.decode(tooLarge) }
        var oversizedData = backupPNG
        oversizedData.append(contentsOf: Data(repeating: 1, count: VisitStore.maximumAssetBytes + 1 - backupPNG.count))
        let oversizedAsset = BackupAsset(id: "66666666-6666-6666-6666-666666666666",
                                         stopID: nil, type: .png, width: 1, height: 1,
                                         data: oversizedData)
        #expect(throws: StorageError.oversizedAsset) {
            _ = try VisitBackup(visit: visit, floorPlan: nil, assets: [oversizedAsset]).encoded()
        }
    }

    @Test func csvEscapesSpreadsheetFormulasAndQuotes() throws {
        let visit = Visit(title: "Museum", stops: [
            Stop(title: "=HYPERLINK(\"https://example.invalid\")", note: "  @SUM(A1:A2)"),
            Stop(title: "Safe", note: "\t=1+1")
        ])
        let csv = String(decoding: try VisitCSV.data(for: visit), as: UTF8.self)
        #expect(csv.contains("\"'=HYPERLINK(\"\"https://example.invalid\"\")\""))
        #expect(csv.contains("\"'  @SUM(A1:A2)\""))
        #expect(csv.contains("\"'\t=1+1\""))
    }

    @Test func failedRestoreKeepsLiveVisitAndRemovesStagedFiles() async throws {
        let root = try backupDirectory(); defer { try? FileManager.default.removeItem(at: root) }
        let source = try backupSource(root, backupPNG)
        let id = "11111111-1111-1111-1111-111111111111"
        let stopID = "22222222-2222-2222-2222-222222222222"
        let original = Visit(id: id, title: "Before", stops: [Stop(id: stopID, title: "Old")])
        let updated = Visit(id: id, title: "After", stops: [Stop(id: stopID, title: "New", note: "Kept")])
        let sourceStore = try VisitStore(directory: root.appendingPathComponent("source"))
        try await sourceStore.save(updated)
        let asset = try await sourceStore.importAsset(from: source, visitID: id, stopID: stopID, type: .png)
        let backup = try await sourceStore.makeBackup(visitID: id, includingAssets: true)

        let liveDirectory = root.appendingPathComponent("live")
        let liveStore = try VisitStore(directory: liveDirectory)
        try await liveStore.save(original)
        await liveStore.failNext(.databaseWrite)
        await #expect(throws: (any Error).self) {
            try await liveStore.restore(backup, replacingExisting: true)
        }
        #expect(try await liveStore.visits() == [original])
        #expect(try await liveStore.attachments(visitID: id).isEmpty)
        #expect(try FileManager.default.subpathsOfDirectory(atPath: liveDirectory.appendingPathComponent("assets").path).isEmpty)

        try await liveStore.restore(backup, replacingExisting: true)
        #expect(try await liveStore.visits() == [updated])
        #expect(try await liveStore.attachmentData(id: asset.id) == backupPNG)
    }
}
