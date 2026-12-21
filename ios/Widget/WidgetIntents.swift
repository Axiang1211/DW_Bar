import AppIntents
import WidgetKit

// MARK: - Options

/// 顯示: which AI the widget leads with.
enum ShowMode: String, AppEnum {
    case lowest, highest, custom

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "顯示"
    static let caseDisplayRepresentations: [ShowMode: DisplayRepresentation] = [
        .lowest: "最少剩餘",
        .highest: "最多剩餘",
        .custom: "自訂",
    ]
}

/// 額度: which window the numbers come from.
enum QuotaKind: String, AppEnum {
    case fiveHour, weekly, both

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "額度"
    static let caseDisplayRepresentations: [QuotaKind: DisplayRepresentation] = [
        .fiveHour: "5 小時",
        .weekly: "每週",
        .both: "兩個",
    ]
}

/// 重置時間: a countdown, or the clock time the quota comes back.
enum ResetStyle: String, AppEnum {
    case countdown, clock

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "重置時間"
    static let caseDisplayRepresentations: [ResetStyle: DisplayRepresentation] = [
        .countdown: "倒數",
        .clock: "恢復時間",
    ]
}

/// 樣式
enum WidgetStyle: String, AppEnum {
    case number, ring, bar

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "樣式"
    static let caseDisplayRepresentations: [WidgetStyle: DisplayRepresentation] = [
        .number: "數字",
        .ring: "圓環",
        .bar: "額度條",
    ]
}

// MARK: - AI picker (AIs and Antigravity's model groups, from the last state the app saw)

struct AIEntity: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "AI"
    static let defaultQuery = AIEntityQuery()

    var id: String
    var name: String

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(name)")
    }
}

struct AIEntityQuery: EntityQuery {
    func entities(for identifiers: [String]) async throws -> [AIEntity] {
        let all = Self.all()
        return identifiers.map { id in
            all.first { $0.id == id } ?? AIEntity(id: id, name: Self.fallbackName(id))
        }
    }

    func suggestedEntities() async throws -> [AIEntity] {
        Self.all()
    }

    static func all() -> [AIEntity] {
        let state = WidgetLoader.knownState()
        return (state?.slices() ?? []).map { AIEntity(id: $0.id, name: $0.fullName) }
    }

    /// An AI that isn't in the saved state any more: name it from its id ("claude|…|").
    static func fallbackName(_ id: String) -> String {
        let parts = id.split(separator: "|", omittingEmptySubsequences: false)
        let agent = parts.first.map(String.init) ?? id
        let name = agent.prefix(1).uppercased() + agent.dropFirst()
        if parts.count > 2, !parts[2].isEmpty {
            return "\(name) · \(UsageWindow.groupDisplayName(String(parts[2])))"
        }
        return name
    }
}

// MARK: - Computer picker

struct DeviceEntity: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "電腦"
    static let defaultQuery = DeviceEntityQuery()
    static let allId = "all"

    var id: String
    var name: String

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(name)")
    }

    static var everyComputer: DeviceEntity {
        DeviceEntity(id: allId, name: String(localized: "全部電腦"))
    }
}

struct DeviceEntityQuery: EntityQuery {
    func entities(for identifiers: [String]) async throws -> [DeviceEntity] {
        let all = Self.all()
        return identifiers.map { id in
            all.first { $0.id == id } ?? DeviceEntity(id: id, name: String(localized: "已移除的電腦"))
        }
    }

    func suggestedEntities() async throws -> [DeviceEntity] {
        Self.all()
    }

    func defaultResult() async -> DeviceEntity? {
        DeviceEntity.everyComputer
    }

    static func all() -> [DeviceEntity] {
        let computers = (WidgetLoader.knownState()?.sortedDevices ?? []).filter(\.isComputer)
        return [DeviceEntity.everyComputer] + computers.map { DeviceEntity(id: $0.id, name: $0.name) }
    }
}

// MARK: - Configurations

/// AI 用量 (every size, Home Screen and Lock Screen).
struct UsageConfigIntent: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "AI 用量"
    static let description = IntentDescription("選擇顯示哪個 AI、哪種額度、哪台電腦和樣式。")

    @Parameter(title: "顯示", default: .lowest)
    var mode: ShowMode

    @Parameter(title: "AI", description: "選「自訂」時顯示的 AI 或模型分組")
    var ai: AIEntity?

    @Parameter(title: "額度", default: .fiveHour)
    var quota: QuotaKind

    @Parameter(title: "電腦")
    var device: DeviceEntity?

    @Parameter(title: "重置時間", default: .countdown)
    var reset: ResetStyle

    @Parameter(title: "樣式", default: .number)
    var style: WidgetStyle
}

/// 雙圓環 (small).
struct RingConfigIntent: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "雙圓環"
    static let description = IntentDescription("外圈 5 小時、內圈每週，中間是 AI 的圖示。")

    @Parameter(title: "顯示", default: .lowest)
    var mode: ShowMode

    @Parameter(title: "AI", description: "選「自訂」時顯示的 AI 或模型分組")
    var ai: AIEntity?

    @Parameter(title: "電腦")
    var device: DeviceEntity?
}

/// 藍牙裝置.
struct BluetoothConfigIntent: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "藍牙裝置"
    static let description = IntentDescription("各台電腦讀到的藍牙裝置電量。")

    @Parameter(title: "電腦")
    var device: DeviceEntity?
}

/// The options as plain values, for the timeline entries and the views.
struct UsageOptions: Sendable {
    var mode: ShowMode = .lowest
    var aiId: String?
    var quota: QuotaKind = .fiveHour
    var deviceId: String?
    var reset: ResetStyle = .countdown
    var style: WidgetStyle = .number

    init() {}

    init(_ i: UsageConfigIntent) {
        mode = i.mode
        aiId = i.ai?.id
        quota = i.quota
        deviceId = i.device?.id == DeviceEntity.allId ? nil : i.device?.id
        reset = i.reset
        style = i.style
    }

    init(_ i: RingConfigIntent) {
        mode = i.mode
        aiId = i.ai?.id
        quota = .both
        deviceId = i.device?.id == DeviceEntity.allId ? nil : i.device?.id
        style = .ring
    }

    init(_ i: BluetoothConfigIntent) {
        deviceId = i.device?.id == DeviceEntity.allId ? nil : i.device?.id
    }

    /// The device's name for headers ("所有電腦" when every computer counts).
    func deviceName(in state: CloudState) -> String {
        guard let deviceId else { return String(localized: "所有電腦") }
        return state.devices.first { $0.id == deviceId }?.name ?? String(localized: "已移除的電腦")
    }
}
