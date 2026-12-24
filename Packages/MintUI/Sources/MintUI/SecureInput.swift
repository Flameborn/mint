import Carbon.HIToolbox

/// macOS's secure event input: while it is on, no other app sees what is typed. It counts how often
/// it was turned on, and stays on for the whole Mac when that is not undone, so it is only
/// switched here.
@MainActor
enum SecureInput {
    private static var users: Set<ObjectIdentifier> = []

    static func set(_ on: Bool, for user: AnyObject) {
        let was = !users.isEmpty
        if on { users.insert(ObjectIdentifier(user)) } else { users.remove(ObjectIdentifier(user)) }
        if was != !users.isEmpty { _ = was ? DisableSecureEventInput() : EnableSecureEventInput() }
    }
}
