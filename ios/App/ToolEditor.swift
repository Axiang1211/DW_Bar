import SwiftUI

/// Add or edit one 小工具. Changes are kept in a draft until 儲存.
struct ToolEditor: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var tools: WidgetsStore
    @State private var draft: ToolItem
    @State private var confirmDelete = false
    /// 組合看板: the cell being set up (pushed from the Form, not from inside its rows).
    @State private var boardCell: BoardFields.CellKey?
    let isNew: Bool
    var onDone: () -> Void

    init(item: ToolItem, isNew: Bool, onDone: @escaping () -> Void) {
        _draft = State(initialValue: item)
        self.isNew = isNew
        self.onDone = onDone
    }

    var body: some View {
        Form {
            switch draft.kind {
            case .countdown: CountdownFields(item: $draft)
            case .mix: MixFields(item: $draft)
            case .code: CodeFields(item: $draft, canSave: canSave, save: save)
            case .clock: ClockFields(item: $draft)
            case .pomodoro: PomodoroFields(item: $draft, isNew: isNew)
            case .progress: ProgressFields(item: $draft)
            case .board: BoardFields(item: $draft, editing: $boardCell)
            case .none:
                Section {
                    Text("這個小工具是較新版本的 DW Bar 建立的，這個版本還不能編輯。")
                        .foregroundStyle(Palette.secondaryText)
                }
            }
            if draft.kind != nil {
                commonSection
            }
            if !isNew {
                Section {
                    Button("刪除小工具", role: .destructive) { confirmDelete = true }
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(Palette.page.ignoresSafeArea())
        .navigationDestination(item: $boardCell) { key in
            CellEditor(cell: BoardFields.cellBinding($draft, key: key.id), cols: draft.cols,
                       context: BoardContext(doc: tools.doc, state: model.state, thisDevice: model.deviceId,
                                             thisName: model.thisDeviceName, localBattery: model.localBattery, now: Date())) {
                draft.cells = draft.cells.filter { $0.key != key.id }
                boardCell = nil
            } done: {
                boardCell = nil
            }
        }
        .navigationTitle(Text(verbatim: title))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                if !isNew {
                    Button("取消") { onDone() }
                }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("儲存") { save() }
                    .fontWeight(.bold)
                    .disabled(!canSave)
            }
        }
        .confirmationDialog(String(format: String(localized: "刪除「%@」？"), draft.displayName),
                            isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("刪除小工具", role: .destructive) {
                tools.delete([draft.id])
                onDone()
            }
        } message: {
            if draft.local {
                Text("只存在這支 iPhone 的小工具刪除後無法復原。")
            } else {
                Text("登入同一個帳號的電腦也會一起刪除。")
            }
        }
    }

    /// What an item with no name is called.
    private var defaultName: String {
        if draft.kind == .progress { return ProgressMath.periodTitle(draft.period) }
        return draft.kind?.title ?? ""
    }

    private var title: String {
        if isNew, let k = draft.kind { return String(format: String(localized: "新增%@"), k.title) }
        return draft.displayName
    }

    private var canSave: Bool {
        switch draft.kind {
        case .code: return CodeContent.problem(format: draft.format, content: draft.content) == nil
        case .clock: return !draft.zones.isEmpty
        case .progress: return draft.period != "custom" || ProgressMath.interval(draft) != nil
        case .board: return !draft.cells.isEmpty
        case .countdown: return DayString.date(draft.date) != nil
        case .mix: return !draft.entries.isEmpty
        case .pomodoro: return true
        case .none: return false
        }
    }

    private func save() {
        guard canSave else { return }
        tools.save(draft)
        onDone()
    }

    // MARK: Name, category, this iPhone only

    private var commonSection: some View {
        Section {
            TextField(String(localized: "名稱"), text: $draft.name, prompt: Text(verbatim: defaultName))
            Picker(selection: $draft.group) {
                Text("沒有分類").tag("")
                ForEach(tools.groups) { g in
                    Text(verbatim: g.name).tag(g.id)
                }
            } label: {
                Text("分類")
            }
            Toggle(isOn: $draft.local) {
                Text("只存在這支 iPhone")
            }
            .tint(Palette.amber)
        } header: {
            Text("名稱與分類")
        } footer: {
            if draft.kind == .code {
                Text("Wi-Fi 密碼、會員號碼這類內容可以只留在這支 iPhone，不會上傳到帳號，其他電腦也看不到。")
            } else {
                Text("打開後不會上傳到帳號，只有這支 iPhone 的 App 和小工具看得到。")
            }
        }
    }
}

