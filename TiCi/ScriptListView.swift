import SwiftUI
import UniformTypeIdentifiers
import AVKit

private enum LibrarySheet: Identifiable {
    case editor(Script), share(ShareItems), work(DIYWork), my(Script?), demoClipTools
    var id: String {
        switch self {
        case .editor(let script): return "edit-" + script.id.uuidString
        case .share(let items): return items.id.uuidString
        case .work(let work): return work.id.uuidString
        case .my: return "my-works"
        case .demoClipTools: return "demo-clip-tools"
        }
    }
}

struct ScriptListView: View {
    @EnvironmentObject private var store: ScriptStore
    @EnvironmentObject private var settings: SettingsStore
    @EnvironmentObject private var videos: VideoSaver
    @EnvironmentObject private var purchases: PurchaseStore
    @Environment(\.scenePhase) private var phase
    @EnvironmentObject private var diy: DIYStore
    @State private var sheet: LibrarySheet?
    @State private var query = ""
    @AppStorage("scriptSort") private var sort: ScriptSort = .modified
    @State private var editMode: EditMode = .inactive
    @State private var templateDraft: Script?
    @State private var showFirstPrompt = false
    @State private var importedWorkReady = false
    @State private var incomingWorks: [DIYWork] = []
    @State private var importNotices: [String] = []
    @AppStorage("seenVersionExample") private var seenExample = false
    @State private var selected: Script?
    @State private var launchVoicePreview = false
    @State private var importing = false
    @State private var showSettings = false
    @State private var showPaywall = false
    @State private var showPending = false
    @State private var showFirstPaywall = false
    @State private var previewOffer: PremiumOffer?
    @State private var showMilestone = false
    @State private var message: String?
    @State private var prepared = false
    @State private var busy = false
    @State private var canPaste = UIPasteboard.general.hasStrings
    @State private var friendStyle: SharedStyle?

    private var reviewHome: Bool {
        prepared && selected == nil && sheet == nil && !showFirstPrompt && templateDraft == nil && !showSettings && !showPending && !showPaywall
            && !showFirstPaywall && !showMilestone && !videos.milestone && !purchases.firstOfferPending && previewOffer == nil
            && !importing && !busy && friendStyle == nil && message == nil
            && videos.message == nil && !videos.saving && !videos.recovering && !videos.preparingShare && !purchases.busy
            && store.errorMessage == nil
    }

