import PhotosUI
import SwiftUI
import UIKit

/// Photos leave the phone as plain JPEGs, redrawn from the pixels: no location, no camera details,
/// at most 2048 px on the long side.
enum PhotoPrep {
    nonisolated static func jpeg(from data: Data, maxSide: CGFloat = 2048, quality: CGFloat = 0.8) -> Data? {
        guard let image = UIImage(data: data), image.size.width > 0, image.size.height > 0 else { return nil }
        let scale = min(1, maxSide / max(image.size.width, image.size.height))
        let size = CGSize(width: (image.size.width * scale).rounded(), height: (image.size.height * scale).rounded())
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        format.opaque = true
        // Drawing applies the orientation; the new image carries none of the original's metadata
        let redrawn = UIGraphicsImageRenderer(size: size, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }
        return redrawn.jpegData(compressionQuality: quality)
    }

    /// The picked items, ready to send; unreadable ones are skipped.
    static func load(_ items: [PhotosPickerItem]) async -> [Data] {
        var photos: [Data] = []
        for item in items {
            guard let raw = try? await item.loadTransferable(type: Data.self) else { continue }
            let jpeg = await Task.detached(priority: .userInitiated) { PhotoPrep.jpeg(from: raw) }.value
            if let jpeg { photos.append(jpeg) }
        }
        return photos
    }

    static func fileName(_ index: Int) -> String {
        "photo-\(Int(Date().timeIntervalSince1970))-\(index + 1).jpg"
    }
}

/// Photos picked but not sent yet, with a way to take one out.
struct PickedPhotos: View {
    @Binding var photos: [Data]

    var body: some View {
        if !photos.isEmpty {
            ScrollView(.horizontal) {
                HStack(spacing: 8) {
                    ForEach(photos.indices, id: \.self) { index in
                        if let image = UIImage(data: photos[index]) {
                            Image(uiImage: image)
                                .resizable().scaledToFill()
                                .frame(width: 72, height: 72).clipShape(.rect(cornerRadius: 8))
                                .overlay(alignment: .topTrailing) {
                                    Button("Remove", systemImage: "xmark.circle.fill") { photos.remove(at: index) }
                                        .labelStyle(.iconOnly).foregroundStyle(.white, .black.opacity(0.6))
                                        .padding(2)
                                }
                        }
                    }
                }
            }
            .scrollIndicators(.hidden)
        }
    }
}

/// The photos on a request, loaded from short-lived signed links; tap one to see it whole.
struct RequestPhotos: View {
    @Environment(AppModel.self) private var model
    let requestId: String
    /// Changes when photos were added, to load them again.
    var revision = 0

    @State private var photos: [Document] = []
    @State private var error: String?
    @State private var shown: Document?

    var body: some View {
        Group {
            if let error {
                Text(error).foregroundStyle(.secondary)
            } else if photos.isEmpty {
                Text("No photos").foregroundStyle(.secondary)
            } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 90), spacing: 6)], spacing: 6) {
                    ForEach(photos) { photo in
                        if photo.isReady {
                            Button { shown = photo } label: { RemotePhoto(document: photo, rendition: .thumb, fill: true) }
                                .buttonStyle(.plain)
                                .accessibilityLabel("Photo \(Format.dateTime(photo.createdAt))")
                        } else {
                            // Scanned for malware before anyone can open it: a few seconds
                            VStack(spacing: 4) {
                                ProgressView()
                                Text("Checking").font(.caption2).foregroundStyle(.secondary)
                            }
                            .frame(maxWidth: .infinity, minHeight: 90, maxHeight: 90)
                            .background(.quaternary, in: .rect(cornerRadius: 8))
                            .accessibilityLabel("Photo being checked")
                        }
                    }
                }
            }
        }
        .task(id: "\(requestId)-\(revision)") { await load() }
        .fullScreenCover(item: $shown) { photo in
            NavigationStack {
                RemotePhoto(document: photo, rendition: .display, fill: false)
                    .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { shown = nil } } }
            }
        }
    }

    private func load() async {
        // While a photo is still being checked, look again every two seconds (up to a minute)
        for _ in 0..<30 {
            do {
                photos = try await model.service.photos(ofRequest: requestId)
                error = nil
            } catch {
                self.error = AppModel.describe(error)
                return
            }
            guard photos.contains(where: { !$0.isReady }) else { return }
            try? await Task.sleep(for: .seconds(2))
            if Task.isCancelled { return }
        }
    }
}

private struct RemotePhoto: View {
    @Environment(AppModel.self) private var model
    let document: Document
    let rendition: Rendition
    let fill: Bool
    @State private var url: URL?

    var body: some View {
        Group {
            if let url {
                AsyncImage(url: url) { phase in
                    switch phase {
                    case .success(let image):
                        if fill { image.resizable().scaledToFill() } else { image.resizable().scaledToFit() }
                    case .failure:
                        Image(systemName: "photo.badge.exclamationmark").foregroundStyle(.secondary)
                    default:
                        ProgressView()
                    }
                }
            } else {
                ProgressView()
            }
        }
        .frame(minWidth: fill ? 90 : nil, maxWidth: fill ? .infinity : nil, minHeight: fill ? 90 : nil,
               maxHeight: fill ? 90 : nil)
        .clipShape(.rect(cornerRadius: fill ? 8 : 0))
        .contentShape(.rect)
        .task(id: document.id) { url = try? await model.service.downloadLink(document.id, rendition: rendition).url }
    }
}

/// Adds photos to a request that exists already.
struct AddPhotosButton: View {
    @Environment(AppModel.self) private var model
    let requestId: String
    let added: () -> Void

    @State private var picked: [PhotosPickerItem] = []
    @State private var busy = false
    @State private var error: String?

    var body: some View {
        // The picker's label is built off the main actor: hand it plain values, not the view's state
        let pickerTitle = busy ? "Sending photos…" : "Add photos"
        PhotosPicker(selection: $picked, maxSelectionCount: 6, matching: .images) {
            Label(pickerTitle, systemImage: "photo.badge.plus")
        }
        .disabled(busy)
        .onChange(of: picked) { _, items in
            guard !items.isEmpty else { return }
            Task { await send(items) }
        }
        if let error { Text(error).foregroundStyle(.red) }
    }

    private func send(_ items: [PhotosPickerItem]) async {
        busy = true
        defer { busy = false; picked = [] }
        let photos = await PhotoPrep.load(items)
        do {
            for (index, jpeg) in photos.enumerated() {
                _ = try await model.service.addPhoto(jpeg, toRequest: requestId, name: PhotoPrep.fileName(index))
            }
            error = nil
        } catch {
            self.error = AppModel.describe(error)
        }
        added()
    }
}