// MARK: - 倒數日

struct CountdownFields: View {
    @Binding var item: ToolItem

    var body: some View {
        Section {
            TimelineView(.everyMinute) { ctx in
                let r = CountdownMath.read(item, now: ctx.date)
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text(verbatim: item.displayName)
                            .font(.headline)
                            .foregroundStyle(Palette.text)
                            .lineLimit(1)
                        Spacer()
                        Text(verbatim: r.valueText)
                            .font(.system(.title2, design: .rounded).weight(.heavy))
                            .monospacedDigit()
                            .foregroundStyle(Palette.toolText(item.color))
                    }
                    if let p = r.progress {
                        QuotaBar(value: p * 100, color: Palette.tool(item.color), height: 8)
                    }
                }
                .padding(.vertical, 4)
            }
        }
        Section {
            DatePicker(selection: dayBinding(\.date, fallbackToday: true), displayedComponents: .date) {
                Text("日期")
            }
            Toggle(isOn: Binding(get: { !item.time.isEmpty }, set: { item.time = $0 ? "09:00" : "" })) {
                Text("指定時間")
            }
            .tint(Palette.amber)
            if !item.time.isEmpty {
                DatePicker(selection: timeBinding, displayedComponents: .hourAndMinute) {
                    Text("時間")
                }
            }
            Picker(selection: $item.repeatRule) {
                Text("不重複").tag("none")
                Text("每週").tag("weekly")
                Text("每月").tag("monthly")
                Text("每年").tag("yearly")
            } label: {
                Text("重複")
            }
            Picker(selection: $item.mode) {
                Text("自動").tag("auto")
                Text("倒數").tag("down")
                Text("正數").tag("up")
            } label: {
                Text("計算方式")
            }
        } header: {
            Text("日期")
        } footer: {
            Text("自動：日期到之前倒數，過了之後改成正數（已過幾天）。重複的日子過了會自動換到下一次。")
        }
        Section {
            Toggle(isOn: Binding(get: { !item.start.isEmpty },
                                 set: { item.start = $0 ? DayString.string(from: Date()) : "" })) {
                Text("顯示進度條")
            }
            .tint(Palette.amber)
            if !item.start.isEmpty {
                DatePicker(selection: dayBinding(\.start, fallbackToday: true), displayedComponents: .date) {
                    Text("從這天開始")
                }
            }
            HStack(spacing: 14) {
                Text("顏色")
                Spacer()
                ForEach(ToolColor.all, id: \.self) { c in
                    Button {
                        item.color = c
                    } label: {
                        Circle()
                            .fill(Palette.tool(c))
                            .frame(width: 26, height: 26)
                            .overlay(Circle().stroke(Palette.text, lineWidth: item.color == c ? 2.5 : 0).padding(-4))
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel(Text(verbatim: c))
                    .accessibilityAddTraits(item.color == c ? .isSelected : [])
                }
            }
        } header: {
            Text("外觀")
        }
    }

    private func dayBinding(_ key: WritableKeyPath<ToolItem, String>, fallbackToday: Bool) -> Binding<Date> {
        Binding(get: { DayString.date(item[keyPath: key]) ?? Date() },
                set: { item[keyPath: key] = DayString.string(from: $0) })
    }

    private var timeBinding: Binding<Date> {
        Binding(get: {
            let t = DayString.time(item.time) ?? (h: 9, m: 0)
            return DayString.calendar.date(bySettingHour: t.h, minute: t.m, second: 0, of: Date()) ?? Date()
        }, set: {
            item.time = DayString.timeString(from: $0)
        })
    }
}