    var body: some View {
        NavigationStack {
            List {
                if !importNotices.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Label(L("检查导入结果"), systemImage: "doc.badge.ellipsis").font(.headline)
                            Spacer()
                            Button { importNotices = [] } label: { Image(systemName: "xmark.circle") }
                                .buttonStyle(.borderless).accessibilityLabel(L("关闭提示"))
                        }
                        ForEach(Array(importNotices.enumerated()), id: \.offset) { _, notice in Text(notice).font(.footnote) }
                    }.foregroundStyle(Color(hex: 0x624112)).padding(.vertical, 8)
                        .listRowBackground(Color(hex: 0xF5D59B))
                        .accessibilityElement(children: .contain).accessibilityIdentifier("import-notices")
                }
                if !videos.pending.isEmpty || Demo.has("-pending") {
                    Button { showPending = true } label: {
                        Label(String(format: L("%d 条视频还没存到相册"), max(Demo.has("-pending") ? 1 : 0, videos.pending.count)), systemImage: "tray.and.arrow.down")
                            .font(.subheadline.weight(.medium)).foregroundStyle(Design.amber)
                    }.accessibilityIdentifier("pendingBanner").listRowBackground(Design.card)
                }
                if let example = store.scripts.first(where: { $0.id == store.seededExampleID }), !seenExample, store.scripts.count == 1 {
                    Button { selected = example } label: {
                        Label(L("用示例试提词"), systemImage: "text.rectangle")
                            .font(.headline).frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 10)
                    }.accessibilityIdentifier("openExample")
                        .listRowBackground(LinearGradient(colors: [Design.amber.opacity(0.45), Design.card], startPoint: .topLeading, endPoint: .bottomTrailing))
                }
                if store.scripts.isEmpty {
                    ContentUnavailableView {
                        Label(L("还没有稿件，新增或导入一篇"), systemImage: "folder.badge.plus")
                    } description: { EmptyView() } actions: {
                        Button(L("新建稿件")) { sheet = .editor(Script(title: "", body: "")) }.buttonStyle(PrimaryButtonStyle())
                    }.listRowBackground(Color.clear).listRowSeparator(.hidden)
                } else if !query.isEmpty && sort.apply(store.scripts, query: query).isEmpty {
                    ContentUnavailableView.search(text: query).listRowBackground(Color.clear)
                }
                ForEach(sort.apply(store.scripts, query: query)) { script in
                    let identifier = "script-" + script.id.uuidString
                    Button { selected = script } label: {
                        ScriptCard(script: script, settings: settings.value)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier(identifier)
                    .listRowBackground(RoundedRectangle(cornerRadius: 18).fill(Design.card))
                    .listRowSeparator(.hidden)
                    .listRowInsets(EdgeInsets(top: 18, leading: 20, bottom: 18, trailing: 20))
                    .swipeActions(edge: .trailing) {
                        Button(role: .destructive) { store.delete(script) } label: { Label(L("删除"), systemImage: "trash") }.accessibilityIdentifier("delete-" + identifier)
                    }
                    .contextMenu {
                        Button { sheet = .editor(script) } label: { Label(L("编辑"), systemImage: "pencil") }.accessibilityIdentifier("edit-" + identifier)
                        Button {
                            store.save(script.copy(title: script.title + " " + L("副本")))
                        } label: { Label(L("复制稿件"), systemImage: "doc.on.doc") }
                        Button { shareCode(script) } label: { Label(L("分享口令"), systemImage: "text.bubble") }
                        Button { UIPasteboard.general.string = script.body } label: { Label(L("复制正文"), systemImage: "doc.on.clipboard") }
                        Button { export(script) } label: { Label(L("导出 TXT"), systemImage: "square.and.arrow.up") }
                        Button { export(script, rich: true) } label: { Label(L("导出 RTF"), systemImage: "text.document") }
                        Button { sheet = .my(script) } label: { Label(L("稿件模板"), systemImage: "doc.text") }
                    }
                    .moveDisabled(sort != .manual || !query.isEmpty)
                }.onMove { source, destination in
                    guard sort == .manual, query.isEmpty else { return }
                    store.move(source, to: destination)
                }
                if let script = store.scripts.first, !purchases.hasLegacyOrPro, purchases.canPreview(.voice) {
                    Button {
                        settings.value.cameraMode = false
                        launchVoicePreview = true
                        selected = script
                    } label: {
                        Label(L("尝鲜一次语音跟随"), systemImage: "waveform")
                    }.accessibilityIdentifier("tryVoiceFollow")
                }
            }
            .listStyle(.insetGrouped).listRowSpacing(12).scrollContentBackground(.hidden)
            .background(Design.background)
            .navigationTitle(L("稿件"))
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: Text(L("搜索稿件")))
            .environment(\.editMode, $editMode)
            .onChange(of: sort) { _, choice in editMode = choice == .manual && query.isEmpty ? .active : .inactive }
            .onChange(of: query) { _, value in if !value.isEmpty { editMode = .inactive } }
            .accessibilityElement(children: .contain).accessibilityIdentifier("library-screen")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { showSettings = true } label: { Image(systemName: "gearshape") }
                        .accessibilityLabel(L("设置")).accessibilityIdentifier("openSettings")
                }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button { sheet = .my(nil) } label: { Image(systemName: "rectangle.stack") }
                        .accessibilityLabel(L("我的作品")).accessibilityIdentifier("openDIY")
                    libraryMenu
                    Button { sheet = .editor(Script(title: "", body: "")) } label: { Image(systemName: "plus") }
                        .accessibilityLabel(L("新建稿件")).accessibilityIdentifier("newScript")
                }
            }
            .safeAreaInset(edge: .bottom) {
                VStack(spacing: 10) {
                    if store.deleted != nil {
                        HStack {
                            Text(L("稿件已删除")).font(.subheadline)
                            Spacer()
                            Button(L("撤销")) { store.restoreDeleted() }.fontWeight(.semibold).accessibilityIdentifier("undoDelete")
                        }.padding().background(Design.card, in: RoundedRectangle(cornerRadius: 16))
                    }
                    HStack(spacing: 10) {
                        Button { importing = true } label: { Label(L("导入文件"), systemImage: "square.and.arrow.down").frame(maxWidth: .infinity) }
                            .buttonStyle(SecondaryButtonStyle()).accessibilityIdentifier("importFile")
                        if canPaste {
                            PasteButton(payloadType: String.self) { values in if let text = values.first { importText(text) } }
                                .buttonBorderShape(.capsule).tint(Design.card).foregroundStyle(Design.text).labelStyle(.titleAndIcon)
                                .frame(minHeight: 44).accessibilityIdentifier("pasteScript")
                        }
                    }
                }.padding(.horizontal, 20).padding(.bottom, 10).background(.ultraThinMaterial)
            }
            .overlay { if busy { ProgressView().padding(24).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16)) } }
        }
        .foregroundStyle(Design.text)
        .opacity(purchases.firstOfferPending || showFirstPaywall ? 0 : 1)
        .accessibilityHidden(purchases.firstOfferPending || showFirstPaywall)
        .allowsHitTesting(!purchases.firstOfferPending && !showFirstPaywall)
        .overlay {
            if purchases.firstOfferPending && !purchases.entitlementsLoaded {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity).background(Design.background)
            }
        }
        .sheet(item: $sheet, onDismiss: {
            if let draft = templateDraft {
                templateDraft = nil
                sheet = .editor(draft)
            } else if !incomingWorks.isEmpty {
                sheet = .work(incomingWorks.removeFirst())
            } else if importedWorkReady {
                importedWorkReady = false
                sheet = .my(nil)
            }
        }) { destination in
            switch destination {
            case .editor(let script): ScriptEditorView(script: script).environmentObject(store).environmentObject(settings)
            case .share(let items): ActivitySheet(items: items.items)
            case .demoClipTools: ClipToolsView(video: nil, language: "en-US").environmentObject(videos)
            case .work(let work):
                DIYImportView(work: work) {
                    try diy.add(work)
                    templateDraft = nil
                    importedWorkReady = true
                }
            case .my(let script):
                DIYLibraryView(library: diy, source: script) { draft, seconds in
                    if let seconds { settings.value.targetSeconds = seconds }
                    templateDraft = draft
                }.environmentObject(settings).environmentObject(purchases)
            }
        }
        .fullScreenCover(item: $selected, onDismiss: { launchVoicePreview = false }) {
            PrompterView(script: $0, initialVoicePreview: launchVoicePreview)
                .environmentObject(store).environmentObject(settings).environmentObject(videos).environmentObject(purchases)
        }
        .sheet(isPresented: $showSettings) { SettingsView().environmentObject(settings).environmentObject(purchases).environmentObject(videos) }
        .sheet(isPresented: Binding(get: { !Launch.isFree && showPaywall }, set: { showPaywall = $0 })) { PaywallView() }
        .fullScreenCover(isPresented: $showFirstPaywall) {
            PaywallView(firstOpen: true).onAppear { purchases.finishFirstOffer() }
        }
        .premiumOffer($previewOffer, source: "library")
        .sheet(isPresented: $showPending) { PendingVideosView().environmentObject(videos) }
        .sheet(isPresented: $showMilestone) { MilestoneCard().environmentObject(videos) }
        .sheet(isPresented: $showFirstPrompt) { MilestoneCard(firstPrompt: true).environmentObject(videos) }
        .onOpenURL(perform: receiveWork)
        .onChange(of: selected) { _, script in
            if let script {
                if script.id == store.seededExampleID { seenExample = true }
            } else if settings.firstPromptCardPending, settings.showMilestonePrompts, !showMilestone {
                settings.firstPromptCardPending = false
                showFirstPrompt = true
            }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: Self.importTypes, allowsMultipleSelection: true) { result in
            switch result {
            case .success(let urls): importFiles(urls)
            case .failure(let error): message = error.localizedDescription
            }
        }
        .confirmationDialog(L("套用朋友的文字设置？"), isPresented: Binding(get: { friendStyle != nil }, set: { if !$0 { friendStyle = nil } }), titleVisibility: .visible) {
            Button(L("套用")) {
                if let style = friendStyle { settings.applyPortableStyle(PortablePromptStyle(style.applied(to: settings.value))) }
                friendStyle = nil
            }.accessibilityIdentifier("applyFriendStyle")
            Button(L("保持我的设置"), role: .cancel) { friendStyle = nil }
        } message: { Text(L("字号、行距、颜色和滚动速度会和朋友一样，随时可以在 Aa 里改回。")) }
        .alert(L("提示"), isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button(L("好")) { message = nil }.accessibilityIdentifier("dismissMessage")
        } message: { Text(message ?? "") }
        .task(id: purchases.entitlementsLoaded) {
            if purchases.entitlementsLoaded && purchases.firstOfferPending { showFirstPaywall = true }
        }
        .onChange(of: store.errorMessage) { _, value in if let value { message = value; store.clearError() } }
        .onChange(of: videos.message) { _, value in
            if let value, selected == nil, !showPending { message = value; videos.message = nil }
        }
        .onChange(of: videos.milestone) { _, value in
            if value, selected == nil { showMilestone = settings.showMilestonePrompts; videos.milestone = false }
        }
        .reviewAfterCoreAction(when: reviewHome)
        .onChange(of: phase) { _, value in
            if value == .active { canPaste = UIPasteboard.general.hasStrings }
            if value == .active { Task { await purchases.refresh() }; if selected == nil { videos.refreshPending() } }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIPasteboard.changedNotification)) { _ in canPaste = UIPasteboard.general.hasStrings }
        .onChange(of: selected) { _, value in
            if value == nil { videos.refreshPending(); if videos.milestone { showMilestone = settings.showMilestonePrompts; videos.milestone = false } }
        }
        .task {
            guard !prepared else { return }
            prepared = true
            store.recoverUndo()
            if let error = store.errorMessage { message = error; store.clearError() }
            if let code = Demo.argument("-import-code") { importText(code) }
            if Demo.has("-diy") { sheet = .my(nil) }
            if Demo.has("-work-import"), let work = diy.works.first,
               let data = try? DIYTransfer.encode(work), let code = DIYTransfer.code(data) { importText(code) }
            if Demo.has("-work-newer") {
                do { sheet = .work(try DIYTransfer.decode(Data(#"{"version":2}"#.utf8))) }
                catch { message = error.localizedDescription }
            }
            if Demo.has("-clip-tools") && !Demo.has("-audio-fixture") { sheet = .demoClipTools }
            else if Demo.has("-prompter") || Demo.has("-camera") || Demo.has("-settings") || Demo.has("-savesheet") || Demo.has("-legacy-quota") || Demo.has("-rhythm") || Demo.has("-audio-fixture") {
                settings.value.cameraMode = Demo.has("-camera")
                settings.value.scrollMode = Demo.has("-voice") ? .voice : .constant
                selected = store.scripts.first(where: { $0.title == L("基础提词示例") || $0.title == L("试一试语音跟随") }) ?? store.scripts.first
            } else if Demo.has("-paywall") { showPaywall = true }
            else if Demo.has("-milestone") { showMilestone = true }
        }
    }

    private static var importTypes: [UTType] {
        [.plainText, .rtf, .pdf, UTType(exportedAs: DIYTransfer.fileType), UTType(exportedAs: ScriptBackup.type)]
            + ["md", "docx", "doc"].compactMap { UTType(filenameExtension: $0) }
    }

    private var libraryMenu: some View {
        Menu {
            Picker(L("排序"), selection: $sort) {
                Text(L("最近改稿")).tag(ScriptSort.modified)
                Text(L("按标题")).tag(ScriptSort.title)
                Text(L("手动排序")).tag(ScriptSort.manual)
                Text(L("最近开拍")).tag(ScriptSort.recent)
            }
            if sort == .manual {
                Button(editMode.isEditing ? L("完成") : L("调整顺序")) {
                    editMode = editMode.isEditing ? .inactive : .active
                }
            }
            Button { backup() } label: { Label(L("导出稿件备份"), systemImage: "archivebox") }
        } label: { Image(systemName: "ellipsis.circle") }
            .accessibilityLabel(L("稿件选项")).accessibilityIdentifier("libraryOptions")
    }

    private func backup() {
        do {
            let url = try AppSharing.exportFile(name: L("稿件备份"), ext: ScriptBackup.fileExtension, data: ScriptBackup.encode(store.scripts))
            sheet = .share(ShareItems(items: [url]))
        } catch { message = error.localizedDescription }
    }

    private func receiveWork(_ url: URL) {
        do { sheet = .work(try DIYTransfer.read(url)) }
        catch { message = error.localizedDescription }
    }

    private func importFiles(_ urls: [URL]) {
        busy = true
        Task {
            var warnings: [String] = []
            var works: [DIYWork] = []
            for url in urls {
                do {
                    switch url.pathExtension.lowercased() {
                    case DIYTransfer.fileExtension:
                        works.append(try DIYTransfer.read(url))
                    case ScriptBackup.fileExtension:
                        for script in try ScriptBackup.read(url) where !store.save(script) {
                            warnings.append(script.title + " · " + (store.errorMessage ?? L("无法保存")))
                        }
                    default:
                        let ext = url.pathExtension.lowercased()
                        let result = if ext == "rtf" || ext == "doc" {
                            try TextImporter.readWithWarnings(url: url)
                        } else {
                            try await Task.detached(priority: .userInitiated) { try TextImporter.readWithWarnings(url: url) }.value
                        }
                        if !store.save(result.script) { throw ImportError.unreadable }
                        if !result.blankPages.isEmpty {
                            warnings.append(url.lastPathComponent + " · " + String(format: L("已导入可读页，无文字的页：%@"), result.blankPages.map(String.init).joined(separator: ", ")))
                        }
                    }
                } catch { warnings.append(url.lastPathComponent + " · " + error.localizedDescription) }
                await Task.yield()
            }
            busy = false
            if let work = works.first {
                incomingWorks.append(contentsOf: works.dropFirst())
                sheet = .work(work)
            }
            importNotices = warnings
        }
    }

    private func importText(_ text: String) {
        do {
            if let work = try DIYTransfer.decodeCode(in: text) { sheet = .work(work); return }
        } catch { message = error.localizedDescription; return }
        if let shared = ShareCode.decodeWithStyle(text) {
            guard store.save(shared.script.copy()) else { return }
            if let style = shared.style, style.applied(to: settings.value) != settings.value { friendStyle = style }
            return
        }
        if text.contains(ShareCode.marker) || text.contains("#TeleprompterScript#") { message = L("稿件口令无效或过大，请重新复制完整口令。"); return }
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        sheet = .editor(Script(title: String(text.split(whereSeparator: \.isNewline).first?.prefix(40) ?? ""), body: text))
    }
    private func shareCode(_ script: Script) {
        guard let code = ShareCode.encode(script, style: SharedStyle(settings.value)) else { message = L("稿件口令超过 200 KB，请改用 TXT 分享。"); return }
        let text = String(format: L("「%@」的提词稿件。复制这整段，打开「提词器」点「粘贴」即可导入，字号和滚动速度也一起带上："), script.title) + "\n" + code
        sheet = .share(ShareItems(items: [text + "\n" + AppSharing.caption(L("#提词器 #口播"))]))
    }

    private func export(_ script: Script, rich: Bool = false) {
        do { sheet = .share(ShareItems(items: [try AppSharing.textFile(script, rich: rich)])) }
        catch { message = error.localizedDescription }
    }
}

private struct ScriptCard: View {
    let script: Script
    let settings: PromptSettings
    @State private var count = 0
    @State private var seconds = 0
    @ScaledMetric(relativeTo: .headline) private var titleSize: CGFloat = 17
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text(script.title.isEmpty ? L("未命名稿件") : script.title).font(.system(size: titleSize, weight: .semibold)).lineLimit(2).accessibilityIdentifier("scriptTitleLabel-" + script.id.uuidString)
                Spacer(minLength: 12)
                Image(systemName: "arrow.up.right").font(.subheadline).foregroundStyle(Design.amber)
            }
            Text(script.body.prefix(160)).font(.subheadline).foregroundStyle(.secondary).lineLimit(1).multilineTextAlignment(.leading)
            HStack(spacing: 6) {
                Text(String(format: script.containsHan ? L("%@ 字") : L("%@ 词"), count.formatted())).accessibilityIdentifier("scriptWordCount-" + script.id.uuidString)
                Text("·")
                Text(seconds >= 3600 ? String(format: L("约 %d 小时 %d 分"), seconds / 3600, (seconds % 3600) / 60) : String(format: L("约 %d 分 %d 秒"), seconds / 60, seconds % 60))
            }.font(.caption).monospacedDigit().foregroundStyle(.secondary)
        }
        .padding(.vertical, 4)
        .task(id: "\(script.modifiedAt.timeIntervalSince1970)-\(settings.chineseRate)-\(settings.englishRate)-\(settings.speed)") {
            let result = await Task.detached(priority: .userInitiated) {
                (script.wordCount, script.estimatedSeconds(chineseRate: settings.chineseRate * settings.speed, englishRate: settings.englishRate * settings.speed))
            }.value
            count = result.0; seconds = result.1
        }
    }
}

