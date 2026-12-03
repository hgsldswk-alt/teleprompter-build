import SwiftUI

struct ScriptEditorView: View {
    @EnvironmentObject private var store: ScriptStore
    @EnvironmentObject private var settings: SettingsStore
    @Environment(\.dismiss) private var dismiss
    @State var script: Script
    @State private var count = 0
    @State private var seconds = 0
    @State private var message: String?
    @State private var rich: NSAttributedString?
    @State private var command: ScriptFormatting?
    @State private var revision = 0
    @State private var focusRevision = 0
    @State private var selection = 0
    @State private var showCues = false
    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 16) {
                TextField(L("标题"), text: $script.title).font(.title2.weight(.semibold)).submitLabel(.next).onSubmit { focusRevision += 1 }.accessibilityIdentifier("scriptTitle")
                Divider()
                formattingBar
                RichScriptEditor(initial: script, command: command, revision: revision, focusRevision: focusRevision,
                                 onEdit: { rich = $0; script.body = $0.string }, onSelection: { selection = $0 }, onReplace: relocateCues)
                HStack {
                    Text(String(format: L("%d 字 / 词"), count))
                    Spacer()
                    Text(L("预计时长") + " " + durationText(seconds)).monospacedDigit()
                }.font(.footnote).foregroundStyle(.secondary)
            }.padding(24).background(Design.background)
                .navigationTitle(L("编辑稿件")).navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button(L("取消")) { dismiss() }.accessibilityIdentifier("cancelEditor") }
                    ToolbarItem(placement: .confirmationAction) {
                        Button(L("保存")) {
                            if let rich {
                                do { script.richText = try RichScriptText.rtf(rich) }
                                catch { message = error.localizedDescription; return }
                            }
                            script.title = script.title.trimmingCharacters(in: .whitespacesAndNewlines)
                            if script.title.isEmpty { script.title = L("未命名稿件") }
                            script.readingOffset = min(script.readingOffset, script.body.utf16.count)
                            script.modifiedAt = Date()
                            if store.save(script) { dismiss() } else { message = store.errorMessage }
                        }.fontWeight(.semibold).disabled(script.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty).accessibilityIdentifier("saveScript")
                    }
                }
                .sheet(isPresented: $showCues) { cueEditor }
                .task {
                    guard script.body.isEmpty else { return }
                    do { try await Task.sleep(for: .milliseconds(450)) } catch { return }
                    focusRevision += 1
                }
                .task(id: script.body) {
                    do { try await Task.sleep(for: .milliseconds(200)) } catch { return }
                    let snapshot = script
                    let rates = settings.value
                    let metrics = await Task.detached(priority: .userInitiated) { (snapshot.wordCount, snapshot.estimatedSeconds(chineseRate: rates.chineseRate * rates.speed, englishRate: rates.englishRate * rates.speed)) }.value
                    guard !Task.isCancelled else { return }
                    count = metrics.0; seconds = metrics.1
                }
                .alert(L("无法保存"), isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) { Button(L("好")) { message = nil } } message: { Text(message ?? "") }
        }
    }

    private var formattingBar: some View {
        HStack {
            formatButton(.bold, "bold", L("粗体"))
            formatButton(.italic, "italic", L("斜体"))
            formatButton(.underline, "underline", L("下划线"))
            Menu {
                Button(L("默认颜色")) { format(.color(.warmWhite)) }
                Button(L("琥珀")) { format(.color(.amber)) }
                Button(L("绿色")) { format(.color(.green)) }
                Button(L("白色")) { format(.color(.white)) }
            } label: { Image(systemName: "paintpalette").frame(minWidth: 44, minHeight: 44) }
            Spacer()
            Button { showCues = true } label: { Label(L("提示点"), systemImage: "bookmark").frame(minHeight: 44) }
                .accessibilityIdentifier("editCue")
        }.font(.subheadline)
    }

    private func formatButton(_ command: ScriptFormatting, _ symbol: String, _ title: String) -> some View {
        Button { format(command) } label: { Image(systemName: symbol).frame(minWidth: 44, minHeight: 44) }
            .accessibilityLabel(title)
    }

    private func format(_ value: ScriptFormatting) { command = value; revision += 1 }

    private var cueEditor: some View {
        let starts = ReadingPlan.paragraphs(script.body)
        let paragraph = starts.lastIndex(where: { $0 <= selection }) ?? 0
        return NavigationStack {
            List {
                ForEach(ScriptCue.Kind.allCases, id: \.self) { kind in
                    Button {
                        if script.cues.contains(where: { $0.paragraph == paragraph && $0.kind == kind }) {
                            script.cues.removeAll { $0.paragraph == paragraph && $0.kind == kind }
                        } else { script.cues.append(ScriptCue(paragraph: paragraph, kind: kind, text: kind.title)) }
                        showCues = false
                    } label: {
                        Label(kind.title, systemImage: script.cues.contains(where: { $0.paragraph == paragraph && $0.kind == kind }) ? "checkmark.circle.fill" : "bookmark")
                    }.disabled(starts.isEmpty).accessibilityIdentifier("cue-" + kind.rawValue)
                }
            }
            .accessibilityElement(children: .contain).accessibilityIdentifier("cue-screen")
            .navigationTitle(String(format: L("第 %d 段的提示点"), paragraph + 1))
        }.presentationDetents([.medium])
    }

    private func relocateCues(_ range: NSRange, _ replacement: String, _ old: String) {
        guard !script.cues.isEmpty else { return }
        script.cues = CueEditing.relocate(script.cues, in: old, range: range, replacement: replacement)
    }
}