// MARK: - 電量｜AI

struct MixFields: View {
    @EnvironmentObject private var model: AppModel
    @Binding var item: ToolItem
    @State private var editMode: EditMode = .inactive

    var body: some View {
        let entries = item.entries
        let cells = MixResolver.cells(entries, state: model.state, thisDevice: model.deviceId,
                                      thisName: model.thisDeviceName, localBattery: model.localBattery, now: Date())
        Section {
            ForEach(Array(entries.enumerated()), id: \.offset) { n, e in
                row(e, cell: cells.first { $0.id == n })
            }
            .onMove { from, to in
                var list = item.entries
                list.move(fromOffsets: from, toOffset: to)
                item.entries = list
            }
            .onDelete { offsets in
                var list = item.entries
                list.remove(atOffsets: offsets)
                item.entries = list
            }
            addMenu
                .disabled(entries.count >= 8)
        } header: {
            HStack {
                Text("內容")
                Spacer()
                Button(editMode == .active ? String(localized: "完成") : String(localized: "排序")) {
                    withAnimation { editMode = editMode == .active ? .inactive : .active }
                }
                .font(.footnote.weight(.semibold))
                .textCase(nil)
            }
        } footer: {
            Text("最多 8 項。分隔線把電量和 AI 用量分開。電量和 AI 用量來自登入同一個帳號的電腦。")
        }
        .environment(\.editMode, $editMode)
    }

    @ViewBuilder
    private func row(_ e: MixEntry, cell: MixCell?) -> some View {
        if e.type == "divider" {
            HStack(spacing: 12) {
                Rectangle().fill(Palette.outline).frame(width: 2, height: 22)
                Text("分隔線")
                    .foregroundStyle(Palette.secondaryText)
            }
        } else {
            HStack(spacing: 12) {
                if e.type == "ai" {
                    AgentLogo(agent: e.agent)
                        .frame(width: 26, height: 26)
                } else {
                    Image(systemName: cell?.symbol ?? "battery.100")
                        .frame(width: 26)
                        .foregroundStyle(Palette.accentText)
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text(verbatim: cell?.name ?? "")
                        .foregroundStyle(Palette.text)
                    Text(verbatim: e.type == "ai" ? String(localized: "AI 用量") : String(localized: "電量"))
                        .font(.caption)
                        .foregroundStyle(Palette.muted)
                }
                Spacer()
                Text(verbatim: cell?.percentText ?? "–")
                    .font(.subheadline.weight(.bold))
                    .monospacedDigit()
                    .foregroundStyle(cell.flatMap { $0.kind == .battery && $0.percent != nil ? $0.color : nil } ?? Palette.secondaryText)
                    .lowPowerLabel(cell?.saver ?? false, cell?.percentText ?? "–")
            }
        }
    }

    private var addMenu: some View {
        Menu {
            Section {
                Button(model.thisDeviceName) { add(.battery(device: "this")) }
                ForEach(batteryDevices) { d in
                    Button(d.name) { add(.battery(device: d.id)) }
                }
            } header: {
                Text("電量")
            }
            let bt = model.state?.bluetooth() ?? []
            if !bt.isEmpty {
                Section {
                    ForEach(bt) { b in
                        Button(b.device.name) { add(.bluetooth(device: b.sourceId, id: b.device.id)) }
                    }
                } header: {
                    Text("藍牙裝置")
                }
            }
            let ais = model.state?.entries() ?? []
            if !ais.isEmpty {
                Section {
                    ForEach(uniqueAgents(ais), id: \.agent) { a in
                        Button(a.name) { add(.ai(a.agent)) }
                    }
                } header: {
                    Text("AI 用量")
                }
            }
            Button {
                add(.divider)
            } label: {
                Label("分隔線", systemImage: "line.diagonal")
            }
        } label: {
            Label("新增項目", systemImage: "plus.circle.fill")
                .foregroundStyle(Palette.accentText)
        }
    }

