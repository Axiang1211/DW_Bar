import SwiftUI
import WidgetKit

/// The 小工具 list on this iPhone: read from and written to the App Group's widgets.json (the
/// widget reads the same file), and kept in step with the account through `/api/widgets`
/// when signed in. Signed out (the demo) it works from the local file alone.
@MainActor
final class WidgetsStore: ObservableObject {
    @Published private(set) var doc: ToolsDoc
    @Published private(set) var syncing = false
    /// The last sync failed (the list still works on this iPhone).
    @Published private(set) var syncError: String?

    private var pushTask: Task<Void, Never>?
    private let defaults = CloudStore.shared.defaults

    /// Edits not yet uploaded (survives the app being closed).
    private var dirty: Bool {
        get { defaults.bool(forKey: "widgetsDirty") }
        set { defaults.set(newValue, forKey: "widgetsDirty") }
    }

    init() {
        doc = ToolsFile.load()
    }

    var items: [ToolItem] { doc.sortedItems }
    var groups: [ToolGroup] { doc.groups }

    private var signedIn: Bool { Auth.shared.hasSession }

    // MARK: Edits

    /// Adds a new item (at the end of its kind) or replaces the one with the same id.
    func save(_ item: ToolItem) {
        var it = item
        it.name = it.name.trimmingCharacters(in: .whitespacesAndNewlines)
        it.updated = ToolIds.nowMs()
        if let i = doc.items.firstIndex(where: { $0.id == it.id }) {
            let wasLocal = doc.items[i].local
            doc.items[i] = it
            if it.local && !wasLocal {
                // Now kept only on this iPhone: remove the account's copy. The tombstone is a
                // moment older than the item, so this iPhone keeps its own.
                addTombstone(it.id, at: it.updated - 1)
            }
        } else {
            it.order = (doc.items.map(\.order).max() ?? 0) + 1
            doc.items.append(it)
        }
        commit()
    }

    func delete(_ ids: [String]) {
        let now = ToolIds.nowMs()
        for id in ids {
            guard let i = doc.items.firstIndex(where: { $0.id == id }) else { continue }
            let item = doc.items.remove(at: i)
            if !item.local { addTombstone(id, at: now) }
            if item.kind == .pomodoro { PomodoroStore.remove(id) }
        }
        commit()
    }

    /// The items in `ids` now go in this order (they keep the order values they had between them).
    func reorder(_ ids: [String]) {
        let current = ids.compactMap { id in doc.items.first { $0.id == id } }
        guard current.count == ids.count, !ids.isEmpty else { return }
        var slots = current.map(\.order).sorted()
        // Equal values can't order anything: spread them out from the smallest.
        if Set(slots).count != slots.count {
            let base = slots.first ?? 0
            slots = slots.indices.map { base + Double($0) }
        }
        let now = ToolIds.nowMs()
        var changed = false
        for (n, id) in ids.enumerated() {
            guard let i = doc.items.firstIndex(where: { $0.id == id }) else { continue }
            if doc.items[i].order != slots[n] {
                doc.items[i].order = slots[n]
                doc.items[i].updated = now
                changed = true
            }
        }
        if changed { commit() }
    }

    @discardableResult
    func addGroup(_ name: String) -> ToolGroup? {
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !n.isEmpty, doc.groups.count < 30 else { return nil }
        var g = ToolGroup(name: n)
        g.order = (doc.groups.map(\.order).max() ?? 0) + 1
        doc.groups.append(g)
        commit()
        return g
    }

    func renameGroup(_ id: String, to name: String) {
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !n.isEmpty, let i = doc.groups.firstIndex(where: { $0.id == id }) else { return }
        doc.groups[i].name = n
        doc.groups[i].updated = ToolIds.nowMs()
        commit()
    }

    /// Deletes the group; its items stay, without a category.
    func deleteGroup(_ id: String) {
        guard let i = doc.groups.firstIndex(where: { $0.id == id }) else { return }
        doc.groups.remove(at: i)
        let now = ToolIds.nowMs()
        addTombstone(id, at: now)
        for j in doc.items.indices where doc.items[j].group == id {
            doc.items[j].group = ""
            doc.items[j].updated = now
        }
        commit()
    }

    private func addTombstone(_ id: String, at: Int64) {
        doc.deleted.removeAll { $0.id == id }
        doc.deleted.append(Tombstone(id: id, at: at))
    }

