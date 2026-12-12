import SwiftUI
import PDFKit
import PhotosUI
import ImageIO
import UniformTypeIdentifiers
import ExhibitTrailKit

private enum ImportPurpose: Equatable {
    case map
    case backup
}

struct ContentView: View {
    let store: VisitStore?
    @AppStorage("exhibitTrail.activeVisitID") private var activeVisitID = ""
    @State private var visit: Visit?
    @State private var workspacePanel: WorkspacePanel = .visit
    @State private var plan: FloorPlan?
    @State private var image: UIImage?
    @State private var importing = false
    @State private var importPurpose: ImportPurpose = .map
    @State private var includeBackupAssets = false
    @State private var jsonShareURL: URL?
    @State private var csvShareURL: URL?
    @State private var pendingRestore: VisitBackup?
    @State private var restoreWouldReplace = false
    @State private var errorText: String?
    @State private var zoom: CGFloat = 1
    @State private var name = ""
    @State private var note = ""
    @State private var priority: Priority = .interested
    @State private var selectedID: String?
    @State private var photoItem: PhotosPickerItem?
    @State private var stopAttachments: [Attachment] = []
    @State private var photoPreviews: [String: UIImage] = [:]
    @State private var pendingDeleteID: String?
    @State private var pdfData: Data?
    @State private var page = 0
    @State private var pageCount = 0
    @FocusState private var nameFocused: Bool
    @State private var saveTask: Task<Void, Never>?
    @Environment(\.scenePhase) private var scenePhase
    @State private var paceNow = Date()

    private var restoreDescription: String {
        guard let backup = pendingRestore else { return "" }
        let preview = backup.preview
        let action = restoreWouldReplace ? "This replaces the visit with the same ID." :
            "This adds the visit and makes it active on this device."
        let assets = preview.includesAssets ?
            " It contains \(preview.assetCount) copied asset(s)." : " It contains no copied map or photo assets."
        let rights = preview.includesFloorPlan ? " Only restore/share a floor plan you have rights to use." : ""
        return "\(preview.title) · \(preview.stopCount) stops. \(action)\(assets)\(rights)"
    }