    /// Other devices on the account that report a battery.
    private var batteryDevices: [DeviceInfo] {
        (model.state?.sortedDevices ?? []).filter { $0.id != model.deviceId && $0.snapshot?.battery != nil }
    }

    private func uniqueAgents(_ entries: [AIEntry]) -> [Agent] {
        var seen = Set<String>()
        var out: [Agent] = []
        for e in entries where !seen.contains(e.agent.agent) {
            seen.insert(e.agent.agent)
            out.append(e.agent)
        }
        return out
    }

    private func add(_ e: MixEntry) {
        var list = item.entries
        guard list.count < 8 else { return }
        list.append(e)
        item.entries = list
    }
}

// MARK: - QR／條碼

struct CodeFields: View {
    @Binding var item: ToolItem
    var canSave: Bool
    var save: () -> Void
    @State private var showPassword = false

    var body: some View {
        Section {
            Picker(selection: formatBinding) {
                Text(verbatim: "QR Code").tag("qr")
                Text("條碼").tag("bar")
            } label: {
                Text("格式")
            }
            .pickerStyle(.segmented)
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
        }
        if item.format == "qr" {
            qrSections
        } else {
            barSection
        }
        Section {
            CodePlate(format: item.format, content: item.content, padding: 14)
                .frame(height: item.format == "qr" ? 240 : 150)
                .frame(maxWidth: item.format == "qr" ? CGFloat(240) : CGFloat.infinity)
                .frame(maxWidth: .infinity)
                .listRowBackground(Color.clear)
            HStack(spacing: 12) {
                if let png = CodeImage.png(format: item.format, content: item.content) {
                    ShareLink(item: Image(uiImage: png), preview: SharePreview(item.displayName, image: Image(uiImage: png))) {
                        Text("分享圖片")
                            .font(.headline)
                            .frame(maxWidth: .infinity)
                            .frame(height: 50)
                            .foregroundStyle(Palette.text)
                            .background(Capsule().fill(Palette.raised))
                    }
                    .buttonStyle(.borderless)
                }
                Button(action: save) {
                    Text("存成方案")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .frame(height: 50)
                        .foregroundStyle(Palette.onAmber)
                        .background(Capsule().fill(Palette.amber))
                }
                .buttonStyle(.borderless)
                .disabled(!canSave)
                .opacity(canSave ? 1 : 0.5)
            }
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
        } header: {
            Text("預覽")
        } footer: {
            Text("QR 和條碼在這支 iPhone 上產生，內容不會傳到別的服務。")
        }
    }

    private var formatBinding: Binding<String> {
        Binding(get: { item.format == "qr" ? "qr" : "bar" }, set: { v in
            if v == "qr" {
                item.format = "qr"
                rebuild()
            } else if item.format == "qr" {
                item.format = "code128"
                item.content = item.field("barcode")
            }
        })
    }

    // QR

