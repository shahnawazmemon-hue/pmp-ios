import Foundation
import Testing
@testable import PMP

/// A repair by voice note.
struct VoiceNoteTests {

    @Test func aRecordingIsSentAsAFormFile() {
        let body = APIClient.form(boundary: "b1", part: "audio", fileName: "note.m4a", contentType: "audio/mp4", data: Data("sound".utf8))
        #expect(String(decoding: body, as: UTF8.self) == "--b1\r\nContent-Disposition: form-data; name=\"audio\"; filename=\"note.m4a\"\r\n"
                + "Content-Type: audio/mp4\r\n\r\nsound\r\n--b1--\r\n")
        #expect(VoiceNoteSection.clock(65) == "1:05")
    }
}
