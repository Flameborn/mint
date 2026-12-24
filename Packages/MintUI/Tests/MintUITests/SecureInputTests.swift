import Carbon.HIToolbox
@testable import MintUI
import Testing

@MainActor
struct SecureInputTests {
    private final class User {}

    @Test func staysOnUntilTheLastUserIsDone() {
        let before = IsSecureEventInputEnabled()
        let a = User(), b = User()
        SecureInput.set(true, for: a)
        SecureInput.set(true, for: a)
        SecureInput.set(true, for: b)
        #expect(IsSecureEventInputEnabled())
        SecureInput.set(false, for: a)
        #expect(IsSecureEventInputEnabled())
        SecureInput.set(false, for: b)
        #expect(IsSecureEventInputEnabled() == before)
    }
}