    @ViewBuilder
    private var qrSections: some View {
        Section {
            Picker(selection: Binding(get: { item.qrType.isEmpty ? "text" : item.qrType },
                                      set: { item.qrType = $0; rebuild() })) {
                Text("網址").tag("url")
                Text("文字").tag("text")
                Text(verbatim: "Wi-Fi").tag("wifi")
                Text("聯絡人").tag("contact")
            } label: {
                Text("類型")
            }
            .pickerStyle(.segmented)
        } header: {
            Text("類型")
        }
        Section {
            switch item.qrType {
            case "wifi":
                TextField(String(localized: "Wi-Fi 名稱"), text: field("ssid"))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                HStack {
                    if showPassword {
                        TextField(String(localized: "密碼"), text: field("password"))
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                    } else {
                        SecureField(String(localized: "密碼"), text: field("password"))
                    }
                    Button {
                        showPassword.toggle()
                    } label: {
                        Image(systemName: showPassword ? "eye.slash" : "eye")
                            .foregroundStyle(Palette.muted)
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel(showPassword ? Text("隱藏密碼") : Text("顯示密碼"))
                }
                Picker(selection: Binding(get: { security }, set: { setField("security", .string($0)) })) {
                    Text(verbatim: "WPA／WPA2／WPA3").tag("WPA")
                    Text(verbatim: "WEP").tag("WEP")
                    Text("沒有密碼").tag("nopass")
                } label: {
                    Text("加密方式")
                }
                Toggle(isOn: Binding(get: { item.fieldFlag("hidden") }, set: { setField("hidden", .bool($0)) })) {
                    Text("隱藏的網路")
                }
                .tint(Palette.amber)
            case "contact":
                TextField(String(localized: "姓名"), text: field("name"))
                TextField(String(localized: "電話"), text: field("phone"))
                    .keyboardType(.phonePad)
                TextField(String(localized: "Email"), text: field("email"))
                    .keyboardType(.emailAddress)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            case "url":
                TextField(String(localized: "網址"), text: field("url"), prompt: Text(verbatim: "https://dreamsworld.top"))
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            default:
                TextField(String(localized: "文字"), text: field("text"), axis: .vertical)
                    .lineLimit(3...8)
            }
        } header: {
            Text("內容")
        } footer: {
            if let p = CodeContent.problem(format: "qr", content: item.content), !item.content.isEmpty {
                Text(verbatim: p).foregroundStyle(Palette.crit)
            }
        }
    }

    private var security: String {
        let s = item.field("security")
        return ["WPA", "WEP", "nopass"].contains(s) ? s : "WPA"
    }

    private func field(_ key: String) -> Binding<String> {
        Binding(get: { item.field(key) }, set: { setField(key, .string(String($0.prefix(300)))) })
    }

    private func setField(_ key: String, _ value: JSONValue) {
        var f = item.fields
        f[key] = value
        item.fields = f
        rebuild()
    }

    /// The encoded text from the form.
    private func rebuild() {
        guard item.format == "qr" else { return }
        switch item.qrType {
        case "wifi":
            item.content = CodeContent.wifi(ssid: item.field("ssid"), password: item.field("password"),
                                            security: security, hidden: item.fieldFlag("hidden"))
        case "contact":
            item.content = CodeContent.vcard(name: item.field("name"), phone: item.field("phone"), email: item.field("email"))
        case "url":
            item.content = CodeContent.url(item.field("url"))
        default:
            item.content = item.field("text")
        }
    }

    // Barcode

    private var barSection: some View {
        Section {
            Picker(selection: Binding(get: { item.format }, set: { item.format = $0 })) {
                Text(verbatim: "Code 128").tag("code128")
                Text(verbatim: "EAN-13").tag("ean13")
            } label: {
                Text("條碼類型")
            }
            .pickerStyle(.segmented)
            TextField(item.format == "ean13" ? String(localized: "12 或 13 位數字") : String(localized: "會員號碼、條碼內容"),
                      text: Binding(get: { item.content }, set: { v in
                          item.content = v
                          var f = item.fields
                          f["barcode"] = .string(String(v.prefix(80)))
                          item.fields = f
                      }))
                .keyboardType(item.format == "ean13" ? .numberPad : .asciiCapable)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .font(.system(.body, design: .monospaced))
        } header: {
            Text("條碼")
        } footer: {
            barFooter
        }
    }

    @ViewBuilder
    private var barFooter: some View {
        if let p = CodeContent.problem(format: item.format, content: item.content) {
            Text(verbatim: p).foregroundStyle(item.content.isEmpty ? Palette.muted : Palette.crit)
        } else if item.format == "ean13", item.content.trimmingCharacters(in: .whitespaces).count == 12,
                  let d = CodeContent.ean13(item.content), let check = d.last {
            Text(verbatim: String(format: String(localized: "檢查碼會自動加上：%lld"), check))
        } else {
            Text("Code 128 可以用英文、數字和一般符號；EAN-13 是商品條碼。")
        }
    }
}

// MARK: - 世界時鐘

struct ClockFields: View {
    @Binding var item: ToolItem
    @State private var picking = false
    @State private var editMode: EditMode = .inactive

