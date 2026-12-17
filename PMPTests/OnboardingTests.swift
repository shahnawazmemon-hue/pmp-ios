import Foundation
import Testing
@testable import PMP

@MainActor
struct OnboardingTests {

    @Test func everyChoiceHasWordsAndAnIcon() {
        for intent in Intent.allCases {
            #expect(!intent.title.isEmpty)
            #expect(!intent.detail.isEmpty)
            #expect(!intent.symbol.isEmpty)
        }
    }

    @Test func aNewAccountHasNoAnswerYet() throws {
        #expect(try JSONDecoder().decode(PersonProfile.self, from: Data("{}".utf8)).intent == nil)
        #expect(try JSONDecoder().decode(PersonProfile.self, from: Data(#"{"intent":"TENANT"}"#.utf8)).intent == .TENANT)
    }
}
