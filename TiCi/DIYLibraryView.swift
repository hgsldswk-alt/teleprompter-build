import SwiftUI

extension DIYKind {
    var title: String { self == .template ? L("稿件模板") : L("提词样式") }
    var icon: String { self == .template ? "doc.text" : "textformat.size" }
    var feature: PremiumFeature { self == .template ? .diyTemplate : .diyStyle }
}

struct DIYLibraryView: View {
    @ObservedObject var library: DIYStore
    @EnvironmentObject private var settings: SettingsStore
    @EnvironmentObject private var purchases: PurchaseStore
    @Environment(\.dismiss) private var dismiss
    var source: Script?
    var onTemplate: (Script, Int?) -> Void
    @State private var kind: DIYKind?
    @State private var creating: DIYKind?
    @State private var locked = false
    @State private var offer: PremiumOffer?
    @State private var share: ShareItems?
    @State private var message: String?
    @State private var publicNames: [UUID: String] = [:]
    @State private var sendText: Set<UUID> = []

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Picker(L("作品类型"), selection: $kind) {
                        Text(L("全部作品")).tag(nil as DIYKind?)
                        ForEach(DIYKind.allCases, id: \.self) { Text($0.title).tag(Optional($0)) }
                    }.pickerStyle(.segmented).accessibilityIdentifier("workKind")
                }
                Section(L("我的")) {
                    if let issue = library.loadIssue {
                        Label(issue.localizedDescription, systemImage: "exclamationmark.triangle").font(.footnote)
                    } else if visibleWorks.isEmpty {
                        Label(L("这里会保存你的作品"), systemImage: "rectangle.stack").foregroundStyle(.secondary)
                    }
                    ForEach(visibleWorks) { work in row(work) }
                }
                ForEach(kind.map { [$0] } ?? DIYKind.allCases, id: \.self) { type in
                    Section(type.title) {
                        Button { use(example(type)) } label: { Label(example(type).name, systemImage: type.icon) }
                        Button {
                            PremiumOffer.request(type.feature, purchases: purchases, offer: $offer, locked: { locked = true }) { _ in creating = type }
                        } label: { Label(L("自己做一个"), systemImage: "plus.circle.fill") }
                            .accessibilityIdentifier(type == .template ? "createWork" : "createStyle")
                    }
                }
            }
            .scrollContentBackground(.hidden).background(Design.background)
            .accessibilityElement(children: .contain).accessibilityIdentifier("diy-screen")
            .navigationTitle(L("我的作品"))
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button(L("完成")) { dismiss() } } }
            .sheet(item: $share) { ActivitySheet(items: $0.items) }
            .sheet(isPresented: Binding(get: { creating != nil }, set: { if !$0 { creating = nil } })) {
                if let creating { DIYCreationView(kind: creating, source: source, initial: settings.value, save: save) }
            }
            .sheet(isPresented: $locked) { PaywallView().environmentObject(purchases) }
            .premiumOffer($offer, source: "diy")
            .alert(L("提示"), isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
                Button(L("好")) { message = nil }
            } message: { Text(message ?? "") }
        }
    }

    private var visibleWorks: [DIYWork] { library.works.filter { kind == nil || $0.kind == kind } }

    private func example(_ kind: DIYKind) -> DIYWork {
        if kind == .style { return DIYWork(name: L("经典样式"), kind: .style, style: PortablePromptStyle(PromptSettings())) }
        return DIYWork(name: L("演讲开场模板"), kind: .template, body: L("{{开场}}\n\n{{要点}}\n\n{{结尾}}"), targetSeconds: 60)
    }

    private func row(_ work: DIYWork) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Button { use(work) } label: {
                    Label(work.name, systemImage: work.kind.icon).frame(maxWidth: .infinity, alignment: .leading)
                }.buttonStyle(.borderless).accessibilityIdentifier("useWork")
                Button { shareWork(work) } label: { Image(systemName: "square.and.arrow.up").frame(width: 44, height: 44) }
                    .buttonStyle(.borderless).accessibilityLabel(L("分享")).accessibilityIdentifier("shareWork")
            }
            DisclosureGroup(L("分享内容")) {
                TextField(L("公开名称"), text: Binding(get: { publicNames[work.id] ?? work.kind.title },
                                                     set: { publicNames[work.id] = $0 }))
                if work.kind == .template {
                    Toggle(L("附上模板文字与提示"), isOn: Binding(get: { sendText.contains(work.id) }, set: { enabled in
                        if enabled { sendText.insert(work.id) } else { sendText.remove(work.id) }
                    }))
                    if sendText.contains(work.id) {
                        Text(work.body ?? "").font(.footnote)
                        ForEach(work.cues ?? []) { cue in Text(cue.text).font(.caption) }
                    }
                }
                Text(L("卡片使用内置示例。")).font(.caption).foregroundStyle(.secondary)
            }.font(.subheadline)
        }
        .swipeActions {
            Button(role: .destructive) {
                do { try library.remove(work) } catch { message = error.localizedDescription }
            } label: { Label(L("删除"), systemImage: "trash") }
        }
    }

    private func use(_ work: DIYWork) {
        if let style = work.style {
            settings.applyPortableStyle(style)
            dismiss()
        } else {
            onTemplate(work.newScript(), work.targetSeconds)
            dismiss()
        }
    }

    private func save(_ work: DIYWork) throws {
        let feature = work.kind.feature
        guard purchases.hasLegacyOrPro || purchases.canPreview(feature) else { throw DIYTransferError.invalid }
        try library.add(work)
        if !purchases.hasLegacyOrPro { purchases.consumePreview(feature) }
    }

    private func shareWork(_ work: DIYWork) {
        do {
            let publicName = String((publicNames[work.id] ?? work.kind.title).trimmingCharacters(in: .whitespacesAndNewlines).prefix(60))
            let snapshot = work.shareCopy(publicName: publicName.isEmpty ? work.kind.title : publicName, includeText: sendText.contains(work.id))
            let data = try DIYTransfer.encode(snapshot)
            let url = try AppSharing.exportFile(name: snapshot.name, ext: DIYTransfer.fileExtension, data: data)
            let code = DIYTransfer.code(data)
            let importLink = code.flatMap { URL(string: "ticiprompt://import/" + $0) }
            let topics = work.kind == .template ? L("#提词器 #演讲练习") : L("#提词器 #口播")
            let artwork = ShareArtwork(title: snapshot.name, detail: L("{{开场}}\n\n{{要点}}\n\n{{结尾}}"),
                                       symbol: work.kind.icon, topics: topics, importURL: code.map { $0.count <= 350 } == true ? importLink : nil,
                                       style: snapshot.style)
            let caption = AppSharing.caption(topics, code: [importLink?.absoluteString, code].compactMap { $0 }.joined(separator: "\n"))
            var items: [Any] = [url, caption]
            if let image = artwork.render() { items.append(image) }
            share = ShareItems(items: items)
        } catch { message = error.localizedDescription }
    }
}

