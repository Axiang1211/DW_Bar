import SwiftUI
import WidgetKit

/// What a widget has to show.
enum WidgetFeed: Sendable {
    /// No account on this device (and not in the demo).
    case signedOut
    /// Signed in, but nothing was read yet.
    case waiting(String?)
    /// `error`: the last refresh failed and this is older data.
    case ready(CloudState, fetched: Date?, error: String?, demo: Bool)

    var state: CloudState? {
        if case .ready(let s, _, _, _) = self { return s }
        return nil
    }
}

extension CloudState {
    /// Sample data for the demo, the widget gallery and placeholders.
    static var sample: CloudState {
        #if os(watchOS)
        return .watchDemo()
        #else
        return .demo()
        #endif
    }
}

enum WidgetLoader {
    /// The state the AI and computer pickers list: the saved one, or the demo's.
    static func knownState() -> CloudState? {
        if Auth.shared.hasSession { return CloudStore.shared.cachedState.map { PhoneAI.apply(to: $0) } }
        return CloudStore.shared.isDemo ? .sample : nil
    }

    /// Read `/api/state` with the shared tokens; fall back to what the app saved.
    static func load(network: Bool) async -> WidgetFeed {
        let store = CloudStore.shared
        guard Auth.shared.hasSession else {
            return store.isDemo ? .ready(.sample, fetched: Date(), error: nil, demo: true) : .signedOut
        }
        #if os(watchOS)
        // The face keeps the grey stand-in up until this returns, and a watch's connection can be
        // slow: what the app or another complication read a moment ago is good enough.
        if network, let at = store.lastFetch, abs(at.timeIntervalSinceNow) < watchReuse, let cached = store.cachedState {
            return .ready(cached, fetched: at, error: nil, demo: false)
        }
        let limits = (upload: 5.0, state: 8.0)
        #else
        let limits = (upload: 8.0, state: 12.0)
        #endif
        if network {
            #if !os(watchOS)
            async let own: Bool = PhoneAI.refresh(gap: 14 * 60, timeout: limits.upload)
            #endif
            await uploadThisDevice(timeout: limits.upload)
            #if !os(watchOS)
            _ = await own
            #endif
            do {
                let s = try await API.state(timeout: limits.state)
                store.save(state: s)
                return .ready(PhoneAI.apply(to: s), fetched: Date(), error: nil, demo: false)
            } catch APIError.signedOut {
                return .signedOut
            } catch {
                AppLog.write("[widget] refresh failed: \(error)")
                if let cached = store.cachedState {
                    return .ready(PhoneAI.apply(to: cached), fetched: store.lastFetch, error: error.localizedDescription, demo: false)
                }
                return .waiting(error.localizedDescription)
            }
        }
        if let cached = store.cachedState {
            return .ready(PhoneAI.apply(to: cached), fetched: store.lastFetch, error: nil, demo: false)
        }
        return .waiting(nil)
    }

    /// The system runs the widget about every 15 to 60 minutes while it is on the screen, so it also
    /// uploads this device's battery then: the other devices stay current with the app closed.
    /// Reloads come every 15 minutes at best, so a 20-minute gap makes it every 30 minutes, and
    /// several widgets that reload together send one upload. Low Power Mode turned on or off goes sooner.
    private static func uploadThisDevice(timeout: TimeInterval) async {
        do {
            let gap = DeviceUploader.savingChanged ? DeviceUploader.serverGap : 20 * 60
            if try await DeviceUploader.upload(gap: gap, timeout: timeout) { AppLog.write("[widget] battery uploaded") }
        } catch {
            AppLog.write("[widget] battery upload failed: \(error)")
        }
    }

    /// How old a reading a watch complication takes over without asking the server again.
    static let watchReuse: TimeInterval = 5 * 60

    /// The gallery and placeholders: sample numbers.
    static var sample: WidgetFeed { .ready(.sample, fetched: Date(), error: nil, demo: true) }

    /// When the widget needs redrawing: every 10 minutes for the next 6 hours, plus the exact
    /// moments a window resets and a countdown drops under a day (it turns into a live timer).
    static func entryDates(from now: Date, state: CloudState?) -> [Date] {
        let horizon = now.addingTimeInterval(6 * 3600)
        var dates = (0..<36).map { now.addingTimeInterval(Double($0) * 600) }
        for d in state?.devices ?? [] {
            for a in d.snapshot?.agents ?? [] {
                for w in a.windows {
                    guard let r = w.resetDate else { continue }
                    dates.append(r)
                    dates.append(r.addingTimeInterval(-24 * 3600))
                }
            }
            if let u = d.updatedDate {
                dates.append(u.addingTimeInterval(50 * 60 + 1))
                if !d.isComputer { dates.append(u.addingTimeInterval(DeviceInfo.phoneBatteryAge + 1)) }
            }
        }
        var out: [Date] = []
        for d in dates.filter({ $0 >= now && $0 <= horizon }).sorted() {
            if let last = out.last, d.timeIntervalSince(last) < 1 { continue }
            out.append(d)
        }
        return out
    }

    /// A timeline for `options`, refreshed again in about 15 minutes.
    static func timeline<O: Sendable>(_ options: O) async -> Timeline<FeedEntry<O>> {
        let feed = await load(network: true)
        let now = Date()
        let entries = entryDates(from: now, state: feed.state).map { FeedEntry(date: $0, feed: feed, options: options) }
        if let agents = feed.state?.devices.flatMap({ $0.snapshot?.agents.map(\.agent) ?? [] }), !agents.isEmpty {
            // Missing icons only, briefly; the app downloads the rest.
            Task.detached { await LogoStore.shared.prefetch(agents, refreshOld: false, timeout: 5) }
        }
        return Timeline(entries: entries, policy: .after(now.addingTimeInterval(15 * 60)))
    }

    static func snapshot<O: Sendable>(_ options: O, preview: Bool) async -> FeedEntry<O> {
        var feed = await load(network: false)
        if preview, case .signedOut = feed { feed = sample }
        return FeedEntry(date: Date(), feed: feed, options: options)
    }
}

struct FeedEntry<Options: Sendable>: TimelineEntry {
    let date: Date
    let feed: WidgetFeed
    let options: Options
    /// How much a Smart Stack should want to show this entry (the watch sets it).
    var relevance: TimelineEntryRelevance? = nil
}
