import Foundation

private func validateBackupVisit(_ visit: Visit) throws {
    try validate(visit)
}

public struct BackupAsset: Codable, Equatable, Sendable {
    public let id: String
    public let stopID: String?
    public let type: AssetType
    public let width: Double?
    public let height: Double?
    public let data: Data

    public init(id: String, stopID: String?, type: AssetType, width: Double?, height: Double?, data: Data) {
        self.id = id
        self.stopID = stopID
        self.type = type
        self.width = width
        self.height = height
        self.data = data
    }
}

public struct VisitBackupPreview: Equatable, Sendable {
    public let title: String
    public let stopCount: Int
    public let assetCount: Int
    public let includesAssets: Bool
    public let includesFloorPlan: Bool
    public let version: Int
}

public struct VisitBackup: Codable, Equatable, Sendable {
    public static let currentVersion = 1
    public static let maximumArchiveBytes = 40 * 1024 * 1024
    public static let maximumTotalAssetBytes = 28 * 1024 * 1024
    private static let maximumAssets = 10_000

    public let version: Int
    public let visit: Visit
    public let floorPlan: FloorPlan?
    public let assets: [BackupAsset]

    public init(version: Int = currentVersion, visit: Visit, floorPlan: FloorPlan?, assets: [BackupAsset]) {
        self.version = version
        self.visit = visit
        self.floorPlan = floorPlan
        self.assets = assets
    }

    public var preview: VisitBackupPreview {
        VisitBackupPreview(title: visit.title, stopCount: visit.stops.count, assetCount: assets.count,
                           includesAssets: !assets.isEmpty, includesFloorPlan: floorPlan != nil, version: version)
    }

    public static func decode(_ data: Data) throws -> VisitBackup {
        guard !data.isEmpty else { throw StorageError.invalidData }
        guard data.count <= maximumArchiveBytes else { throw StorageError.oversizedArchive }
        let json = try JSONSerialization.jsonObject(with: data)
        guard !hasPathFields(json) else { throw StorageError.unsafePath }
        let backup = try JSONDecoder().decode(VisitBackup.self, from: data)
        try backup.validate()
        return backup
    }

    public func encoded() throws -> Data {
        try validate()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let data = try encoder.encode(self)
        guard data.count <= Self.maximumArchiveBytes else { throw StorageError.oversizedArchive }
        return data
    }

    func validate() throws {
        guard version == Self.currentVersion, assets.count <= Self.maximumAssets else { throw StorageError.invalidData }
        try validateBackupVisit(visit)

        var ids = Set([visit.id])
        ids.formUnion(visit.stops.map(\.id))
        var totalBytes = 0
        for asset in assets {
            guard validID(asset.id), ids.insert(asset.id).inserted,
                  asset.stopID.map(validID) != false,
                  asset.stopID.map({ stopID in visit.stops.contains(where: { $0.id == stopID }) }) ?? true,
                  !asset.data.isEmpty, Self.matches(asset.data, asset.type) else { throw StorageError.invalidData }
            guard asset.data.count <= VisitStore.maximumAssetBytes else { throw StorageError.oversizedAsset }
            totalBytes += asset.data.count
            guard totalBytes <= Self.maximumTotalAssetBytes else { throw StorageError.oversizedArchive }
            guard (asset.width == nil) == (asset.height == nil) else { throw StorageError.invalidData }
            if let width = asset.width, let height = asset.height {
                guard width.isFinite, height.isFinite, width > 0, height > 0,
                      width <= 100_000, height <= 100_000 else { throw StorageError.invalidData }
            }
        }

        if let floorPlan {
            guard (0..<100).contains(floorPlan.page), floorPlan.width.isFinite, floorPlan.height.isFinite,
                  floorPlan.width > 0, floorPlan.height > 0, floorPlan.width <= 100_000, floorPlan.height <= 100_000,
                  let asset = assets.first(where: { $0.id == floorPlan.attachmentID }),
                  asset.stopID == nil,
                  asset.type == .pdf || floorPlan.page == 0 else { throw StorageError.invalidData }
            if asset.type != .pdf {
                guard asset.width == floorPlan.width, asset.height == floorPlan.height else { throw StorageError.invalidData }
            }
        }
    }

    private static func matches(_ data: Data, _ type: AssetType) -> Bool {
        switch type {
        case .pdf: data.starts(with: Array("%PDF-".utf8))
        case .png: data.starts(with: [137, 80, 78, 71, 13, 10, 26, 10])
        case .jpeg: data.starts(with: [255, 216, 255])
        }
    }

    private static func hasPathFields(_ value: Any) -> Bool {
        if let object = value as? [String: Any] {
            for (key, child) in object {
                if ["filename", "path", "filepath", "assetpath", "url", "uri"].contains(key.lowercased()) ||
                    hasPathFields(child) { return true }
            }
        } else if let values = value as? [Any] {
            return values.contains(where: hasPathFields)
        }
        return false
    }
}

public enum VisitCSV {
    public static func data(for visit: Visit) throws -> Data {
        try validateBackupVisit(visit)
        var rows = ["position,id,title,priority,state,viewed_at,note"]
        for (index, stop) in visit.stops.enumerated() {
            let row = [
                String(index + 1),
                stop.id,
                safeText(stop.title),
                stop.priority.rawValue,
                stop.state.rawValue,
                stop.viewedAt.map { String($0) } ?? "",
                safeText(stop.note)
            ].map(quote).joined(separator: ",")
            rows.append(row)
        }
        return Data((rows.joined(separator: "\r\n") + "\r\n").utf8)
    }

    private static func safeText(_ value: String) -> String {
        let first = value.first(where: { !$0.isWhitespace })
        if first.map({ "=+-@".contains($0) }) == true {
            return "'" + value
        }
        return value
    }

    private static func quote(_ value: String) -> String {
        "\"" + value.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }
}
