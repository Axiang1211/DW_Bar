import AppIntents
import WidgetKit

// What a complication or Smart Stack widget shows. The first choice picks by itself, so it is
// useful right after adding it; the others pin one device or one AI.

struct WatchBatteryEntity: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "裝置"
    static let defaultQuery = WatchBatteryQuery()
    static let autoId = "auto"

    var id: String
    var name: String

    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)") }
    static var auto: WatchBatteryEntity { WatchBatteryEntity(id: autoId, name: String(localized: "電量最低的裝置")) }
}

struct WatchBatteryQuery: EntityQuery {
    func entities(for identifiers: [String]) async throws -> [WatchBatteryEntity] {
        let all = Self.all()
        return identifiers.map { id in all.first { $0.id == id } ?? WatchBatteryEntity(id: id, name: String(localized: "已移除的裝置")) }
    }

    func suggestedEntities() async throws -> [WatchBatteryEntity] { Self.all() }
    func defaultResult() async -> WatchBatteryEntity? { .auto }

    static func all() -> [WatchBatteryEntity] {
        let known = WidgetLoader.knownState()?.watchBatteries(thisId: CloudStore.shared.deviceId, now: .now) ?? []
        return [.auto] + known.map { WatchBatteryEntity(id: $0.id, name: $0.name) }
    }
}

struct WatchAIEntity: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "AI"
    static let defaultQuery = WatchAIQuery()
    static let autoId = "auto"

    var id: String
    var name: String

    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)") }
    static var auto: WatchAIEntity { WatchAIEntity(id: autoId, name: String(localized: "最快用完的 AI")) }
}

struct WatchAIQuery: EntityQuery {
    func entities(for identifiers: [String]) async throws -> [WatchAIEntity] {
        let all = Self.all()
        return identifiers.map { id in
            all.first { $0.id == id } ?? WatchAIEntity(id: id, name: String(id.split(separator: "|").first ?? "AI").capitalized)
        }
    }

    func suggestedEntities() async throws -> [WatchAIEntity] { Self.all() }
    func defaultResult() async -> WatchAIEntity? { .auto }

    static func all() -> [WatchAIEntity] {
        [.auto] + (WidgetLoader.knownState()?.slices() ?? []).map { WatchAIEntity(id: $0.id, name: $0.fullName) }
    }
}

struct WatchBatteryIntent: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "電量"
    static let description = IntentDescription("選擇顯示哪個裝置的電量。")

    @Parameter(title: "裝置")
    var device: WatchBatteryEntity?

    init() {}
    init(_ device: WatchBatteryEntity) { self.device = device }
}

struct WatchAIIntent: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "AI 用量"
    static let description = IntentDescription("選擇顯示哪個 AI 的剩餘額度。")

    @Parameter(title: "AI")
    var ai: WatchAIEntity?

    init() {}
    init(_ ai: WatchAIEntity) { self.ai = ai }
}