    var body: some View {
        let zones = item.zones
        Section {
            ForEach(Array(zones.enumerated()), id: \.offset) { n, z in
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        TextField(String(localized: "標籤"), text: labelBinding(n), prompt: Text(verbatim: ClockZone.city(z.tz)))
                            .font(.headline)
                        Text(verbatim: "\(z.tz) · \(ClockText.day(Date(), zone: z.timeZone))")
                            .font(.caption)
                            .foregroundStyle(Palette.muted)
                    }
                    Spacer()
                    TimelineView(.everyMinute) { ctx in
                        Text(verbatim: ClockText.time(ctx.date, zone: z.timeZone, h24: item.h24))
                            .font(.system(.title3, design: .rounded).weight(.heavy))
                            .monospacedDigit()
                            .foregroundStyle(Palette.text)
                    }
                    .fixedSize()
                }
            }
            .onMove { from, to in
                var list = item.zones
                list.move(fromOffsets: from, toOffset: to)
                item.zones = list
            }
            .onDelete { offsets in
                var list = item.zones
                list.remove(atOffsets: offsets)
                item.zones = list
            }
            Button {
                picking = true
            } label: {
                Label("新增時區", systemImage: "plus.circle.fill")
                    .foregroundStyle(Palette.accentText)
            }
            .disabled(zones.count >= 4)
        } header: {
            HStack {
                Text("時區")
                Spacer()
                Button(editMode == .active ? String(localized: "完成") : String(localized: "排序")) {
                    withAnimation { editMode = editMode == .active ? .inactive : .active }
                }
                .font(.footnote.weight(.semibold))
                .textCase(nil)
            }
        } footer: {
            Text("最多 4 個時區。標籤空白時顯示城市名稱。")
        }
        .environment(\.editMode, $editMode)
        Section {
            Toggle(isOn: $item.h24) {
                Text("24 小時制")
            }
            .tint(Palette.amber)
        }
        .sheet(isPresented: $picking) {
            TimeZonePicker { tz in
                var list = item.zones
                guard list.count < 4 else { return }
                list.append(ClockZone(tz: tz, label: ""))
                item.zones = list
            }
        }
    }

    private func labelBinding(_ n: Int) -> Binding<String> {
        Binding(get: {
            let z = item.zones
            return n < z.count ? z[n].label : ""
        }, set: { v in
            var z = item.zones
            guard n < z.count else { return }
            z[n].label = v
            item.zones = z
        })
    }
}

/// Every time zone the system knows, searchable by id or city.
struct TimeZonePicker: View {
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    var onPick: (String) -> Void

    private static let all: [String] = TimeZone.knownTimeZoneIdentifiers.sorted()

    var body: some View {
        NavigationStack {
            List(results, id: \.self) { tz in
                Button {
                    onPick(tz)
                    dismiss()
                } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(verbatim: ClockZone.city(tz))
                                .foregroundStyle(Palette.text)
                            Text(verbatim: tz)
                                .font(.caption)
                                .foregroundStyle(Palette.muted)
                        }
                        Spacer()
                        Text(verbatim: ClockText.time(Date(), zone: TimeZone(identifier: tz) ?? .current, h24: true))
                            .monospacedDigit()
                            .foregroundStyle(Palette.secondaryText)
                    }
                }
            }
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always))
            .navigationTitle(Text("選擇時區"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
            }
        }
    }

    private var results: [String] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        guard !q.isEmpty else { return Self.all }
        let spaced = q.replacingOccurrences(of: " ", with: "_")
        return Self.all.filter {
            let id = $0.lowercased()
            return id.contains(q) || id.contains(spaced) || ClockZone.city($0).lowercased().contains(q)
                || (TimeZone(identifier: $0)?.localizedName(for: .generic, locale: .current)?.lowercased().contains(q) ?? false)
        }
    }
}

