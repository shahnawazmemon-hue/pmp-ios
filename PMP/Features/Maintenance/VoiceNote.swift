import AVFoundation
import SwiftUI

/// Records a short voice note to a temporary file, which is deleted as soon as it has been read into memory.
@Observable
final class VoiceRecorder {
    static let longest: TimeInterval = 120

    private(set) var seconds = 0
    private(set) var recording = false
    private var recorder: AVAudioRecorder?

    enum Problem: LocalizedError {
        case notAllowed, failed
        var errorDescription: String? {
            switch self {
            case .notAllowed: "Allow the microphone in Settings to say it out loud, or type it below."
            case .failed: "The recording did not work. Try again, or type it below."
            }
        }
    }

    func start() async throws {
        guard await AVAudioApplication.requestRecordPermission() else { throw Problem.notAllowed }
        let url = FileManager.default.temporaryDirectory.appending(path: "voice-\(UUID().uuidString).m4a")
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.record, mode: .default)
            try session.setActive(true)
            // Speech, small: a minute is about a quarter of a megabyte
            let r = try AVAudioRecorder(url: url, settings: [
                AVFormatIDKey: Int(kAudioFormatMPEG4AAC), AVSampleRateKey: 16_000, AVNumberOfChannelsKey: 1,
                AVEncoderBitRateKey: 32_000,
            ])
            guard r.record(forDuration: Self.longest) else { throw Problem.failed }
            recorder = r
            seconds = 0
            recording = true
        } catch {
            stopSession()
            throw Problem.failed
        }
    }

    /// Counts until it is stopped, runs out of time, or is cut off (a phone call); true when it ended by itself.
    func wait() async -> Bool {
        while recording {
            try? await Task.sleep(for: .milliseconds(500))
            if Task.isCancelled { return false }
            guard let recorder, recording else { return false }
            if !recorder.isRecording { return true }
            seconds = Int(recorder.currentTime)
        }
        return false
    }

    /// The recording, once; the file is gone afterwards.
    func finish() -> Data? {
        guard let recorder else { return nil }
        recorder.stop()
        let data = try? Data(contentsOf: recorder.url)
        cancel()
        return data
    }

    func cancel() {
        guard let recorder else { return }
        recorder.stop()
        recorder.deleteRecording()
        self.recorder = nil
        recording = false
        stopSession()
    }

    private func stopSession() {
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
}

/// Says the problem out loud, in any language: it fills in the form to check, and sends nothing.
struct VoiceNoteSection: View {
    @Environment(AppModel.self) private var model
    /// Kept by the form, so scrolling this section away doesn't end the recording; the form cancels it when closed.
    let recorder: VoiceRecorder
    let leaseId: String?
    let propertyId: String?
    let onDraft: (VoiceDraft) -> Void

    @State private var reading = false
    @State private var heard: String?
    @State private var error: String?

    var body: some View {
        Section {
            if recorder.recording {
                Button("Stop (\(Self.clock(recorder.seconds)))", systemImage: "stop.circle.fill", role: .destructive) {
                    Task { await read() }
                }
            } else {
                Button(reading ? "Listening to it…" : "Say it instead", systemImage: "mic") { Task { await record() } }
                    .disabled(reading)
            }
            if let heard { Text("Heard: “\(heard)”").font(.subheadline) }
            if let error { Text(error).font(.subheadline).foregroundStyle(.red) }
        } footer: {
            Text(heard == nil ? "Say what's wrong and where, in any language. The recording fills in the form and isn't kept."
                 : "Check the form below before sending it.")
        }
    }

    static func clock(_ seconds: Int) -> String { "\(seconds / 60):" + String(format: "%02d", seconds % 60) }

    private func record() async {
        error = nil
        heard = nil
        do {
            try await recorder.start()
            if await recorder.wait() { await read() }
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func read() async {
        guard let audio = recorder.finish(), !audio.isEmpty else {
            error = VoiceRecorder.Problem.failed.localizedDescription
            return
        }
        reading = true
        defer { reading = false }
        do {
            let draft = try await model.service.voiceRepair(audio, leaseId: leaseId, propertyId: propertyId)
            heard = draft.transcript
            onDraft(draft)
        } catch {
            self.error = AppModel.describe(error)
        }
    }
}