private struct DIYCreationView: View {
    let kind: DIYKind
    let source: Script?
    let save: (DIYWork) throws -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var bodyText = ""
    @State private var cues: [ScriptCue] = []
    @State private var paragraph = 0
    @State private var style: PromptSettings
    @State private var issue: String?

    init(kind: DIYKind, source: Script?, initial: PromptSettings, save: @escaping (DIYWork) throws -> Void) {
        self.kind = kind
        self.source = source
        self.save = save
        _style = State(initialValue: initial)
    }

    var body: some View {
        NavigationStack {
            Form {
                TextField(L("名称"), text: $name).accessibilityIdentifier("workName")
                if kind == .template {
                    Button(L("插入示例占位符")) {
                        bodyText = L("{{开场}}\n\n{{要点}}\n\n{{结尾}}"); cues = []
                    }
                    if let source {
                        Button(L("从当前稿件提取结构")) {
                            bodyText = (0..<ReadingPlan.paragraphs(source.body).count).map { "{{\($0 + 1)}}" }.joined(separator: "\n\n")
                            cues = source.cues.map { ScriptCue(paragraph: $0.paragraph, kind: $0.kind, text: "") }
                        }
                    }
                    TextEditor(text: $bodyText).frame(minHeight: 145).accessibilityIdentifier("templateBody")
                    TargetTimeControl(seconds: $style.targetSeconds)
                    templateCues
                } else {
                    DIYStyleSample(style: PortablePromptStyle(style))
                    PromptRhythmOptions(value: $style)
                    Stepper(String(format: L("字号 %d"), Int(style.fontSize)), value: $style.fontSize, in: 22...72)
                    Stepper(String(format: L("行距 %d"), Int(style.lineSpacing)), value: $style.lineSpacing, in: 0...36)
                    Picker(L("文字颜色"), selection: $style.textColor) {
                        ForEach(PromptColor.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    Toggle(L("水平镜像"), isOn: $style.mirrorHorizontal)
                    Toggle(L("垂直镜像"), isOn: $style.mirrorVertical)
                }
                if let issue { Label(issue, systemImage: "exclamationmark.circle") }
            }
            .accessibilityElement(children: .contain).accessibilityIdentifier("create-work-screen")
            .navigationTitle(kind.title)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(L("取消")) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(L("保存")) { commit() }
                        .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || (kind == .template && bodyText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty))
                        .accessibilityIdentifier("saveWork")
                }
            }
        }
    }

    private var templateCues: some View {
        let count = ReadingPlan.paragraphs(bodyText).count
        return DisclosureGroup(L("提示点")) {
            if count > 0 {
                Picker(L("跳到段落"), selection: Binding(get: { min(paragraph, count - 1) }, set: { paragraph = $0 })) {
                    ForEach(0..<count, id: \.self) { index in Text(String(index + 1)).tag(index) }
                }
                ForEach(ScriptCue.Kind.allCases, id: \.self) { kind in
                    let current = min(paragraph, count - 1)
                    Toggle(kind.title, isOn: Binding(get: { cues.contains { $0.paragraph == current && $0.kind == kind } }, set: { enabled in
                        cues.removeAll { $0.paragraph == current && $0.kind == kind }
                        if enabled { cues.append(ScriptCue(paragraph: current, kind: kind, text: "")) }
                    }))
                }
            }
        }.disabled(count == 0)
    }

    private func commit() {
        let title = String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(60))
        let count = ReadingPlan.paragraphs(bodyText).count
        let work = kind == .template
            ? DIYWork(name: title, kind: kind, body: bodyText, cues: cues.filter { $0.paragraph < count }, targetSeconds: style.targetSeconds)
            : DIYWork(name: title, kind: kind, style: PortablePromptStyle(style))
        do {
            _ = try DIYTransfer.encode(work)
            try save(work)
            dismiss()
        } catch { issue = error.localizedDescription }
    }
}

