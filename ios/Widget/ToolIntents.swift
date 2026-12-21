import AppIntents
import WidgetKit

// The 小工具 widgets' choices: which saved item (and, for 倒數日, which category) to show.
// Lists come from the App Group's widgets.json, which the app keeps.

enum ToolPick {
    static func entities(_ kind: ToolKind) -> [(id: String, name: String)] {
        ToolsFile.load().items(of: kind).map { (id: $0.id, name: $0.displayName) }
    }

    static func name(_ id: String, kind: ToolKind) -> String {
        entities(kind).first { $0.id == id }?.name ?? String(localized: "已刪除的小工具")
    }
}

// MARK: - Items of each kind

struct CountdownEntity: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "倒數日"
    static let defaultQuery = CountdownEntityQuery()
    var id: String
    var name: String
    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)") }
}

struct CountdownEntityQuery: EntityQuery {
    func entities(for identifiers: [String]) async throws -> [CountdownEntity] {
        identifiers.map { CountdownEntity(id: $0, name: ToolPick.name($0, kind: .countdown)) }
    }

    func suggestedEntities() async throws -> [CountdownEntity] {
        ToolPick.entities(.countdown).map { CountdownEntity(id: $0.id, name: $0.name) }
    }
}

struct MixEntity: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "電量｜AI"
    static let defaultQuery = MixEntityQuery()
    var id: String
    var name: String
    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)") }
}

struct MixEntityQuery: EntityQuery {
    func entities(for identifiers: [String]) async throws -> [MixEntity] {
        identifiers.map { MixEntity(id: $0, name: ToolPick.name($0, kind: .mix)) }
    }

    func suggestedEntities() async throws -> [MixEntity] {
        ToolPick.entities(.mix).map { MixEntity(id: $0.id, name: $0.name) }
    }
}

struct CodeEntity: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "QR／條碼方案"
    static let defaultQuery = CodeEntityQuery()
    var id: String
    var name: String
    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)") }
}

struct CodeEntityQuery: EntityQuery {
    func entities(for identifiers: [String]) async throws -> [CodeEntity] {
        identifiers.map { CodeEntity(id: $0, name: ToolPick.name($0, kind: .code)) }
    }

    func suggestedEntities() async throws -> [CodeEntity] {
        ToolPick.entities(.code).map { CodeEntity(id: $0.id, name: $0.name) }
    }
}

struct ClockEntity: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "世界時鐘"
    static let defaultQuery = ClockEntityQuery()
    var id: String
    var name: String
    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)") }
}

struct ClockEntityQuery: EntityQuery {
    func entities(for identifiers: [String]) async throws -> [ClockEntity] {
        identifiers.map { ClockEntity(id: $0, name: ToolPick.name($0, kind: .clock)) }
    }

    func suggestedEntities() async throws -> [ClockEntity] {
        ToolPick.entities(.clock).map { ClockEntity(id: $0.id, name: $0.name) }
    }
}

struct PomodoroEntity: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "番茄鐘"
    static let defaultQuery = PomodoroEntityQuery()
    var id: String
    var name: String
    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)") }
}

struct PomodoroEntityQuery: EntityQuery {
    func entities(for identifiers: [String]) async throws -> [PomodoroEntity] {
        identifiers.map { PomodoroEntity(id: $0, name: ToolPick.name($0, kind: .pomodoro)) }
    }

    func suggestedEntities() async throws -> [PomodoroEntity] {
        ToolPick.entities(.pomodoro).map { PomodoroEntity(id: $0.id, name: $0.name) }
    }
}

struct ProgressEntity: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "年度進度"
    static let defaultQuery = ProgressEntityQuery()
    var id: String
    var name: String
    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)") }
}

struct ProgressEntityQuery: EntityQuery {
    func entities(for identifiers: [String]) async throws -> [ProgressEntity] {
        identifiers.map { ProgressEntity(id: $0, name: ToolPick.name($0, kind: .progress)) }
    }

    func suggestedEntities() async throws -> [ProgressEntity] {
        ToolPick.entities(.progress).map { ProgressEntity(id: $0.id, name: $0.name) }
    }
}

// MARK: - Categories

struct ToolGroupEntity: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "分類"
    static let defaultQuery = ToolGroupEntityQuery()
    static let allId = "all"
    var id: String
    var name: String
    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)") }

    static var everything: ToolGroupEntity { ToolGroupEntity(id: allId, name: String(localized: "全部")) }
}

struct ToolGroupEntityQuery: EntityQuery {
    func entities(for identifiers: [String]) async throws -> [ToolGroupEntity] {
        let all = Self.all()
        return identifiers.map { id in
            all.first { $0.id == id } ?? ToolGroupEntity(id: id, name: String(localized: "已刪除的分類"))
        }
    }

    func suggestedEntities() async throws -> [ToolGroupEntity] {
        Self.all()
    }

    static func all() -> [ToolGroupEntity] {
        [ToolGroupEntity.everything] + ToolsFile.load().groups.map { ToolGroupEntity(id: $0.id, name: $0.name) }
    }
}

// MARK: - Configurations

struct CountdownConfigIntent: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "倒數日"
    static let description = IntentDescription("選一個倒數日；中、大尺寸會列出同一個分類的其他倒數日。")

    @Parameter(title: "倒數日")
    var item: CountdownEntity?

    @Parameter(title: "分類", description: "中、大尺寸列出的分類（不選就用這個倒數日的分類）")
    var group: ToolGroupEntity?
}

struct MixConfigIntent: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "電量｜AI"
    static let description = IntentDescription("選一個在 App 小工具頁建立的「電量｜AI」。")

    @Parameter(title: "電量｜AI")
    var item: MixEntity?
}

struct CodeConfigIntent: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "QR／條碼"
    static let description = IntentDescription("選一個存好的 QR／條碼方案。")

    @Parameter(title: "方案")
    var item: CodeEntity?
}

struct ClockConfigIntent: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "世界時鐘"
    static let description = IntentDescription("選一個世界時鐘。")

    @Parameter(title: "世界時鐘")
    var item: ClockEntity?
}

struct PomodoroConfigIntent: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "番茄鐘"
    static let description = IntentDescription("選一個番茄鐘；不選就用 25 分鐘專注、5 分鐘休息。")

    @Parameter(title: "番茄鐘")
    var item: PomodoroEntity?
}

struct ProgressConfigIntent: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "年度進度"
    static let description = IntentDescription("選一個進度；不選就顯示今年。")

    @Parameter(title: "進度")
    var item: ProgressEntity?
}

// MARK: - Start / pause from the widget

/// Runs in the widget extension: changes this iPhone's timer in the App Group.
struct PomodoroToggleIntent: AppIntent {
    static let title: LocalizedStringResource = "開始或暫停番茄鐘"

    @Parameter(title: "番茄鐘")
    var widgetId: String

    init() {}

    init(widgetId: String) {
        self.widgetId = widgetId
    }

    func perform() async throws -> some IntentResult {
        if let item = PomodoroStore.item(widgetId, in: ToolsFile.load()) {
            PomodoroStore.toggle(item)
        }
        WidgetCenter.shared.reloadTimelines(ofKind: "DWBarPomodoro")
        return .result()
    }
}