// MARK: - 番茄鐘

struct PomodoroFields: View {
    @EnvironmentObject private var tools: WidgetsStore
    @Binding var item: ToolItem
    var isNew: Bool

    var body: some View {
        if !isNew {
            Section {
                HStack {
                    Spacer()
                    PomodoroControl(item: item, large: true)
                    Spacer()
                }
                HStack {
                    Button("重新開始") { tools.resetPomodoro(item) }
                    Spacer()
                    Button("跳到下一段") { tools.skipPomodoro(item) }
                }
                .buttonStyle(.borderless)
                .font(.subheadline.weight(.semibold))
            } footer: {
                Text("計時只在這支 iPhone 進行，不會同步；主畫面的番茄鐘小工具也能開始和暫停。")
            }
        }
        Section {
            Stepper(value: $item.workMinutes, in: 1...180) {
                Text(verbatim: String(format: String(localized: "專注 %lld 分鐘"), item.workMinutes))
            }
            Stepper(value: $item.shortMinutes, in: 1...180) {
                Text(verbatim: String(format: String(localized: "短休息 %lld 分鐘"), item.shortMinutes))
            }
            Stepper(value: $item.longMinutes, in: 1...180) {
                Text(verbatim: String(format: String(localized: "長休息 %lld 分鐘"), item.longMinutes))
            }
            Stepper(value: $item.rounds, in: 1...12) {
                Text(verbatim: String(format: String(localized: "%lld 輪後長休息"), item.rounds))
            }
        } header: {
            Text("時間")
        }
    }
}

// MARK: - 年度進度

struct ProgressFields: View {
    @Binding var item: ToolItem

    var body: some View {
        Section {
            TimelineView(.everyMinute) { ctx in
                let f = ProgressMath.fraction(item, now: ctx.date)
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text(verbatim: ProgressMath.label(item, now: ctx.date))
                            .font(.headline)
                            .foregroundStyle(Palette.text)
                        Spacer()
                        Text(verbatim: ProgressMath.percentText(f))
                            .font(.system(.title2, design: .rounded).weight(.heavy))
                            .monospacedDigit()
                            .foregroundStyle(Palette.accentText)
                    }
                    QuotaBar(value: (f ?? 0) * 100, color: Palette.amber, height: 8)
                }
                .padding(.vertical, 4)
            }
        }
        Section {
            Picker(selection: $item.period) {
                Text("今年").tag("year")
                Text("本月").tag("month")
                Text("本週").tag("week")
                Text("今天").tag("day")
                Text("自訂").tag("custom")
            } label: {
                Text("期間")
            }
            if item.period == "custom" {
                DatePicker(selection: day(\.start), displayedComponents: .date) {
                    Text("開始")
                }
                DatePicker(selection: day(\.end), displayedComponents: .date) {
                    Text("結束")
                }
            }
        } header: {
            Text("期間")
        } footer: {
            if item.period == "custom", ProgressMath.interval(item) == nil {
                Text("結束日要在開始日之後。").foregroundStyle(Palette.crit)
            } else {
                Text("一週從星期一開始。")
            }
        }
        .onChange(of: item.period) { _, p in
            if p == "custom" && item.start.isEmpty {
                let cal = DayString.calendar
                item.start = DayString.string(from: Date())
                item.end = DayString.string(from: cal.date(byAdding: .day, value: 30, to: Date()) ?? Date())
            }
        }
    }

    private func day(_ key: WritableKeyPath<ToolItem, String>) -> Binding<Date> {
        Binding(get: { DayString.date(item[keyPath: key]) ?? Date() },
                set: { item[keyPath: key] = DayString.string(from: $0) })
    }
}
