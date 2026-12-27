import PhotosUI
import SwiftUI

/// A walk through the home at move-in or move-out: photos of each room, so its state is on record.
/// Once completed, nothing can be changed; the manager compares move-in with move-out at the end.
struct InspectionView: View {
    @Environment(AppModel.self) private var model
    let lease: Lease
    let kind: String              // MOVE_IN, MOVE_OUT

    @State private var inspection: Inspection?
    @State private var loading = true
    @State private var room = "Kitchen"
    @State private var customRoom = ""
    @State private var note = ""
    @State private var picked: [PhotosPickerItem] = []
    @State private var busy = false
    @State private var error: String?
    @State private var confirmComplete = false

    private let rooms = ["Kitchen", "Living room", "Bedroom 1", "Bedroom 2", "Bathroom", "Hallway", "Outside", "Other…"]
    private var title: String { kind == "MOVE_IN" ? "Move-in photos" : "Move-out photos" }
    private var roomName: String {
        room == "Other…" ? customRoom.trimmingCharacters(in: .whitespacesAndNewlines) : room
    }

    var body: some View {
        List {
            Section {
                Text(kind == "MOVE_IN"
                     ? "Photograph each room as you find it, especially anything already marked or broken. It protects your deposit."
                     : "Photograph each room as you leave it. Your manager compares these with the move-in photos.")
                    .font(.footnote).foregroundStyle(.secondary)
                if let completedAt = inspection?.completedAt {
                    Label("Completed \(Format.dateTime(completedAt))", systemImage: "checkmark.seal.fill").foregroundStyle(.green)
                }
            }
            ForEach(inspection?.rooms ?? [], id: \.name) { entry in
                Section(entry.name) {
                    ScrollView(.horizontal) {
                        HStack {
                            ForEach(entry.photos, id: \.documentId) { photo in
                                InspectionThumb(documentId: photo.documentId)
                                    .contextMenu {
                                        if inspection?.completed == false {
                                            Button("Remove", systemImage: "trash", role: .destructive) {
                                                Task { await remove(photo) }
                                            }
                                        }
                                    }
                            }
                        }
                    }
                    ForEach(entry.photos.compactMap(\.note), id: \.self) { Text($0).font(.footnote) }
                }
            }
            if inspection?.completed != true {
                Section("Add photos") {
                    Picker("Room", selection: $room) {
                        ForEach(rooms, id: \.self) { Text($0) }
                    }
                    if room == "Other…" {
                        TextField("Which room?", text: $customRoom)
                    }
                    TextField("Anything to note? (optional)", text: $note, axis: .vertical)
                    if busy {
                        HStack { ProgressView(); Text("Adding…").foregroundStyle(.secondary) }
                    } else {
                        // Worked out here: the picker's label is made outside the main actor
                        let place = roomName.isEmpty ? "room" : roomName.lowercased()
                        PhotosPicker(selection: $picked, maxSelectionCount: 10, matching: .images) {
                            Label("Choose photos of the \(place)", systemImage: "camera")
                        }
                        .disabled(roomName.isEmpty)
                    }
                }
                if let inspection, !inspection.photos.isEmpty {
                    Section {
                        Button("Finish and lock these photos") { confirmComplete = true }
                    } footer: {
                        Text("Once finished, the photos can't be changed.")
                    }
                }
            }
            if let error {
                Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.red)
            }
        }
        .navigationTitle(title)
        .overlay { if loading { ProgressView() } }
        .task { await load() }
        .refreshable { await load() }
        .onChange(of: picked) { _, items in
            guard !items.isEmpty else { return }
            picked = []
            Task { await add(items) }
        }
        .confirmationDialog("Finish the \(title.lowercased())?", isPresented: $confirmComplete, titleVisibility: .visible) {
            Button("Finish") { Task { await complete() } }
        } message: {
            Text("The photos are locked and kept with your lease.")
        }
    }

    private func load() async {
        defer { loading = false }
        do {
            inspection = try await model.service.inspections(leaseId: lease.id).first { $0.kind == kind }
        } catch {
            self.error = AppModel.describe(error)
        }
    }

    private func add(_ items: [PhotosPickerItem]) async {
        let name = roomName
        guard !name.isEmpty else { return }
        busy = true
        error = nil
        defer { busy = false }
        let trimmed = note.trimmingCharacters(in: .whitespacesAndNewlines)
        for jpeg in await PhotoPrep.load(items) {
            do {
                inspection = try await model.service.addInspectionPhoto(jpeg, leaseId: lease.id, kind: kind, room: name,
                                                                         note: trimmed.isEmpty ? nil : trimmed)
            } catch {
                self.error = AppModel.describe(error)
                return
            }
        }
        note = ""
    }

    private func remove(_ photo: Inspection.Photo) async {
        do {
            try await model.service.removeInspectionPhoto(leaseId: lease.id, kind: kind, documentId: photo.documentId)
            await load()
        } catch {
            self.error = AppModel.describe(error)
        }
    }

    private func complete() async {
        do {
            inspection = try await model.service.completeInspection(leaseId: lease.id, kind: kind)
        } catch {
            self.error = AppModel.describe(error)
        }
    }
}

/// A small photo from an inspection; opens nothing, just shows what was taken.
struct InspectionThumb: View {
    @Environment(AppModel.self) private var model
    let documentId: String
    @State private var url: URL?

    var body: some View {
        Group {
            if let url {
                AsyncImage(url: url) { phase in
                    if case .success(let image) = phase { image.resizable().scaledToFill() } else { ProgressView() }
                }
            } else {
                ProgressView()
            }
        }
        .frame(width: 96, height: 72)
        .clipShape(.rect(cornerRadius: 8))
        .task(id: documentId) {
            // A new photo is checked for malware first: try again for a little while
            for _ in 0..<10 {
                if let link = try? await model.service.downloadLink(documentId, rendition: .thumb) { url = link.url; return }
                try? await Task.sleep(for: .seconds(3))
            }
        }
    }
}
