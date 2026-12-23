import Foundation

/// What the iPhone app and the watch app say to each other over WatchConnectivity (2.0.9).
///
/// The watch asks once for a sign-in of its own (`ask` → `tokens`): the iPhone gets one from the
/// server and hands it over, and from then on the watch reads the account by itself. The iPhone
/// also passes along the state it last read, so the watch is current sooner than its own turn.
enum WatchLinkKey {
    static let ask = "ask"
    static let askSession = "session"
    static let deviceId = "id"
    static let deviceName = "name"

    /// signedIn | signedOut | demo
    static let phase = "phase"
    /// The account's id, so the watch notices that the iPhone switched accounts.
    static let account = "account"
    /// The server's token answer (JSON), only in the reply to `ask`.
    static let tokens = "tokens"
    static let method = "method"
    /// The `/api/state` the iPhone last read (JSON) and when.
    static let state = "state"
    static let stateAt = "at"
    static let error = "error"
}