struct DIYStyleSample: View {
    let style: PortablePromptStyle

    var body: some View {
        let value = style.applied(to: PromptSettings())
        Text(L("让表达\n更自然")).font(.system(size: value.fontSize * 0.6, weight: .semibold))
            .lineSpacing(value.lineSpacing * 0.6)
            .foregroundStyle(Color(uiColor: Design.promptColor(value.textColor)))
            .scaleEffect(x: value.mirrorHorizontal ? -1 : 1, y: value.mirrorVertical ? -1 : 1)
            .frame(maxWidth: .infinity, minHeight: 96)
            .background(Design.ink, in: RoundedRectangle(cornerRadius: 16))
    }
}

struct DIYImportView: View {
    let work: DIYWork
    let add: () throws -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var issue: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Label(work.kind.title, systemImage: work.kind.icon).foregroundStyle(Design.amber)
                    Text(work.name).font(.title2.bold())
                    if let style = work.style { DIYStyleSample(style: style) }
                    if let body = work.body { Text(body).lineLimit(10) }
                    if let seconds = work.targetSeconds, seconds > 0 { Text(L("目标时长") + " " + durationText(seconds)) }
                    if let issue { Label(issue, systemImage: "exclamationmark.circle") }
                    Button {
                        do { try add(); dismiss() } catch { issue = error.localizedDescription }
                    } label: { Label(L("加入我的"), systemImage: "plus").frame(maxWidth: .infinity) }
                        .buttonStyle(PrimaryButtonStyle()).accessibilityIdentifier("addImportedWork")
                }.padding(24)
            }.background(Design.background)
                .accessibilityElement(children: .contain).accessibilityIdentifier("import-work-screen")
                .navigationTitle(L("导入作品"))
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button(L("取消")) { dismiss() } } }
        }
    }
}