struct PendingVideosView: View {
    @EnvironmentObject private var videos: VideoSaver
    @Environment(\.dismiss) private var dismiss
    @State private var share: ShareItems?
    @State private var playback: PendingVideo?
    @State private var clip: PendingVideo?
    var body: some View {
        NavigationStack {
            List {
                Text(L("视频原文件保存在应用内。允许添加到相册后可重试，也可通过分享导出。")).font(.subheadline).foregroundStyle(.secondary)
                if let message = videos.message {
                    Text(message).font(.footnote).accessibilityIdentifier("pendingResult")
                }
                ForEach(videos.pending) { video in
                    VStack(alignment: .leading, spacing: 12) {
                        if let date = video.createdAt {
                            Label(date.formatted(date: .abbreviated, time: .shortened), systemImage: "video")
                                .accessibilityIdentifier("pendingDate-" + video.id)
                        } else {
                            Label(L("待保存视频"), systemImage: "video")
                        }
                        if let duration = video.duration, duration.isFinite, duration > 0 {
                            Text(durationText(Int(duration))).monospacedDigit().accessibilityIdentifier("pendingDuration-" + video.id)
                        }
                        if video.audioFailed { Text(L("麦克风录音异常，原片已保留。")).font(.footnote) }
                        VStack(alignment: .leading, spacing: 6) {
                            Button(L("播放视频")) { playback = video }.accessibilityIdentifier("playPending-" + video.id)
                            Button(L("重试存到相册")) { Task { await videos.save(video) } }.accessibilityIdentifier("retrySave-" + video.id)
                            Button(L("分享导出")) {
                                Task { if let url = await videos.exportForSharing(video) {
                                    share = ShareItems(items: [url, AppSharing.caption(L("#提词器 #口播"))])
                                } }
                            }.accessibilityIdentifier("exportPending-" + video.id)
                            Button(L("裁切与字幕")) { clip = video }.accessibilityIdentifier("clipPending-" + video.id)
                        }
                        .buttonStyle(.bordered).disabled(videos.saving || videos.preparingShare)
                    }.padding(.vertical, 8)
                }
                Button(L("去设置打开")) { if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) } }
            }
            .accessibilityElement(children: .contain).accessibilityIdentifier("pending-screen")
            .navigationTitle(L("待保存视频"))
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button(L("完成")) { dismiss() } } }
            .sheet(item: $share) { ActivitySheet(items: $0.items) }
            .sheet(isPresented: Binding(get: { playback != nil }, set: { if !$0 { playback = nil } })) {
                if let playback { PendingVideoPlayer(url: playback.url) }
            }
            .sheet(isPresented: Binding(get: { clip != nil }, set: { if !$0 { clip = nil } })) {
                if let clip { ClipToolsView(video: clip, language: Locale.current.identifier).environmentObject(videos) }
            }
            .task { videos.refreshPending() }
            .onDisappear { videos.message = nil }
        }
    }
}

private struct PendingVideoPlayer: View {
    @Environment(\.dismiss) private var dismiss
    @State private var player: AVPlayer

    init(url: URL) { _player = State(initialValue: AVPlayer(url: url)) }

    var body: some View {
        NavigationStack {
            VideoPlayer(player: player)
                .accessibilityIdentifier("pendingPlayer")
                .navigationTitle(L("播放视频"))
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button(L("完成")) { dismiss() } } }
                .task { player.play() }
        }.onDisappear { player.pause() }
    }
}
