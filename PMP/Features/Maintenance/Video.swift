import AVFoundation
import CoreTransferable
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// A video picked from the library, copied to a temporary file (videos are too big to hold in memory
/// while picking).
nonisolated struct PickedMovie: Transferable, Sendable {
    let url: URL

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(contentType: .movie) { movie in
            SentTransferredFile(movie.url)
        } importing: { received in
            let copy = FileManager.default.temporaryDirectory
                .appendingPathComponent(UUID().uuidString)
                .appendingPathExtension(received.file.pathExtension.isEmpty ? "mov" : received.file.pathExtension)
            try FileManager.default.copyItem(at: received.file, to: copy)
            return PickedMovie(url: copy)
        }
    }
}

/// A short video of the problem, ready to send: the file, and a few still frames for the assistant
/// (which reads pictures, not video) and for the manager to glance at.
struct VideoClip: Sendable {
    /// The longest clip accepted: enough to show a leak or a noise, small enough to send on a phone.
    static let maxSeconds = 60.0

    let url: URL
    let seconds: Double
    let contentType: String
    let frames: [Data]
    let poster: Data?

    var fileName: String { "video-\(Int(Date().timeIntervalSince1970)).\(url.pathExtension.lowercased())" }

    /// Nil when the file is not a video the phone can read.
    nonisolated static func prepare(_ url: URL, frameCount: Int = 4) async -> VideoClip? {
        let asset = AVURLAsset(url: url)
        guard let duration = try? await asset.load(.duration), duration.seconds.isFinite, duration.seconds > 0 else {
            return nil
        }
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 1600, height: 1600)
        var frames: [Data] = []
        for index in 0..<frameCount {
            // Spread through the clip, skipping the very start and end
            let at = CMTimeMultiplyByFloat64(duration, multiplier: (Double(index) + 0.5) / Double(frameCount))
            if let (image, _) = try? await generator.image(at: at),
               let jpeg = UIImage(cgImage: image).jpegData(compressionQuality: 0.8) {
                frames.append(jpeg)
            }
        }
        let ext = url.pathExtension.lowercased()
        let type = ext == "mp4" || ext == "m4v" ? "video/mp4" : "video/quicktime"
        return VideoClip(url: url, seconds: duration.seconds, contentType: type, frames: frames, poster: frames.first)
    }
}

/// The clip picked but not sent yet.
struct PickedVideo: View {
    let clip: VideoClip
    let remove: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            ZStack {
                if let poster = clip.poster, let image = UIImage(data: poster) {
                    Image(uiImage: image).resizable().scaledToFill()
                } else {
                    Color.secondary.opacity(0.2)
                }
                Image(systemName: "play.fill").foregroundStyle(.white).shadow(radius: 2)
            }
            .frame(width: 72, height: 72)
            .clipShape(.rect(cornerRadius: 8))
            VStack(alignment: .leading) {
                Text("Video").font(.subheadline.weight(.semibold))
                Text("\(Int(clip.seconds.rounded())) seconds").font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Button("Remove video", systemImage: "xmark.circle.fill", action: remove)
                .labelStyle(.iconOnly).foregroundStyle(.secondary)
        }
    }
}