    private func commit() {
        doc.items.sort(by: ToolsDoc.before)
        ToolsFile.save(doc)
        WidgetCenter.shared.reloadAllTimelines()
        if signedIn {
            dirty = true
            schedulePush()
        }
    }

    /// The account was deleted: its list goes; items kept only on this iPhone stay.
    func clearAccountCopy() {
        pushTask?.cancel()
        dirty = false
        doc.items = doc.items.filter(\.local)
        for i in doc.items.indices { doc.items[i].group = "" }
        doc.groups = []
        doc.deleted = []
        ToolsFile.save(doc)
        WidgetCenter.shared.reloadAllTimelines()
    }

    // MARK: Sync

    /// App start, foreground and the regular refresh: fold in what the widget saved, then
    /// upload pending edits or read the account's list.
    func pull() async {
        let file = ToolsFile.load()
        if file != doc {
            let merged = ToolsMerge.merge(local: doc, remote: file)
            if merged != doc { doc = merged }
            if merged != file { ToolsFile.save(merged) }
        }
        guard signedIn else { return }
        if dirty {
            await push()
            return
        }
        guard !syncing else { return }
        syncing = true
        defer { syncing = false }
        do {
            let r = try await API.widgets()
            apply(r.doc)
            syncError = nil
            // Made while signed out, or on an older version: the account doesn't have it yet.
            if Self.differs(doc.forUpload, r.doc) {
                dirty = true
                schedulePush()
            }
        } catch {
            if AppModel.isCancel(error) { return }
            AppLog.write("[widgets] pull failed: \(error)")
            syncError = error.localizedDescription
        }
    }

    /// Uploads about 3 seconds after the last edit.
    private func schedulePush() {
        pushTask?.cancel()
        pushTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            guard !Task.isCancelled else { return }
            await self?.push()
        }
    }

    private func push(retry: Bool = true) async {
        guard signedIn else { return }
        guard !syncing else {
            // One upload at a time: try again shortly.
            schedulePush()
            return
        }
        syncing = true
        let sent = doc
        do {
            let r = try await API.putWidgets(sent.forUpload)
            syncing = false
            // Edits made while uploading are newer than the server's copy, so they survive the
            // merge; they still need their own upload.
            if doc == sent { dirty = false }
            apply(r.doc)
            syncError = nil
        } catch APIError.rateLimited {
            syncing = false
            if retry {
                try? await Task.sleep(nanoseconds: 3_000_000_000)
                await push(retry: false)
            }
        } catch {
            syncing = false
            if AppModel.isCancel(error) { return }
            AppLog.write("[widgets] upload failed: \(error)")
            syncError = error.localizedDescription
        }
    }

    /// Whether `mine` holds anything the server's copy doesn't (ids and edit times only, so
    /// the server's own clean-up of a field never starts an upload loop).
    private static func differs(_ mine: ToolsDoc, _ server: ToolsDoc) -> Bool {
        func keys(_ d: ToolsDoc) -> Set<String> {
            var out = Set<String>()
            for i in d.items { out.insert("i:\(i.id):\(i.updated)") }
            for g in d.groups { out.insert("g:\(g.id):\(g.updated)") }
            for t in d.deleted { out.insert("d:\(t.id):\(t.at)") }
            return out
        }
        return !keys(mine).isSubset(of: keys(server))
    }

    /// Folds the server's copy into this iPhone's and saves it.
    private func apply(_ remote: ToolsDoc) {
        let merged = ToolsMerge.merge(local: doc, remote: remote)
        guard merged != doc else { return }
        doc = merged
        ToolsFile.save(merged)
        WidgetCenter.shared.reloadAllTimelines()
    }

    // MARK: Pomodoro (per device)

    /// Bumped when a timer changes, so views read the App Group again.
    @Published private(set) var pomodoroTick = 0

    func togglePomodoro(_ item: ToolItem) {
        PomodoroStore.toggle(item)
        pomodoroChanged()
    }

    func resetPomodoro(_ item: ToolItem) {
        PomodoroStore.reset(item.id)
        pomodoroChanged()
    }

    func skipPomodoro(_ item: ToolItem) {
        PomodoroStore.skip(item)
        pomodoroChanged()
    }

    func pomodoroChanged() {
        pomodoroTick &+= 1
        WidgetCenter.shared.reloadTimelines(ofKind: "DWBarPomodoro")
    }
}