    var body: some View {
        NavigationStack {
            ExhibitWorkspaceLayout(selection: $workspacePanel) {
                List {
                if let visit {
                    if workspacePanel == .visit {
                    Section("Visit pace — your estimates, not travel times") {
                        Toggle("Set departure deadline", isOn: Binding(
                            get: { self.visit?.departureAt != nil },
                            set: { enabled in
                                self.visit?.departureAt = enabled ? Date().addingTimeInterval(2 * 3600).timeIntervalSince1970 : nil
                                paceNow = Date(); save()
                            }))
                        if let departure = visit.departureAt {
                            DatePicker("Departure", selection: Binding(
                                get: { Date(timeIntervalSince1970: self.visit?.departureAt ?? departure) },
                                set: { self.visit?.departureAt = $0.timeIntervalSince1970; paceNow = Date(); save() }),
                                displayedComponents: [.date, .hourAndMinute])
                            Stepper("Minutes per stop: \(visit.minutesPerStop)", value: Binding(
                                get: { self.visit?.minutesPerStop ?? 10 },
                                set: { self.visit?.minutesPerStop = $0; save() }), in: 1...240)
                            Stepper("Transition buffer per stop: \(visit.transitionMinutes) minutes", value: Binding(
                                get: { self.visit?.transitionMinutes ?? 5 },
                                set: { self.visit?.transitionMinutes = $0; save() }), in: 0...240)
                            if let pace = VisitPace.evaluate(visit, at: paceNow) {
                                Text("\(pace.unviewedCount) stops left · \(Int(pace.estimatedSeconds / 60)) minutes estimated from your inputs")
                                    .accessibilityIdentifier("pace.estimate")
                                Text(pace.isOverdue ? "Overdue by \(Int(ceil(-pace.budgetSeconds / 60))) minutes" :
                                     "\(Int(floor(pace.budgetSeconds / 60))) minutes spare")
                                    .font(.headline)
                                    .foregroundStyle(pace.isOverdue ? Color.red : Color.primary)
                                    .accessibilityIdentifier("pace.budget")
                                Text("No inferred transit, venue hours, or route guidance. Updates while app is open.")
                                    .font(.footnote).foregroundStyle(.secondary)
                            }
                        }
                    }
                    }
                    if workspacePanel == .map {
                    Section("Floor plan") {
                        if let plan, let image {
                            ScrollView([.horizontal, .vertical]) {
                                let width = 300.0 * zoom
                                let height = width * CGFloat(plan.height / plan.width)
                                ZStack(alignment: .topLeading) {
                                        Image(uiImage: image).resizable().frame(width: width, height: height)
                                        ForEach(Array(visit.stops.enumerated()), id: \.element.id) { index, stop in
                                            if let pin = stop.pin {
                                                Button { select(stop) } label: {
                                                    Text("\(index + 1)").font(.headline).frame(width: 44, height: 44)
                                                        .background(.blue, in: Circle()).foregroundStyle(.white)
                                                }
                                                .position(x: min(max(pin.x * width, 22), max(width - 22, 22)),
                                                          y: min(max(pin.y * height, 22), max(height - 22, 22)))
                                                .accessibilityLabel("Pin \(index + 1), \(stop.title)")
                                            }
                                        }
                                    }
                                    .frame(width: width, height: height)
                                    .contentShape(Rectangle())
                                    .onTapGesture { location in
                                        guard let pin = MapCoordinate.pin(x: Double(location.x), y: Double(location.y), width: Double(width), height: Double(height)) else { return }
                                        if let selectedID, let index = self.visit?.stops.firstIndex(where: { $0.id == selectedID }) {
                                            self.visit?.stops[index].pin = pin
                                        } else {
                                            self.visit?.stops.append(Stop(title: "Stop \(visit.stops.count + 1)", pin: pin))
                                        }
                                        save()
                                    }
                            }
                            .frame(height: 320)
                            Text("Floor plan, page \(plan.page + 1). The ordered stop list below lets you select, reorder and remove stops without gestures.")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                            HStack {
                                Button("Zoom out") { zoom = max(1, zoom / 1.5) }
                                Button("Zoom in") { zoom = min(4, zoom * 1.5) }
                                Text("Zoom: \(Int(zoom * 100))%")
                                    .accessibilityIdentifier("map.zoomLevel")
                            }
                        } else {
                            Text("Import a floor plan you own or have permission to use.")
                        }
                        Button("Import image or PDF") { beginImport(.map) }
                        #if DEBUG
                        if MapFixture.enabled {
                            Button("Import test fixture map") { Task { await importFixture() } }
                                .accessibilityIdentifier("map.fixture")
                        }
                        #endif
                        if let pdfData, pageCount > 1 {
                            Stepper("PDF page \(page + 1) of \(pageCount)", value: $page, in: 0...(pageCount - 1))
                            Button("Use selected page") { Task { await usePage(pdfData, page: page) } }
                        }
                    }
                    }
                    if workspacePanel == .visit {
                    Section("Ordered stops — select, then tap map to position") {
                        if let selectedID, let index = visit.stops.firstIndex(where: { $0.id == selectedID }), plan != nil {
                            Button("Place selected stop at map center") {
                                self.visit?.stops[index].pin = Pin(x: 0.5, y: 0.5)
                                save()
                            }
                            if visit.stops[index].pin != nil {
                                Slider(value: Binding(
                                    get: { self.visit?.stops.first(where: { $0.id == selectedID })?.pin?.x ?? 0.5 },
                                    set: { value in
                                        guard let i = self.visit?.stops.firstIndex(where: { $0.id == selectedID }) else { return }
                                        self.visit?.stops[i].pin?.x = value; save()
                                    }
                                ), in: 0...1)
                                .accessibilityLabel("Horizontal map position")
                                Slider(value: Binding(
                                    get: { self.visit?.stops.first(where: { $0.id == selectedID })?.pin?.y ?? 0.5 },
                                    set: { value in
                                        guard let i = self.visit?.stops.firstIndex(where: { $0.id == selectedID }) else { return }
                                        self.visit?.stops[i].pin?.y = value; save()
                                    }
                                ), in: 0...1)
                                .accessibilityLabel("Vertical map position")
                            }
                            Button("New stop") {
                                self.selectedID = nil; name = ""; note = ""; priority = .interested
                                stopAttachments = []; photoPreviews = []; nameFocused = false
                            }
                        }
                        TextField("Exhibit name", text: $name).accessibilityIdentifier("stop.name")
                            .focused($nameFocused)
                        Picker("Priority", selection: $priority) {
                            Text("Must-see").tag(Priority.mustSee)
                            Text("Interested").tag(Priority.interested)
                            Text("Bonus").tag(Priority.bonus)
                        }
                        if let selectedID, let index = visit.stops.firstIndex(where: { $0.id == selectedID }) {
                            Text("Private exhibit notes")
                                .font(.headline)
                            TextEditor(text: $note)
                                .frame(minHeight: 100)
                                .accessibilityLabel("Private exhibit notes")
                                .accessibilityIdentifier("stop.note")
                            Button(visit.stops[index].state == .viewed ? "Undo viewed" : "Mark viewed") {
                                guard let current = self.visit?.stops.firstIndex(where: { $0.id == selectedID }) else { return }
                                self.visit?.stops[current].note = note
                                let wasViewed = self.visit?.stops[current].state == .viewed
                                self.visit?.stops[current].state = wasViewed ? .unviewed : .viewed
                                self.visit?.stops[current].viewedAt = wasViewed ? nil : Date().timeIntervalSince1970
                                save()
                            }
                            .accessibilityIdentifier("stop.toggleViewed")
                            PhotosPicker(selection: $photoItem, matching: .images) {
                                Label("Add a private photo", systemImage: "photo")
                            }
                            .accessibilityIdentifier("stop.addPhoto")
                            ForEach(stopAttachments, id: \.id) { attachment in
                                HStack {
                                    if let preview = photoPreviews[attachment.id] {
                                        Image(uiImage: preview)
                                            .resizable()
                                            .scaledToFit()
                                            .frame(maxWidth: 96, maxHeight: 72)
                                    }
                                    Text("Attached photo")
                                    Spacer()
                                    Button("Remove photo") { Task { await removePhoto(attachment.id) } }
                                        .accessibilityLabel("Remove attached photo")
                                }
                            }
                            Button("Delete stop", role: .destructive) { pendingDeleteID = selectedID }
                                .accessibilityIdentifier("stop.delete")
                        }
                        Button(selectedID == nil ? "Add unpinned stop" : "Save stop") {
                            let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
                            if let selectedID, let index = self.visit?.stops.firstIndex(where: { $0.id == selectedID }) {
                                self.visit?.stops[index].title = trimmed
                                self.visit?.stops[index].priority = priority
                                self.visit?.stops[index].note = note
                            } else {
                                self.visit?.stops.append(Stop(title: trimmed, priority: priority))
                            }
                            selectedID = nil; name = ""; note = ""; stopAttachments = []; photoPreviews = []
                            nameFocused = false; save()
                        }
                        .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        ForEach(Array(visit.stops.enumerated()), id: \.element.id) { index, stop in
                            HStack {
                                Button("\(index + 1). \(stop.title), \(stop.priority.rawValue), \(stop.state.rawValue)\(stop.pin == nil ? ", unpinned" : ", pinned")") { select(stop) }
                                Spacer()
                                if index > 0 { Button("Move up \(stop.title)") { move(index, index - 1) } }
                                if index + 1 < visit.stops.count { Button("Move down \(stop.title)") { move(index, index + 1) } }
                            }
                            .buttonStyle(.borderless)
                        }
                    }
                    Section("Backup & export") {
                        Toggle("Include floor plan and photos", isOn: $includeBackupAssets)
                        if includeBackupAssets {
                            Text(plan == nil
                                 ? "Photo copies are included only when this option is on."
                                 : "Only export maps you own or have permission to share. Photo copies are included only when this option is on.")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                        Button("Prepare JSON backup") { Task { await exportBackup() } }
                        if let jsonShareURL {
                            ShareLink(item: jsonShareURL) {
                                Label("Share JSON backup", systemImage: "square.and.arrow.up")
                            }
                        }
                        Button("Prepare CSV summary") { Task { await exportCSV() } }
                        Text("CSV contains exhibit names, viewing state, timestamps, and private notes.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                        if let csvShareURL {
                            ShareLink(item: csvShareURL) {
                                Label("Share CSV summary", systemImage: "square.and.arrow.up")
                            }
                        }
                        Button("Restore JSON backup") { beginImport(.backup) }
                    }
                    }
                } else {
                    Button("Start local visit") {
                        let newVisit = Visit(title: "My visit")
                        visit = newVisit; activeVisitID = newVisit.id; save()
                    }
                        .disabled(store == nil)
                }
                if let errorText { Text(errorText).foregroundStyle(.red).accessibilityIdentifier("visit.error") }
                }
            .navigationTitle("Exhibit Trail")
            .fileImporter(isPresented: $importing,
                          allowedContentTypes: importPurpose == .map ? [.png, .jpeg, .pdf] : [.json]) { result in
                switch result {
                case .success(let url):
                    if importPurpose == .map { Task { await importPlan(url) } }
                    else { Task { await previewRestore(url) } }
                case .failure(let error): errorText = error.localizedDescription
                }
            }
            .onChange(of: photoItem) { _, item in
                guard let item else { return }
                Task { await addPhoto(item) }
            }
            .confirmationDialog("Delete this stop and its attached photos?", isPresented: Binding(
                get: { pendingDeleteID != nil },
                set: { if !$0 { pendingDeleteID = nil } }
            ), titleVisibility: .visible) {
                Button("Delete stop and photos", role: .destructive) { deleteSelectedStop() }
                Button("Cancel", role: .cancel) { pendingDeleteID = nil }
            }
            .alert("Restore backup?", isPresented: Binding(
                get: { pendingRestore != nil },
                set: { if !$0 { pendingRestore = nil } }
            )) {
                if restoreWouldReplace {
                    Button("Replace visit", role: .destructive) { Task { await applyRestore() } }
                } else {
                    Button("Restore visit") { Task { await applyRestore() } }
                }
                Button("Cancel", role: .cancel) { pendingRestore = nil }
            } message: {
                Text(restoreDescription)
            }
            .task(id: store != nil) { await load() }
            // Foreground-only pacing: wall-clock sleep, so background resume and user
            // wall-clock changes recompute on the next tick without timers or alarms.
            .task(id: scenePhase) {
                while !Task.isCancelled {
                    paceNow = Date()
                    try? await Task.sleep(for: .seconds(30))
                }
                }
            }
        }
    }

    private func select(_ stop: Stop) {
        selectedID = stop.id; name = stop.title; note = stop.note; priority = stop.priority
        stopAttachments = []; photoPreviews = []
        Task { await loadStopAttachments(stopID: stop.id) }
    }
    private func beginImport(_ purpose: ImportPurpose) {
        importPurpose = purpose
        importing = true
    }
    private func previewRestore(_ url: URL) async {
        guard let store else { return }
        let granted = url.startAccessingSecurityScopedResource()
        defer { if granted { url.stopAccessingSecurityScopedResource() } }
        do {
            let values = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
            guard values.isRegularFile == true, let size = values.fileSize,
                  size > 0, size <= VisitBackup.maximumArchiveBytes else { throw StorageError.oversizedArchive }
            let input = try FileHandle(forReadingFrom: url)
            defer { try? input.close() }
            var data = Data()
            while let chunk = try input.read(upToCount: min(65_536, VisitBackup.maximumArchiveBytes + 1 - data.count)),
                  !chunk.isEmpty {
                data.append(chunk)
                guard data.count <= VisitBackup.maximumArchiveBytes else { throw StorageError.oversizedArchive }
            }
            guard data.count == size else { throw StorageError.invalidData }
            let backup = try VisitBackup.decode(data)
            let storedVisits = try await store.visits()
            let exists = storedVisits.contains { $0.id == backup.visit.id }
            pendingRestore = backup
            restoreWouldReplace = exists
            errorText = nil
        } catch { errorText = error.localizedDescription }
    }
    private func applyRestore() async {
        guard let store, let backup = pendingRestore else { return }
        do {
            await flushSave()
            try await store.restore(backup, replacingExisting: restoreWouldReplace)
            activeVisitID = backup.visit.id
            visit = backup.visit
            selectedID = nil; name = ""; note = ""; stopAttachments = []; photoPreviews = []
            zoom = 1
            if let restoredPlan = backup.floorPlan {
                let data = try await store.attachmentData(id: restoredPlan.attachmentID)
                let rendered = try render(data, page: restoredPlan.page)
                plan = restoredPlan; image = rendered.image
                if data.starts(with: Array("%PDF-".utf8)) {
                    pdfData = data; pageCount = try validPDF(data).pageCount; page = restoredPlan.page
                } else {
                    pdfData = nil; pageCount = 0; page = 0
                }
            } else {
                plan = nil; image = nil; pdfData = nil; pageCount = 0; page = 0
            }
            pendingRestore = nil
            errorText = nil
        } catch { errorText = error.localizedDescription }
    }
    private func persistCurrentVisit() async throws -> Visit {
        guard let store, var snapshot = visit else { throw StorageError.invalidData }
        await flushSave()
        if let selectedID, let index = snapshot.stops.firstIndex(where: { $0.id == selectedID }) {
            snapshot.stops[index].title = name.trimmingCharacters(in: .whitespacesAndNewlines)
            snapshot.stops[index].priority = priority
            snapshot.stops[index].note = note
        }
        try await store.save(snapshot)
        visit = snapshot
        return snapshot
    }
    private func exportBackup() async {
        guard let store else { return }
        do {
            let current = try await persistCurrentVisit()
            let backup = try await store.makeBackup(visitID: current.id, includingAssets: includeBackupAssets)
            let data = try backup.encoded()
            let destination = FileManager.default.temporaryDirectory
                .appendingPathComponent("ExhibitTrail-\(UUID().uuidString).json")
            try data.write(to: destination, options: .atomic)
            jsonShareURL = destination
            errorText = nil
        } catch { errorText = error.localizedDescription }
    }
    private func exportCSV() async {
        do {
            let current = try await persistCurrentVisit()
            let data = try VisitCSV.data(for: current)
            let destination = FileManager.default.temporaryDirectory
                .appendingPathComponent("ExhibitTrail-\(UUID().uuidString).csv")
            try data.write(to: destination, options: .atomic)
            csvShareURL = destination
            errorText = nil
        } catch { errorText = error.localizedDescription }
    }
    private func loadStopAttachments(stopID: String) async {
        guard let store, let visit else { return }
        do {
            let attachments = try await store.attachments(visitID: visit.id).filter { $0.stopID == stopID && ($0.type == .jpeg || $0.type == .png) }
            var previews: [String: UIImage] = [:]
            for attachment in attachments {
                if let image = UIImage(data: try await store.attachmentData(id: attachment.id)) {
                    previews[attachment.id] = image
                }
            }
            guard selectedID == stopID else { return }
            stopAttachments = attachments; photoPreviews = previews
        } catch { errorText = error.localizedDescription }
    }
    private func addPhoto(_ item: PhotosPickerItem) async {
        defer { photoItem = nil }
        guard let store, let visit, let stopID = selectedID else { return }
        do {
            guard let source = try await item.loadTransferable(type: Data.self),
                  !source.isEmpty else { throw StorageError.invalidData }
            guard source.count <= VisitStore.maximumAssetBytes else { throw StorageError.oversizedAsset }
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 4096,
                kCGImageSourceShouldCacheImmediately: true
            ]
            guard let imageSource = CGImageSourceCreateWithData(source as CFData, nil),
                  let thumbnail = CGImageSourceCreateThumbnailAtIndex(imageSource, 0, options as CFDictionary) else {
                throw StorageError.invalidData
            }
            let decoded = UIImage(cgImage: thumbnail)
            let width = Double(decoded.size.width * decoded.scale)
            let height = Double(decoded.size.height * decoded.scale)
            guard width.isFinite, height.isFinite, width > 0, height > 0,
                  width <= 10_000, height <= 10_000, width * height <= 25_000_000,
                  // Re-encoding picker pixels intentionally drops source EXIF/location metadata.
                  let data = decoded.jpegData(compressionQuality: 0.9),
                  !data.isEmpty, data.count <= VisitStore.maximumAssetBytes else { throw StorageError.oversizedAsset }
            let temporary = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try data.write(to: temporary, options: .atomic)
            defer { try? FileManager.default.removeItem(at: temporary) }
            let attachment = try await store.importAsset(from: temporary, visitID: visit.id, stopID: stopID,
                                                          type: .jpeg, width: width, height: height)
            guard selectedID == stopID else { return }
            stopAttachments.append(attachment)
            photoPreviews[attachment.id] = UIImage(data: data)
            errorText = nil
        } catch { errorText = error.localizedDescription }
    }
    private func removePhoto(_ id: String) async {
        guard let store else { return }
        do {
            try await store.deleteAttachment(id: id)
            stopAttachments.removeAll { $0.id == id }
            photoPreviews[id] = nil
        } catch { errorText = error.localizedDescription }
    }
    private func deleteSelectedStop() {
        guard let pendingDeleteID, let visit,
              let index = visit.stops.firstIndex(where: { $0.id == pendingDeleteID }) else {
            self.pendingDeleteID = nil
            return
        }
        self.visit?.stops.remove(at: index)
        self.pendingDeleteID = nil
        selectedID = nil; name = ""; note = ""; stopAttachments = []; photoPreviews = []
        save()
    }
    #if DEBUG
    private func importFixture() async {
        do { pdfData = nil; pageCount = 0; try await persist(MapFixture.pngData(), page: 0) }
        catch { errorText = error.localizedDescription }
    }
    #endif
    private func save() {
        guard let store, let visit else { return }
        // Snapshot the value; Swift 6 forbids escaping mutable @State into a Task.
        let snapshot = visit
        // Chain on the previous write so overlapping edits commit in order.
        let previous = saveTask
        saveTask = Task {
            await previous?.value
            do { try await store.save(snapshot); errorText = nil } catch { errorText = error.localizedDescription }
        }
    }
    private func flushSave() async {
        let pending = saveTask
        saveTask = nil
        await pending?.value
    }
    private func move(_ from: Int, _ to: Int) {
        visit?.stops.swapAt(from, to)
        save()
    }
    private func load() async {
        guard let store else { return }
        do {
            let storedVisits = try await store.visits()
            visit = storedVisits.first(where: { $0.id == activeVisitID }) ?? storedVisits.first
            if let visit {
                activeVisitID = visit.id
                plan = try await store.floorPlan(visitID: visit.id)
                if let plan {
                    let data = try await store.attachmentData(id: plan.attachmentID)
                    image = try render(data, page: plan.page).image
                    if data.starts(with: Array("%PDF-".utf8)) {
                        pdfData = data; pageCount = try validPDF(data).pageCount; page = plan.page
                    }
                }
            }
        } catch { errorText = error.localizedDescription }
    }
    private func importPlan(_ url: URL) async {
        guard let store, visit != nil else { return }
        let granted = url.startAccessingSecurityScopedResource()
        defer { if granted { url.stopAccessingSecurityScopedResource() } }
        do {
            let size = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
            guard size.isRegularFile == true, let bytes = size.fileSize,
                  bytes > 0, bytes <= VisitStore.maximumAssetBytes else { throw StorageError.oversizedAsset }
            let input = try FileHandle(forReadingFrom: url)
            defer { try? input.close() }
            var data = Data()
            while let chunk = try input.read(upToCount: min(65536, VisitStore.maximumAssetBytes + 1 - data.count)), !chunk.isEmpty {
                data.append(chunk)
                guard data.count <= VisitStore.maximumAssetBytes else { throw StorageError.oversizedAsset }
            }
            guard data.count == bytes else { throw StorageError.invalidData }
            if data.starts(with: Array("%PDF-".utf8)) {
                let pdf = try validPDF(data)
                pdfData = data; pageCount = pdf.pageCount; page = 0
            } else {
                pdfData = nil; pageCount = 0
            }
            try await persist(data, page: 0)
        } catch { errorText = error.localizedDescription }
    }
    private func usePage(_ data: Data, page: Int) async {
        guard let store, let visit, let plan else { return }
        await flushSave()
        do {
            let drawn = try render(data, page: page)
            let next = FloorPlan(attachmentID: plan.attachmentID, page: page, width: drawn.width, height: drawn.height)
            try await store.setFloorPlan(next, visitID: visit.id)
            self.plan = next; image = drawn.image; zoom = 1; errorText = nil
        } catch { errorText = error.localizedDescription }
    }
    private func persist(_ data: Data, page: Int) async throws {
        guard let visit, let store else { throw StorageError.invalidData }
        await flushSave()
        let drawn = try render(data, page: page)
        let type: AssetType = data.starts(with: Array("%PDF-".utf8)) ? .pdf :
            data.starts(with: [137,80,78,71,13,10,26,10]) ? .png : .jpeg
        // Provider URL is never persisted. Controlled app-owned temporary copy passes store path checks.
        let temporary = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try data.write(to: temporary, options: .atomic)
        defer { try? FileManager.default.removeItem(at: temporary) }
        let asset = try await store.importAsset(from: temporary, visitID: visit.id, type: type,
                                               width: drawn.width, height: drawn.height)
        let next = FloorPlan(attachmentID: asset.id, page: page, width: drawn.width, height: drawn.height)
        do { try await store.setFloorPlan(next, visitID: visit.id) }
        catch { try? await store.deleteAttachment(id: asset.id); throw error }
        let previous = plan?.attachmentID
        plan = next; image = drawn.image; zoom = 1
        if let previous, previous != asset.id {
            do { try await store.deleteAttachment(id: previous) }
            catch { errorText = "New map saved, but old copy could not be removed: \(error.localizedDescription)"; return }
        }
        errorText = nil
    }
    private func validPDF(_ data: Data) throws -> PDFDocument {
        guard let pdf = PDFDocument(data: data), (1...100).contains(pdf.pageCount), !pdf.isEncrypted else { throw StorageError.invalidData }
        return pdf
    }
    private func render(_ data: Data, page: Int) throws -> (image: UIImage, width: Double, height: Double) {
        guard !data.isEmpty, data.count <= VisitStore.maximumAssetBytes else { throw StorageError.oversizedAsset }
        if data.starts(with: Array("%PDF-".utf8)) {
            let pdf = try validPDF(data)
            guard (0..<pdf.pageCount).contains(page), let sheet = pdf.page(at: page) else { throw StorageError.invalidData }
            let bounds = sheet.bounds(for: .cropBox)
            guard bounds.minX.isFinite, bounds.minY.isFinite else { throw StorageError.invalidData }
            let width = Double(bounds.width), height = Double(bounds.height)
            guard width.isFinite, height.isFinite, width > 0, height > 0,
                  width <= 10_000, height <= 10_000, width * height <= 25_000_000 else { throw StorageError.invalidData }
            let scale = min(1, 4096 / max(width, height))
            return (sheet.thumbnail(of: CGSize(width: width * scale, height: height * scale), for: .cropBox), width, height)
        }
        guard data.starts(with: [137,80,78,71,13,10,26,10]) || data.starts(with: [255,216,255]),
              let image = UIImage(data: data) else { throw StorageError.invalidData }
        let width = Double(image.size.width), height = Double(image.size.height)
        guard width.isFinite, height.isFinite, width > 0, height > 0,
              width <= 10_000, height <= 10_000, width * height <= 25_000_000 else { throw StorageError.invalidData }
        return (image, width, height)
    }
}
