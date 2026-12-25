import Foundation
import Testing
@testable import PMP

/// A repair by voice note, and a homeowner's energy ideas.
struct VoiceAndEnergyTests {

    @Test func aRecordingIsSentAsAFormFile() {
        let body = APIClient.form(boundary: "b1", part: "audio", fileName: "note.m4a", contentType: "audio/mp4", data: Data("sound".utf8))
        #expect(String(decoding: body, as: UTF8.self) == "--b1\r\nContent-Disposition: form-data; name=\"audio\"; filename=\"note.m4a\"\r\n"
                + "Content-Type: audio/mp4\r\n\r\nsound\r\n--b1--\r\n")
        #expect(VoiceNoteSection.clock(65) == "1:05")
    }

    @Test func savingsShowOnlyWhenTheBillsSupportThem() throws {
        let json = """
            {"currency":"USD","electricity":1800,"ideas":[
              {"title":"A heat pump water heater","detail":"Yours is 14.","low":376,"high":630,"source":"ENERGY STAR","sourceUrl":"https://www.energystar.gov/x"},
              {"title":"Your furnace is past its usual life","detail":"Have it serviced."}],"needs":[]}
            """
        let energy = try JSONDecoder().decode(HouseEnergy.self, from: Data(json.utf8))
        let saves = try #require(energy.ideas[0].saves("USD"))
        #expect(saves.contains("376") && saves.contains("630") && saves.hasSuffix("a year"))
        #expect(energy.ideas[1].saves("USD") == nil)
    }
}
