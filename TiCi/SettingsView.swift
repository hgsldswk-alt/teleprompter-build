import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var settings: SettingsStore
    @EnvironmentObject private var purchases: PurchaseStore
    @EnvironmentObject private var videos: VideoSaver
    @Environment(\.openURL) private var openURL
    @Environment(\.dismiss) private var dismiss
    @State private var showPaywall = false
    @State private var showRemote = false
    @State private var showRecommendation = false
    @State private var previewOffer: PremiumOffer?
    @State private var showStatistics = false
    @State private var showMonthly = false
    @State private var emailFallback = false
    private let email = "2522855586@qq.com"
    private var version: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0" }
    var body: some View {
        NavigationStack {
            Form {
                Section {
                    if !Launch.isFree {
                        Button { showPaywall = true } label: {
                            PremiumCard(title: purchases.entitlement.isPro ? L("已买断") : L("解锁高级版"),
                                        subtitle: L("一次买断 · 永久使用"), compact: true)
                        }.buttonStyle(.plain).accessibilityIdentifier("openPaywall")
                            .listRowInsets(EdgeInsets()).listRowBackground(Color.clear).listRowSeparator(.hidden)
                    }
                }
                Section {
                    if !Launch.isFree {
                        Button(L("恢复购买")) { Task { await purchases.restore() } }.disabled(purchases.busy).accessibilityIdentifier("restorePurchaseFromSettings")
                        if let message = purchases.message { Text(message).font(.footnote).foregroundStyle(.secondary) }
                    }
                    if purchases.hasLegacyOrPro || showStatistics {
                        ValueCounter()
                    } else {
                        Button {
                            PremiumOffer.request(.statistics, purchases: purchases, offer: $previewOffer, locked: { showPaywall = true }) { preview in
                                if !preview || purchases.consumePreview(.statistics) { showStatistics = true }
                            }
                        } label: { Label(L("提词统计"), systemImage: "chart.bar.xaxis") }.accessibilityIdentifier("openStatistics")
                    }
                }
                Section(L("预计时长与识别")) {
                    Stepper(value: $settings.value.chineseRate, in: 60...600, step: 10) { Text(String(format: L("中文语速 %.0f 字/分"), settings.value.chineseRate)) }
                    Stepper(value: $settings.value.englishRate, in: 60...350, step: 10) { Text(String(format: L("英文语速 %.0f 词/分"), settings.value.englishRate)) }
                    Picker(L("识别语言"), selection: $settings.value.recognitionLanguage) {
                        Text(L("自动判断")).tag("auto")
                        Text("简体中文").tag("zh-CN")
                        Text("繁體中文").tag("zh-TW")
                        Text("English").tag("en-US")
                        Text(L("日本語")).tag("ja-JP")
                    }.accessibilityIdentifier("recognitionLanguage")
                }
                Section(L("拍摄与遥控")) {
                    if purchases.hasLegacyOrPro {
                        Picker(L("录制画质"), selection: $settings.value.recordingQuality) {
                            ForEach(RecordingQuality.allCases, id: \.self) { quality in Text(quality.title).tag(quality.rawValue) }
                        }
                        Toggle(L("翻页笔与键盘控制"), isOn: $settings.value.remoteEnabled)
                    } else {
                        Menu {
                            ForEach(RecordingQuality.allCases, id: \.self) { quality in
                                Button(quality.title) {
                                    if quality.isStandard { purchases.nextRecordingQuality = nil; settings.value.recordingQuality = quality.rawValue }
                                    else {
                                        PremiumOffer.request(.quality, purchases: purchases, offer: $previewOffer, locked: { showPaywall = true }) { preview in
                                            if preview { purchases.nextRecordingQuality = quality }
                                            else { settings.value.recordingQuality = quality.rawValue }
                                        }
                                    }
                                }
                            }
                        } label: {
                            HStack {
                                Label(L("录制画质"), systemImage: "lock.fill")
                                Spacer()
                                Text((purchases.nextRecordingQuality ?? RecordingQuality(rawValue: settings.value.recordingQuality).flatMap { $0.isStandard ? $0 : nil } ?? .hd30).title).foregroundStyle(.secondary)
                            }
                        }.accessibilityIdentifier("lockedQuality")
                        Button {
                            PremiumOffer.request(.remote, purchases: purchases, offer: $previewOffer, locked: { showPaywall = true }) { preview in
                                purchases.remotePreviewArmed = preview
                            }
                        } label: {
                            Label(L("翻页笔与键盘控制"), systemImage: "lock.fill")
                        }.accessibilityIdentifier("lockedRemote")
                    }
                    Button { showRemote = true } label: { Label(L("测试翻页笔"), systemImage: "keyboard") }.accessibilityIdentifier("testRemote")
                }
                Section {
                    Button { showRecommendation = true } label: { Label(L("推荐给朋友"), systemImage: "square.and.arrow.up") }.accessibilityIdentifier("recommendApp")
                    Button { showMonthly = true } label: { Label(L("月度回顾"), systemImage: "calendar") }.accessibilityIdentifier("monthlyReview")
                    Toggle(L("显示里程碑提示"), isOn: Binding(get: { settings.showMilestonePrompts }, set: { settings.showMilestonePrompts = $0 }))
                }
                Section(L("隐私说明")) {
                    Text(Launch.isFree
                         ? L("稿件与视频保存在本机。语音跟随只在手机上识别，不上传音频或稿件。设备端识别不可用时会切换匀速。")
                         : L("稿件与视频保存在本机。语音跟随只在手机上识别，不上传音频或稿件。设备端识别不可用时会切换匀速。购买与恢复通过 Apple 处理。")).font(.footnote).foregroundStyle(.secondary)
                }
                Section(L("关于")) {
                    Button { contact() } label: {
                        Label {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(L("联系我们")).foregroundStyle(Design.text)
                                Text(email).font(.caption).foregroundStyle(.secondary)
                            }
                        } icon: { Image(systemName: "envelope").foregroundStyle(Design.amber) }
                    }.accessibilityIdentifier("contactUs")
                    LabeledContent(L("版本"), value: version)
                    Text(L("提词器 · 让表达更自然")).font(.footnote).foregroundStyle(.secondary)
                }
            }
            .accessibilityElement(children: .contain).accessibilityIdentifier("settings-screen")
            .navigationTitle(L("设置"))
            .alert(L("联系我们"), isPresented: $emailFallback) {
                Button(L("复制邮箱")) { UIPasteboard.general.string = email }
                Button(L("取消"), role: .cancel) {}
            } message: { Text(email) }
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button(L("完成")) { dismiss() }.accessibilityIdentifier("closeSettings") } }
            .sheet(isPresented: Binding(get: { !Launch.isFree && showPaywall }, set: { showPaywall = $0 })) { PaywallView().environmentObject(purchases) }
            .sheet(isPresented: $showRemote) { RemoteTestView().environmentObject(settings).environmentObject(purchases) }
            .sheet(isPresented: $showRecommendation) { MilestoneCard(recommendation: true).environmentObject(videos) }
            .sheet(isPresented: $showMonthly) { MilestoneCard().environmentObject(videos) }
            .premiumOffer($previewOffer, source: "settings")
        }
    }

    private func contact() {
        var address = URLComponents()
        address.scheme = "mailto"
        address.path = email
        address.queryItems = [URLQueryItem(name: "subject", value: "Teleprompter " + version + " Feedback")]
        guard let url = address.url else { emailFallback = true; return }
        openURL(url) { accepted in if !accepted { emailFallback = true } }
    }
}
