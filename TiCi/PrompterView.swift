import SwiftUI
import AVFoundation

@MainActor
struct PrompterView: View {
    let script: Script
    var initialVoicePreview = false
    @EnvironmentObject private var settings: SettingsStore
    @EnvironmentObject private var store: ScriptStore
    @EnvironmentObject private var purchases: PurchaseStore
    @EnvironmentObject private var videos: VideoSaver
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @StateObject private var camera = CameraRecorder()
    @StateObject private var speech = SpeechFollower()
    @StateObject private var floating = FloatingPrompter()
    @State private var running = false
    @State private var starting = false
    @State private var countdownValue = 0
    @State private var startTask: Task<Void, Never>?
    @State private var voiceStartTask: Task<Void, Never>?
    @State private var voiceStartID: UInt64 = 0
    @State private var pageVisible = false
    @State private var stagingRecording = false
    @State private var showAppearance = false
    @State private var showPaywall = false
    @State private var previewOffer: PremiumOffer?
    @State private var showRecordingOffer = false
    @State private var premiumRecordingRequested = false
    @State private var fullRecordingQuality: RecordingQuality?
    @State private var voicePreviewArmed = false
    @State private var voicePreviewActive = false
    @State private var floatingPreviewArmed = false
    @State private var remotePreviewActive = false
    @State private var previewColor: PromptColor?
    @State private var previewMirror: MirrorPreview?
    @State private var showRemote = false
    @State private var showSpaceWarning = false
    @State private var recordingSpaceConfirmed = false
    @State private var lowSpaceMinutes = 0
    @State private var spaceBytesPerMinute: Int64 = 0
    @State private var spaceNeedsWatermark = false
    @State private var showMicrophoneWarning = false
    @State private var silentTake = false
    @State private var offset = 0
    @State private var targetOffset = 0
    @State private var tokens: [VoiceAligner.Token] = []
    @State private var tokenizationReady = false
    @State private var now = Date()
    @State private var continuousStart: Date?
    @State private var promptCharged = false
    @State private var sessionHasPro = false
    @State private var takeHasRecordingAllowance = false
    @State private var takeQualityPreview: RecordingQuality?
    @State private var takeUsedVoice = false
    @State private var takeUninterrupted = false
    @State private var saveSession: RecordingSaveSession?
    @State private var showSave = false
    @State private var voiceSession = false
    @State private var completed = false
    @State private var completionEligible = false
    @State private var closing = false
    @State private var notice: String?
    @State private var plan = ReadingPlan(body: "", cues: [])
    @State private var cueStarts: [Int] = []
    @State private var cueHolding = false
    @State private var lastPause: Int?
    @State private var cuePauseTask: Task<Void, Never>?
    @State private var completion = PromptCompletion()
    @State private var showRhythm = false
    @State private var showAudio = false
    @State private var showParagraphs = false
    @State private var fullStage = false
    @State private var externalEnabled = false
    @ObservedObject private var external = ExternalPrompt.shared

    private var cameraMode: Bool { settings.value.cameraMode }
    private var quality: RecordingQuality { RecordingQuality(rawValue: settings.value.recordingQuality) ?? .hd30 }
    private var canUsePremium: Bool { purchases.hasLegacyOrPro || sessionHasPro }
    private var effectiveQuality: RecordingQuality {
        let selected = fullRecordingQuality ?? purchases.nextRecordingQuality ?? (canUsePremium || premiumRecordingRequested || quality.isStandard ? quality : .hd30)
        return camera.supportedQualities.contains(selected) ? selected : camera.supportedQualities.first(where: \.isStandard) ?? .hd30
    }
    private var textSettings: PromptSettings {
        var value = settings.value
        if cameraMode, silentTake, value.scrollMode == .voice { value.scrollMode = .constant }
        if value.scrollMode == .voice && !canUsePremium && !voicePreviewArmed && !voicePreviewActive { value.scrollMode = .constant }
        if !canUsePremium {
            let shared = settings.sharedStyle?.applied(to: PromptSettings())
            if shared?.textColor != value.textColor { value.textColor = previewColor ?? .warmWhite }
            if shared?.mirrorHorizontal != value.mirrorHorizontal { value.mirrorHorizontal = previewMirror == .horizontal }
            if shared?.mirrorVertical != value.mirrorVertical { value.mirrorVertical = previewMirror == .vertical }
        }
        return value
    }
    private var timerText: String { durationText(Int(camera.activeDuration(at: now))) }
    private var keepScreenAwake: Bool {
        pageVisible && !closing && phase == .active && (camera.isRecording ||
            (running && offset < (tokens.last?.end ?? 0) &&
                (textSettings.scrollMode != .voice || speech.active)) ||
            (floating.active && floating.playing))
    }
    private var showTrialBadge: Bool {
        !Launch.isFree && !purchases.entitlement.isPro && purchases.entitlement.hasLegacyAccess
    }
    private var paywallShown: Binding<Bool> {
        Binding(get: { !Launch.isFree && showPaywall }, set: { showPaywall = $0 })
    }
    private var actionBlocked: Bool {
        showRemote || showRhythm || showAudio || showParagraphs || starting || showSpaceWarning || showMicrophoneWarning || stagingRecording || camera.isFinishing || camera.isSwitchingCamera ||
            videos.saving || videos.recovering || showSave || floating.active || floating.requested || closing
    }

    private var stage: some View {
        GeometryReader { geometry in
            ZStack {
                Design.ink.ignoresSafeArea()
                cameraBackdrop
                if cameraMode { CameraGrid(mode: settings.value.grid).ignoresSafeArea() }
                if fullStage {
                    promptRegion.frame(maxHeight: .infinity)
                    VStack {
                        HStack { Spacer(); fullStageButton }.padding()
                        Spacer()
                        if camera.isRecording {
                            RecordButton(recording: true, action: primaryAction)
                                .disabled(actionBlocked).padding(.bottom, 12)
                        }
                    }
                } else { column(geometry) }
                if countdownValue > 0 {
                    Text(String(countdownValue)).font(.system(size: 100, weight: .semibold, design: .rounded))
                        .foregroundStyle(Design.amber).shadow(radius: 20).id(countdownValue).transition(.opacity.combined(with: .scale))
                        .accessibilityIdentifier("countdown")
                }
                FloatingSurface(floating: floating).frame(width: 4, height: 3).opacity(0.02).allowsHitTesting(false).accessibilityHidden(true)
            }
        }
    }

    @ViewBuilder private var cameraBackdrop: some View {
        if cameraMode {
            if camera.isAvailable { CameraPreview(camera: camera).ignoresSafeArea() }
            else if Demo.has("-camera") {
                GeometryReader { g in
                    Image("DemoFrame").resizable().scaledToFill().frame(width: g.size.width, height: g.size.height).clipped()
                }.ignoresSafeArea()
            } else {
                LinearGradient(colors: [Color(hex: 0x1D282E), Color(hex: 0x101216), Color(hex: 0x352B21)], startPoint: .topLeading, endPoint: .bottomTrailing).ignoresSafeArea()
                if !Demo.has("-camera") {
                    VStack(spacing: 12) {
                        Image(systemName: "camera.slash").font(.largeTitle)
                        Text(camera.cameraDenied ? L("请允许相机访问，或切换仅提词。") : L("此设备没有可用摄像头，可使用仅提词。"))
                        if camera.cameraDenied { Button(L("去设置打开")) { openSystemSettings() } }
                    }.font(.subheadline).multilineTextAlignment(.center).padding().frame(maxHeight: .infinity, alignment: .center)
                }
            }
        }
    }

    private func column(_ geometry: GeometryProxy) -> some View {
        VStack(spacing: 12) {
            header
            if showTrialBadge {
                Text(String(format: L("高级录制还剩 %d 次"), purchases.entitlement.remainingTrialTakes))
                    .font(.caption).foregroundStyle(Design.amber.opacity(0.9))
                    .padding(.horizontal, 12).padding(.vertical, 5)
                    .overlay(Capsule().strokeBorder(Design.amber.opacity(0.45), lineWidth: 0.7))
                    .accessibilityIdentifier("trialBadge")
            }
            promptRegion
            .frame(height: geometry.size.width > geometry.size.height ? nil : max(65, min(geometry.size.height * settings.value.heightRatio, geometry.size.height - 315)))
            .frame(minHeight: 50)
            if geometry.size.width <= geometry.size.height { Spacer(minLength: 0) }
            if let notice {
                HStack(alignment: .top, spacing: 8) {
                    Text(notice).font(.caption).lineLimit(geometry.size.width > geometry.size.height ? 2 : 4).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 4)
                    Button { self.notice = nil } label: { Image(systemName: "xmark").frame(width: 44, height: 44) }.accessibilityLabel(L("关闭提示"))
                }.padding(12).background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12))
            }
            if completed {
                Text(L("一遍过！")).font(.headline).frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12).background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12))
                    .accessibilityIdentifier("readingCompleted")
            }
            if running, !completed, textSettings.scrollMode == .voice, speech.progressIssue != nil {
                VStack(alignment: .leading, spacing: 4) {
                    Text(L("听到了声音，但稿件没有跟上。")).font(.caption)
                    HStack {
                        Button(L("切换匀速")) { settings.value.scrollMode = .constant }
                            .accessibilityIdentifier("voiceStallConstant")
                        Button(L("从当前段重新跟随")) { resyncFromParagraph() }
                            .accessibilityIdentifier("voiceStallResync")
                    }.buttonStyle(.bordered).font(.caption)
                }.frame(maxWidth: .infinity, alignment: .leading).padding(10)
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12))
            }
            readingStatus
            controls
        }.padding(.horizontal, geometry.size.width > 600 ? 32 : 16).padding(.vertical, 8)
    }

    private var remoteControl: some View {
        let sheetsOpen = showAppearance || showRhythm || showAudio || showParagraphs || showPaywall || previewOffer != nil || showRecordingOffer
        return RemoteControl(cameraEnabled: cameraMode && camera.isAvailable && !showRemote && !actionBlocked && !sheetsOpen,
            keysEnabled: !actionBlocked && !sheetsOpen, bindings: settings.remoteBindings,
            onKey: handleKey, onCapture: { if allowRemote() { primaryAction() } }).frame(width: 1, height: 1)
    }

    private var decorated: some View {
        stage
        .accessibilityElement(children: .contain).accessibilityIdentifier("prompter-screen")
        .foregroundStyle(Design.warmWhite).preferredColorScheme(.dark)
        .statusBarHidden(true)
        .onAppear { pageVisible = true }
        .onChange(of: keepScreenAwake, initial: true) { _, _ in updateIdleTimer() }
        .background(remoteControl)
        .sheet(isPresented: $showAppearance) {
            AppearanceSettingsView(sessionHasPro: sessionHasPro, previewColor: $previewColor, previewMirror: $previewMirror)
                .environmentObject(settings).environmentObject(purchases)
        }
        .sheet(isPresented: paywallShown) { PaywallView().environmentObject(purchases) }
        .sheet(isPresented: $showRhythm) { rhythmSheet.environmentObject(settings) }
        .sheet(isPresented: $showParagraphs) { paragraphSheet }
        .sheet(isPresented: $showAudio, onDismiss: { if cameraMode { camera.preview() } }) { AudioRecordingView() }
        .sheet(isPresented: $showSave, onDismiss: saveSheetDismissed) {
            if let session = saveSession { SaveSheet(session: session).environmentObject(videos).environmentObject(purchases) }
        }
        .sheet(isPresented: $showRemote) { RemoteTestView().environmentObject(settings).environmentObject(purchases) }
        .premiumOffer($previewOffer, source: "prompter")
        .confirmationDialog(L("高级功能可免费体验 1 次"), isPresented: $showRecordingOffer, titleVisibility: .visible) {
            Button(L("录制无水印视频")) { requestRecording(premium: true) }
            ForEach(camera.supportedQualities.filter { $0 != .hd30 }, id: \.self) { candidate in
                Button(L("录制无水印视频") + " · " + candidate.title) { requestRecording(premium: true, quality: candidate) }
            }
            Button(L("录制带水印视频")) { requestRecording(premium: false) }
            Button(L("取消"), role: .cancel) {}
        }
        .sheet(isPresented: $showSpaceWarning, onDismiss: spaceSheetDismissed) { recordingSpaceSheet }
        .alert(L("麦克风未收到音频"), isPresented: $showMicrophoneWarning) {
            Button(L("静音继续录制")) { showMicrophoneWarning = false; beginStart(silent: true) }
            Button(L("去设置打开")) { resetRecordingChoice(); openSystemSettings() }
            Button(L("取消"), role: .cancel) { resetRecordingChoice() }
        } message: { Text(L("检查麦克风权限或连接后可重试。继续录制会生成无声视频。")) }
    }

    private var recordingSpaceSheet: some View {
        let title = lowSpaceMinutes == 0 ? L("剩余空间可能不够") : L("录制空间预估")
        let format = spaceNeedsWatermark
            ? L("按当前画质约可录 %d 分钟，已预留相册和水印导出空间。水印导出每分钟约需 %@。")
            : L("按当前画质约可录 %d 分钟，已预留相册空间。成片每分钟约占 %@。")
        let bytes = ByteCountFormatter.string(fromByteCount: spaceBytesPerMinute, countStyle: .file)
        return ScrollView {
            VStack(spacing: 16) {
                Text(title).font(.headline).accessibilityAddTraits(.isHeader)
                Text(String(format: format, lowSpaceMinutes, bytes)).foregroundStyle(.secondary)
                Button(lowSpaceMinutes == 0 ? L("继续录制") : L("开始录制")) {
                    recordingSpaceConfirmed = true
                    showSpaceWarning = false
                }.buttonStyle(PrimaryButtonStyle()).accessibilityIdentifier("confirmRecordingSpace")
                Button(L("取消"), role: .cancel) { showSpaceWarning = false }.buttonStyle(SecondaryButtonStyle())
            }.multilineTextAlignment(.center).frame(maxWidth: 440).padding(24).frame(maxWidth: .infinity)
        }
        .presentationDetents([.medium, .large]).presentationDragIndicator(.visible)
        .presentationBackground(Design.background)
    }

    private func spaceSheetDismissed() {
        let confirmed = recordingSpaceConfirmed
        recordingSpaceConfirmed = false
        if confirmed { beginStart() }
        else { resetRecordingChoice() }
    }

    private func saveSheetDismissed() {
        guard let session = saveSession else { return }
        Task {
            await session.save(watermark: session.trialNumber == nil && !purchases.entitlement.hasProFeatures, videos: videos)
            if closing { dismiss() }
        }
    }

    private func setUp() async {
        offset = script.readingOffset
        targetOffset = script.readingOffset
        speech.recheckPermissions()
        let prepared = await Task.detached(priority: .userInitiated) {
            (ReadingPlan(body: script.body, cues: script.cues), ReadingPlan.paragraphs(script.body))
        }.value
        guard !Task.isCancelled else { return }
        plan = prepared.0
        cueStarts = prepared.1
        tokens = plan.tokens
        if let first = plan.starts.first, targetOffset < first { offset = first; targetOffset = first }
        tokenizationReady = true
        speech.onPosition = { position in
            guard running, pageVisible, !closing else { return }
            targetOffset = position.characterOffset
            acceptProgress(position.tokenIndex >= tokens.count ? plan.length : position.characterOffset)
        }
        speech.onUnavailable = { takeUninterrupted = false; pauseVoice(); settings.value.scrollMode = .constant }
        camera.setAudioHandler { [weak speech] sample, audible in speech?.append(sample, audible: audible) }
        camera.onFinished = { url, duration, interrupted, audio in
            running = false
            endVoiceSession()
            sessionHasPro = false
            voicePreviewArmed = false
            voicePreviewActive = false
            silentTake = false
            stagingRecording = true
            let voice = takeUsedVoice
            let uninterrupted = takeUninterrupted && completionEligible && completed && !interrupted
            let eligible = takeHasRecordingAllowance
            let qualityPreview = takeQualityPreview
            takeQualityPreview = nil
            Task {
                let video = await videos.stage(url, duration: duration, voice: voice,
                                               uninterrupted: uninterrupted, trialEligible: eligible, audio: audio)
                if video.validForSettlement, let qualityPreview, purchases.nextRecordingQuality == qualityPreview {
                    purchases.consumePreview(.quality)
                    purchases.nextRecordingQuality = nil
                }
                let override = settings.value.recognitionLanguage
                saveSession = RecordingSaveSession(video: video, trialNumber: video.trialNumber, interrupted: interrupted,
                                                   language: override == "auto" ? script.recognitionLanguage : override)
                stagingRecording = false
                showSave = true
            }
        }
        camera.setQuality(effectiveQuality)
        if Demo.has("-settings") { showAppearance = true }
        if Demo.has("-rhythm") { showRhythm = true }
        if Demo.has("-audio-fixture") { showAudio = true }
        if Demo.has("-savesheet") {
            saveSession = RecordingSaveSession(video: nil, trialNumber: nil)
            showSave = true
        }
        if initialVoicePreview { offerVoicePreview() }
    }

    private func pageClosed() {
        pageVisible = false
        cuePauseTask?.cancel()
        external.snapshot = nil
        running = false
        updateIdleTimer()
        startTask?.cancel()
        finishContinuousPrompt()
        endVoiceSession()
        floating.stop()
        if camera.isRecording { camera.stop() }
        camera.stopPreview()
        store.updatePosition(id: script.id, offset: offset)
        DispatchQueue.main.asyncAfter(deadline: DispatchTime.now() + DispatchTimeInterval.seconds(1)) {
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
        AppDelegate.lock(nil)
    }

    private var lifecycle: some View {
        decorated
        .task { await setUp() }
        .task(id: pageTimerID) {
            guard pageTimerID != nil else { return }
            let start = offset
            do { try await Task.sleep(for: .seconds(plan.pageDuration(at: start, settings: textSettings))) }
            catch { return }
            guard running, offset == start else { return }
            let next = plan.jump(from: start, by: 1)
            targetOffset = next
            acceptProgress(next, holdCue: false)
        }
        .onChange(of: offset) { _, _ in updateExternal() }
        .onChange(of: settings.value) { _, _ in updateExternal() }
        .onChange(of: externalEnabled) { _, _ in updateExternal() }
        .task(id: cameraMode) {
            if cameraMode { await camera.prepare(); if !Task.isCancelled { camera.preview() } }
            else { camera.stopPreview() }
        }
        .onChange(of: settings.value.scrollMode) { _, mode in
            takeUninterrupted = false
            endVoiceSession()
            if running, mode == .voice, textSettings.scrollMode == .voice { scheduleVoiceStart() }
        }
        .onChange(of: settings.value.recognitionLanguage) { _, _ in
            takeUninterrupted = false
            if running, settings.value.scrollMode == .voice { pauseVoice(); scheduleVoiceStart() }
        }
        .onChange(of: settings.value.cameraMode) { _, _ in startTask?.cancel(); finishContinuousPrompt(); running = false; endVoiceSession() }
    }

    var body: some View {
        lifecycle
        .onChange(of: phase) { _, value in
            if value == .active { speech.recheckPermissions(); updateExternal() }
            if value == .background, !floating.active {
                external.snapshot = nil
                startTask?.cancel()
                finishContinuousPrompt()
                running = false; takeUninterrupted = false; endVoiceSession()
                if camera.isRecording { camera.stop() }
                store.updatePosition(id: script.id, offset: offset)
            }
            if value == .active, cameraMode, !camera.isRecording, !floating.active, !showAudio {
                Task { await camera.prepare(); camera.preview() }
            }
        }
        .onChange(of: floating.playing) { _, value in
            if floating.active {
                if value { continuousStart = Date(); promptCharged = false }
                else { finishContinuousPrompt() }
            }
        }
        .onChange(of: floating.active) { _, value in
            if value {
                if floatingPreviewArmed && !purchases.consumePreview(.floating) { floating.stop(); return }
                floatingPreviewArmed = false
                continuousStart = Date()
                promptCharged = false
            }
            else { finishContinuousPrompt() }
            if !value, phase == .active, cameraMode, !closing { camera.preview() }
        }
        .onReceive(Timer.publish(every: 1, on: .main, in: .common).autoconnect()) { value in
            now = value
            chargePromptIfNeeded()
        }
        .onChange(of: camera.message) { _, message in notice = message }
        .onChange(of: settings.value.recordingQuality) { _, _ in camera.setQuality(effectiveQuality) }
        .onChange(of: purchases.hasLegacyOrPro) { _, enabled in
            if !camera.isRecording { camera.setQuality(effectiveQuality) }
            if !enabled && !sessionHasPro && !voicePreviewActive { endVoiceSession() }
        }
        .onChange(of: camera.supportedQualities) { _, _ in camera.setQuality(effectiveQuality) }
        .onChange(of: speech.message) { _, message in notice = message }
        .onChange(of: floating.message) { _, message in notice = message }
        .onChange(of: videos.message) { _, message in notice = message; videos.message = nil }
        .onDisappear(perform: pageClosed)
    }

    private var header: some View {
        HStack(spacing: 12) {
            Button { close() } label: { Image(systemName: "xmark").frame(width: 44, height: 44).background(.ultraThinMaterial, in: Circle()) }
                .accessibilityLabel(L("关闭提词")).accessibilityIdentifier("closePrompter")
            Picker(L("提词模式"), selection: $settings.value.cameraMode) {
                Text(L("拍摄")).tag(true)
                Text(L("仅提词")).tag(false)
            }.pickerStyle(.segmented).disabled(camera.isRecording || camera.isFinishing || starting).accessibilityIdentifier("promptMode")
            if cameraMode {
                Button { camera.switchCamera() } label: { Image(systemName: "arrow.triangle.2.circlepath.camera").frame(width: 44, height: 44) }
                    .disabled(camera.isRecording || camera.isFinishing || camera.isSwitchingCamera || starting).accessibilityLabel(L("切换摄像头")).accessibilityIdentifier("switchCamera")
            }
            fullStageButton
        }
    }

    private var controls: some View {
        VStack(spacing: 10) {
            HStack(spacing: 8) {
                HStack(spacing: 3) {
                    scrollOption(.voice, title: L("语音跟随"))
                    scrollOption(.constant, title: L("匀速"))
                    scrollOption(.manual, title: L("手动"))
                }.padding(3).background(Design.ink.opacity(0.65), in: Capsule())
                    .accessibilityElement(children: .contain).accessibilityIdentifier("scrollMode")
                Button { showAppearance = true } label: { Text("Aa").font(.title3.weight(.medium)).frame(width: 44, height: 44) }
                    .accessibilityLabel(L("文字设置")).accessibilityIdentifier("openAppearance")
            }
            if textSettings.scrollMode == .constant {
                HStack(spacing: 12) {
                    Image(systemName: "speedometer").accessibilityHidden(true)
                    Slider(value: $settings.value.speed, in: 0.5...2, step: 0.05).accessibilityLabel(L("滚动速度")).accessibilityIdentifier("scrollSpeed")
                    Text(String(format: script.containsHan ? L("约 %.0f 字/分") : L("约 %.0f wpm"),
                                       (script.containsHan ? settings.value.chineseRate : settings.value.englishRate) * settings.value.speed))
                        .font(.caption.monospacedDigit()).fixedSize()
                }.frame(minHeight: 44)
            }
            HStack {
                Menu {
                    Button { showRemote = true } label: {
                        Label(L("测试翻页笔"), systemImage: "keyboard")
                    }
                    if !canUsePremium && !remotePreviewActive {
                        Button { offerRemotePreview() } label: { Label(L("翻页笔与键盘控制"), systemImage: "lock.fill") }
                    }
                    if cameraMode {
                        ForEach(camera.supportedQualities, id: \.self) { candidate in
                            Button {
                                chooseQuality(candidate)
                            } label: {
                                Label(candidate.title, systemImage: effectiveQuality == candidate ? "checkmark" : !candidate.isStandard && !canUsePremium ? "lock.fill" : "camera")
                            }.disabled(camera.isRecording || camera.isFinishing || starting)
                        }
                        Menu(L("构图")) {
                            Button(L("关闭网格")) { settings.value.grid = "off" }
                            Button(L("九宫格")) { settings.value.grid = "thirds" }
                            Button(L("中心参考线")) { settings.value.grid = "center" }
                            Button(L("安全框")) { settings.value.grid = "safe" }
                        }
                        Menu(L("镜头")) {
                            ForEach(camera.lenses) { lens in
                                Button(lens.title) { camera.selectLens(lens.id) }
                            }
                        }.disabled(camera.isRecording || camera.isFinishing)
                        if canUsePremium, camera.isAvailable {
                            Button(camera.exposureLocked ? L("解锁曝光") : L("锁定曝光")) { camera.toggleExposure() }
                                .disabled(!camera.canLockExposure)
                            Button(camera.focusLocked ? L("解锁对焦") : L("锁定对焦")) { camera.toggleFocus() }
                                .disabled(!camera.canLockFocus)
                            Button(L("拉近镜头")) { camera.zoom(by: 1.5) }.disabled(camera.maxZoom <= 1 || camera.zoomFactor >= camera.maxZoom)
                            Button(L("拉远镜头")) { camera.zoom(by: 1 / 1.5) }.disabled(camera.zoomFactor <= 1)
                        }
                        Toggle(L("稿末自动停录"), isOn: Binding(get: { settings.value.stopAtEnd }, set: { enabled in
                            if canUsePremium { settings.value.stopAtEnd = enabled }
                            else if enabled { showPaywall = true }
                        }))
                    }
                    Button { showRhythm = true } label: { Label(L("走稿节奏"), systemImage: "timer") }
                    Button { showParagraphs = true } label: { Label(L("跳到段落"), systemImage: "list.bullet") }
                    Button {
                        camera.stopPreview()
                        showAudio = true
                    } label: { Label(L("独立录音"), systemImage: "mic") }.disabled(camera.isRecording || camera.isFinishing || running)
                    Button { externalAction() } label: {
                        Label(externalEnabled ? L("关闭外屏提词") : L("外屏提词"), systemImage: "display")
                    }
                } label: {
                    VStack(spacing: 4) {
                        Image(systemName: "ellipsis.circle")
                        if cameraMode {
                            HStack(spacing: 3) {
                                Text(camera.isRecording ? camera.actualQuality.title : effectiveQuality.title)
                            }.font(.system(size: 10).monospacedDigit())
                        }
                    }.frame(width: 72, height: 44)
                }.accessibilityLabel(L("更多控制")).accessibilityIdentifier("moreControls")
                Spacer(minLength: 8)
                if cameraMode {
                    VStack(spacing: 4) {
                        RecordButton(recording: camera.isRecording, action: primaryAction)
                            .disabled(!camera.isAvailable || actionBlocked || !tokenizationReady)
                        if camera.isRecording {
                            HStack(spacing: 5) {
                                Circle().fill(Design.record).frame(width: 6, height: 6).opacity(Int(now.timeIntervalSince1970) % 2 == 0 ? 1 : 0.25)
                                Text((camera.isPaused ? L("已暂停录制") : L("录制中")) + " · " + timerText)
                                    .monospacedDigit().accessibilityIdentifier("recordingStatus")
                            }.font(.caption)
                        }
                    }
                    if camera.isRecording {
                        if canUsePremium {
                            Button { toggleRecordingPause() } label: {
                                Image(systemName: camera.isPaused ? "record.circle" : "pause.circle")
                                    .frame(width: 44, height: 44)
                            }.accessibilityLabel(camera.isPaused ? L("继续录制") : L("暂停录制")).accessibilityIdentifier("pauseRecording")
                        }
                        Button { Task { await toggleScroll() } } label: { Image(systemName: running ? "pause" : "play").frame(width: 44, height: 44) }
                            .accessibilityLabel(running ? L("暂停提词") : L("继续提词")).accessibilityIdentifier("pauseScroll")
                    }
                } else {
                    Button { primaryAction() } label: {
                        Label(running ? L("暂停") : L("开始"), systemImage: running ? "pause" : "play").frame(minWidth: 72)
                    }.buttonStyle(PrimaryButtonStyle()).disabled(starting || !tokenizationReady).accessibilityIdentifier("startScroll")
                }
                Spacer(minLength: 8)
                if FloatingPrompter.supported {
                    Button {
                        if camera.isRecording || camera.isFinishing { notice = L("请先结束录制，再开启悬浮提词。"); return }
                        requestPreview(.floating) { preview in
                            finishContinuousPrompt()
                            running = false
                            endVoiceSession()
                            camera.stopPreview()
                            floatingPreviewArmed = preview
                            notice = L("悬浮提词使用匀速滚动，其他 App 可使用麦克风。")
                            floating.start(text: script.body, offset: offset, settings: textSettings, tokens: tokens)
                        }
                    } label: { VStack(spacing: 4) {
                        HStack(spacing: 3) {
                            Image(systemName: "pip.enter")
                            if !canUsePremium { Image(systemName: "lock.fill").font(.caption2) }
                        }
                        Text(L("悬浮")).font(.caption2)
                    }.frame(width: 72, height: 44) }
                        .disabled(!tokenizationReady || starting || stagingRecording || floating.requested).accessibilityLabel(L("悬浮提词")).accessibilityIdentifier("startFloating")
                } else { Color.clear.frame(width: 72, height: 1) }
            }
        }.padding(.horizontal, 16).padding(.vertical, 12).background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 28))
    }

    private var pageTimerID: String? {
        guard running, textSettings.paged, textSettings.scrollMode == .constant, offset < plan.length else { return nil }
        return "\(offset)-\(textSettings.targetSeconds)-\(textSettings.speed)"
    }

    private var promptRegion: some View {
        let text = script.body as NSString
        let anchor = max(0, min(offset, text.length - 1))
        let range = textSettings.paged && text.length > 0 ? text.paragraphRange(for: NSRange(location: anchor, length: 0)) : NSRange(location: 0, length: text.length)
        let body = textSettings.paged ? text.substring(with: range) : script.body
        return ZStack(alignment: .top) {
            PrompterTextView(text: body, tokens: tokens, settings: textSettings, running: running, targetOffset: targetOffset,
                             onManualSeek: manualScroll, onProgress: { acceptProgress($0) },
                             onTap: { if running || camera.isRecording { Task { await toggleScroll() } } },
                             source: script, baseOffset: range.location, isPage: textSettings.paged,
                             endOffset: tokens.last.map { max(0, $0.end - 1) }, pausedForCue: cueHolding,
                             continuousTargetSeconds: textSettings.targetSeconds > 0 ? Double(max(1, textSettings.targetSeconds - plan.pauses.count * 2)) : nil)
                .mask(LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.06),
                                             .init(color: .black, location: 0.88), .init(color: .clear, location: 1)],
                                     startPoint: .top, endPoint: .bottom))
                .background(Design.ink.opacity(cameraMode ? settings.value.backgroundOpacity : 1))
                .clipShape(RoundedRectangle(cornerRadius: 18))
            ReadingGuideOverlay(settings: textSettings)
        }
    }

    private var fullStageButton: some View {
        Button { fullStage.toggle() } label: {
            Image(systemName: fullStage ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
                .frame(width: 44, height: 44).background(.ultraThinMaterial, in: Circle())
        }.accessibilityLabel(fullStage ? L("显示控件") : L("全屏文字")).accessibilityIdentifier("fullPrompt")
    }

    private var readingStatus: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 9) {
                Button { seek(plan.jump(from: offset, by: -1)) } label: { Image(systemName: "chevron.up") }
                    .accessibilityLabel(L("上一段")).accessibilityIdentifier("previousParagraph")
                Button { seek(plan.jump(from: offset, by: 1)) } label: { Image(systemName: "chevron.down") }
                    .accessibilityLabel(L("下一段")).accessibilityIdentifier("nextParagraph")
                Button { showParagraphs = true } label: { Image(systemName: "list.bullet") }
                    .accessibilityLabel(L("跳到段落")).accessibilityIdentifier("jumpParagraph")
                if cameraMode, !camera.routeName.isEmpty {
                    Image(systemName: "mic").accessibilityLabel(camera.routeName)
                    ProgressView(value: camera.micLevel).frame(maxWidth: 32)
                }
                Spacer(minLength: 0)
                Text("\(Int(plan.progress(at: offset) * 100))%").accessibilityIdentifier("readingProgress")
                Text(durationText(plan.remaining(at: offset, settings: textSettings)))
                    .accessibilityLabel(L("剩余时间")).accessibilityIdentifier("readingRemaining")
            }.buttonStyle(.bordered).font(.caption.monospacedDigit())
            if let cue = currentCue {
                Label(cue.text.isEmpty ? cue.kind.title : cue.text, systemImage: "bookmark.fill")
                    .font(.caption).foregroundStyle(Design.amber)
            } else if running, textSettings.scrollMode == .voice, speech.active, speech.waitingForVoice {
                Label(L("等你继续说"), systemImage: "waveform").font(.caption)
            } else if tokenizationReady, !running, !camera.isRecording, !completed {
                Label(L("稿件已就绪"), systemImage: "checkmark.circle").font(.caption).foregroundStyle(Design.amber)
            }
        }
    }

    private var currentCue: ScriptCue? {
        guard let current = cueStarts.lastIndex(where: { $0 <= offset }) else { return nil }
        return script.cues.first { $0.paragraph == current }
    }

    private var rhythmSheet: some View {
        NavigationStack {
            Form {
                PromptRhythmOptions(value: $settings.value)
                Section {
                    Toggle(L("外屏水平镜像"), isOn: $settings.value.externalMirror)
                    Label(external.screens.isEmpty ? L("未连接外屏") : L("已连接外屏"), systemImage: "display")
                }
            }
            .accessibilityElement(children: .contain).accessibilityIdentifier("rhythm-screen")
            .navigationTitle(L("走稿节奏"))
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button(L("完成")) { showRhythm = false }.accessibilityIdentifier("closeRhythm") } }
        }
    }

    private var paragraphSheet: some View {
        NavigationStack {
            List(Array(cueStarts.enumerated()), id: \.offset) { index, start in
                let text = script.body as NSString
                let range = text.paragraphRange(for: NSRange(location: start, length: 0))
                Button {
                    seek(start)
                    showParagraphs = false
                } label: {
                    Label(String(text.substring(with: range).prefix(160)), systemImage: "text.alignleft").lineLimit(2)
                }.accessibilityIdentifier("paragraph-\(index)")
            }
            .accessibilityElement(children: .contain).accessibilityIdentifier("paragraph-screen")
            .navigationTitle(L("跳到段落"))
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(L("取消")) { showParagraphs = false } } }
        }
    }

    private func acceptProgress(_ value: Int, holdCue shouldHoldCue: Bool = true) {
        if shouldHoldCue, textSettings.scrollMode == .constant, !textSettings.paged,
           let next = plan.nextPause(from: offset, through: value), lastPause != next {
            seek(next, manual: false)
            holdCue(at: next)
            return
        }
        offset = value
        guard running, value >= plan.length, !tokens.isEmpty else { return }
        running = false
        endVoiceSession()
        finishContinuousPrompt()
        completed = true
        if !cameraMode, completionEligible, let id = completion.finish() {
            CoreReview.shared.record(id: "prompt-" + id.uuidString)
            settings.completeFirstPrompt()
        }
        if camera.isRecording, canUsePremium, settings.value.stopAtEnd { camera.stop() }
    }

    private func seek(_ value: Int, manual: Bool = true) {
        cuePauseTask?.cancel()
        cueHolding = false
        if manual { completionEligible = false; takeUninterrupted = false }
        offset = min(plan.length, max(0, value))
        targetOffset = offset
        speech.manualPosition(offset)
    }

    private func manualScroll(_ value: Int) {
        guard running, textSettings.scrollMode == .manual else { seek(value); return }
        seek(value, manual: false)
        if let end = tokens.last?.end, value >= end { acceptProgress(plan.length) }
    }

    private func holdCue(at offset: Int) {
        lastPause = offset
        cueHolding = true
        cuePauseTask?.cancel()
        cuePauseTask = Task {
            do { try await Task.sleep(for: .seconds(2)) } catch { return }
            cueHolding = false
        }
    }

    private func toggleRecordingPause() {
        guard camera.isRecording, canUsePremium else { return }
        let paused = camera.isPaused
        camera.togglePause()
        if running == !paused { Task { await toggleScroll() } }
    }

    private func externalAction() {
        if externalEnabled { externalEnabled = false; return }
        guard !external.screens.isEmpty else { notice = L("请先通过 HDMI 或 AirPlay 连接外屏。"); return }
        requestPreview(.externalDisplay) { preview in
            if !preview || purchases.consumePreview(.externalDisplay) { externalEnabled = true }
        }
    }

    private func updateExternal() {
        guard externalEnabled, pageVisible, phase == .active else { external.snapshot = nil; return }
        var value = textSettings
        value.mirrorHorizontal = settings.value.externalMirror
        value.mirrorVertical = false
        external.snapshot = ExternalPrompt.Snapshot(text: script.body, offset: offset, settings: value)
    }

    private func primaryAction() {
        guard !actionBlocked, !showAppearance, !showPaywall, previewOffer == nil, !showRecordingOffer else { return }
        if camera.isRecording { running = false; endVoiceSession(); camera.stop(); return }
        if running { finishContinuousPrompt(); running = false; endVoiceSession(); return }
        if cameraMode {
            if !purchases.hasLegacyOrPro && purchases.entitlement.remainingTrialTakes > 0 { showRecordingOffer = true }
            else { requestRecording(premium: purchases.entitlement.hasLegacyAccess) }
        } else { beginStart() }
    }

    private func requestRecording(premium: Bool, quality: RecordingQuality? = nil) {
        premiumRecordingRequested = premium
        fullRecordingQuality = quality
        if let available = VideoSaver.availableBytes() {
            let entitlement = purchases.entitlement
            let bitrate = effectiveQuality.bitrate
            spaceNeedsWatermark = !entitlement.hasProFeatures && !(premium && entitlement.remainingTrialTakes > 0)
            spaceBytesPerMinute = RecordingSpace.bytesPerMinute(videoBitrate: bitrate)
            lowSpaceMinutes = RecordingSpace.minutes(available: available, videoBitrate: bitrate, watermark: spaceNeedsWatermark)
            if lowSpaceMinutes < max(2, (settings.value.targetSeconds + 59) / 60) || Demo.has("-recording-fixture") {
                showSpaceWarning = true
                return
            }
        }
        beginStart()
    }

    private func resetRecordingChoice() {
        premiumRecordingRequested = false
        fullRecordingQuality = nil
        silentTake = false
    }

    private func beginStart(silent: Bool = false) {
        guard tokenizationReady, pageVisible, !actionBlocked else {
            resetRecordingChoice()
            return
        }
        completed = false
        starting = true
        startTask = Task {
            defer {
                starting = false
                countdownValue = 0
                if !showMicrophoneWarning {
                    premiumRecordingRequested = false
                    fullRecordingQuality = nil
                }
                if !camera.isRecording { silentTake = false }
                if cameraMode && !camera.isRecording { sessionHasPro = false }
            }
            if cameraMode, !silent {
                let audio = await camera.checkMicrophone()
                guard !Task.isCancelled else { return }
                guard audio else { showMicrophoneWarning = true; return }
            }
            silentTake = cameraMode && silent
            let seconds = cameraMode ? settings.value.recordingCountdown : settings.value.countdown ? 3 : 0
            if seconds > 0, !camera.isRecording {
                for count in stride(from: seconds, through: 1, by: -1) {
                    withAnimation(.easeOut(duration: 0.2)) { countdownValue = count }
                    do { try await Task.sleep(for: .seconds(1)) } catch { return }
                }
            }
            guard !Task.isCancelled else { return }
            countdownValue = 0
            if offset >= plan.length { seek(plan.starts.first ?? 0, manual: false) }
            completion = PromptCompletion()
            lastPause = nil
            completionEligible = offset == (plan.starts.first ?? 0)
            if cameraMode, !camera.isRecording {
                let entitlement = purchases.entitlement
                takeHasRecordingAllowance = premiumRecordingRequested && !entitlement.hasProFeatures && entitlement.remainingTrialTakes > 0
                sessionHasPro = entitlement.hasProFeatures || takeHasRecordingAllowance
                takeUsedVoice = false
                takeUninterrupted = offset == 0 && textSettings.scrollMode == .voice
                let selectedQuality = effectiveQuality
                takeQualityPreview = !canUsePremium && !selectedQuality.isStandard && purchases.nextRecordingQuality == selectedQuality ? selectedQuality : nil
                camera.setQuality(selectedQuality)
                if textSettings.scrollMode == .voice { await startVoice(microphoneChecked: true) }
                guard !Task.isCancelled else { return }
                let orientation = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
                    .first(where: { $0.session.role == .windowApplication && $0.activationState == .foregroundActive })?.interfaceOrientation ?? .portrait
                let result = await camera.start(orientation: orientation, watermark: !sessionHasPro,
                                                trialEligible: takeHasRecordingAllowance, silent: silent)
                guard result == .started else {
                    endVoiceSession()
                    if result == .microphoneUnavailable, !Task.isCancelled { showMicrophoneWarning = true }
                    return
                }
                guard !Task.isCancelled else { camera.stop(); return }
                store.markOpened(script.id)
            } else if !cameraMode {
                sessionHasPro = purchases.hasLegacyOrPro
            }
            running = true
            if Demo.has("-recording-fixture"), cameraMode { completed = true }
            if !cameraMode, textSettings.scrollMode == .voice { await startVoice() }
            guard !Task.isCancelled else { return }
            if !cameraMode { continuousStart = Date(); promptCharged = false }
            if !textSettings.paged, textSettings.scrollMode == .constant, plan.pauses.contains(offset) { holdCue(at: offset) }
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
        }
    }

    private func toggleScroll() async {
        guard !actionBlocked, pageVisible, !Task.isCancelled else { return }
        if running { finishContinuousPrompt(); running = false; takeUninterrupted = false; endVoiceSession() }
        else {
            running = true
            if !cameraMode { sessionHasPro = purchases.hasLegacyOrPro }
            if textSettings.scrollMode == .voice { await startVoice() }
            if !cameraMode, running, pageVisible, !closing { continuousStart = Date(); promptCharged = false }
        }
    }

    private func startVoice(microphoneChecked: Bool = false) async {
        let id = voiceStartID
        guard !Task.isCancelled, pageVisible, !closing, phase != .background else { return }
        guard textSettings.scrollMode == .voice else { return }
        if cameraMode {
            guard camera.isAvailable else { settings.value.scrollMode = .constant; notice = L("此设备没有可用摄像头，可使用仅提词。"); return }
            let enabled = if microphoneChecked || camera.isRecording { await camera.hasLiveMicrophone() }
                else { await camera.checkMicrophone() }
            guard id == voiceStartID, !Task.isCancelled else { return }
            guard enabled else { speech.markMicrophoneUnavailable(); settings.value.scrollMode = .constant; notice = L("麦克风权限未开启，已切换匀速。"); return }
        }
        let override = settings.value.recognitionLanguage
        let language = override == "auto" ? script.recognitionLanguage : override
        let started = await speech.start(tokens: tokens, offset: offset, language: language, externalAudio: cameraMode)
        guard id == voiceStartID, !Task.isCancelled else { return }
        if started {
            if !canUsePremium && voicePreviewArmed {
                guard purchases.consumePreview(.voice) else { endVoiceSession(); return }
                voicePreviewActive = true
                voicePreviewArmed = false
            }
            voiceSession = true
            if cameraMode { takeUsedVoice = true }
        } else { settings.value.scrollMode = .constant }
    }

    private func scheduleVoiceStart() {
        voiceStartTask?.cancel()
        voiceStartTask = Task { await startVoice() }
    }
    private func pauseVoice() {
        voiceStartID &+= 1
        voiceStartTask?.cancel(); voiceStartTask = nil
        speech.stop()
    }
    private func endVoiceSession() { pauseVoice(); voiceSession = false }
    private func updateIdleTimer() { UIApplication.shared.isIdleTimerDisabled = keepScreenAwake }

    private func chargePromptIfNeeded() {
        guard !promptCharged, let continuousStart, Date().timeIntervalSince(continuousStart) >= 60 else { return }
        purchases.finishPromptSession(continuousSeconds: Date().timeIntervalSince(continuousStart))
        promptCharged = true
    }
    private func finishContinuousPrompt() {
        chargePromptIfNeeded()
        continuousStart = nil
        if !camera.isRecording {
            sessionHasPro = false
            voicePreviewActive = false
        }
    }

    private func requestPreview(_ feature: PremiumFeature, perform: @escaping (Bool) -> Void) {
        if sessionHasPro { perform(false); return }
        guard previewOffer == nil, !showPaywall else { return }
        PremiumOffer.request(feature, purchases: purchases, offer: $previewOffer, locked: { showPaywall = true }, perform: perform)
    }

    private func chooseQuality(_ candidate: RecordingQuality) {
        if candidate.isStandard || purchases.hasLegacyOrPro {
            purchases.nextRecordingQuality = nil
            settings.value.recordingQuality = candidate.rawValue
            camera.setQuality(effectiveQuality)
        } else {
            requestPreview(.quality) { _ in purchases.nextRecordingQuality = candidate }
        }
    }

    private func allowRemote() -> Bool {
        if canUsePremium { return settings.value.remoteEnabled }
        if remotePreviewActive { return true }
        if purchases.remotePreviewArmed {
            purchases.remotePreviewArmed = false
            remotePreviewActive = purchases.consumePreview(.remote)
            return remotePreviewActive
        }
        offerRemotePreview()
        return false
    }

    private func offerRemotePreview() {
        guard !purchases.remotePreviewArmed else { return }
        requestPreview(.remote) { preview in purchases.remotePreviewArmed = preview }
    }

    private func offerVoicePreview() {
        requestPreview(.voice) { preview in
            voicePreviewArmed = preview
            if settings.value.scrollMode != .voice { settings.value.scrollMode = .voice }
            else if running { scheduleVoiceStart() }
        }
    }

    private func resyncFromParagraph() {
        seek(plan.starts.last(where: { $0 <= offset }) ?? 0)
    }

    private func scrollOption(_ mode: ScrollMode, title: String) -> some View {
        let locked = mode == .voice && !canUsePremium && !voicePreviewArmed && !voicePreviewActive
        let selected = textSettings.scrollMode == mode
        return Button {
            if locked {
                offerVoicePreview()
            }
            else if mode == .voice && speech.unavailable { notice = L("麦克风权限未开启，已切换匀速。") }
            else { settings.value.scrollMode = mode }
        } label: {
            HStack(spacing: 4) {
                Text(title)
                if locked { Image(systemName: "lock.fill").font(.caption2) }
            }.font(.caption.weight(.medium)).frame(maxWidth: .infinity, minHeight: 44)
                .foregroundStyle(selected ? Design.amber : Design.warmWhite.opacity(0.7))
                .overlay(Capsule().strokeBorder(selected ? Design.amber.opacity(0.65) : .clear, lineWidth: 0.7))
        }.buttonStyle(.plain).accessibilityIdentifier("scroll-" + mode.rawValue)
            .accessibilityLabel(title + (locked ? " · " + L("解锁高级版") : ""))
            .accessibilityAddTraits(selected ? .isSelected : [])
    }
    private func handleKey(_ key: String) {
        guard !actionBlocked, !showAppearance, !showRecordingOffer,
              let action = settings.remoteBindings.action(for: key), allowRemote() else { return }
        switch action {
        case .play:
            if cameraMode { Task { await toggleScroll() } } else { primaryAction() }
        case .previous: seek(plan.jump(from: offset, by: -1))
        case .next: seek(plan.jump(from: offset, by: 1))
        case .faster: settings.value.speed = min(2, settings.value.speed + 0.1)
        case .slower: settings.value.speed = max(0.5, settings.value.speed - 0.1)
        case .record: if cameraMode { primaryAction() }
        }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }
    private func close() {
        startTask?.cancel()
        finishContinuousPrompt()
        running = false
        endVoiceSession()
        floating.stop()
        store.updatePosition(id: script.id, offset: offset)
        if camera.isRecording { closing = true; camera.stop() }
        else if camera.isFinishing || videos.saving || stagingRecording { closing = true }
        else { dismiss() }
    }
    private func openSystemSettings() { if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) } }
}

enum MirrorPreview { case horizontal, vertical }

struct AppearanceSettingsView: View {
    @EnvironmentObject private var settings: SettingsStore
    @EnvironmentObject private var purchases: PurchaseStore
    @Environment(\.dismiss) private var dismiss
    let sessionHasPro: Bool
    @Binding var previewColor: PromptColor?
    @Binding var previewMirror: MirrorPreview?
    @State private var previewOffer: PremiumOffer?
    @State private var showPaywall = false
    private var fullAccess: Bool { purchases.hasLegacyOrPro || sessionHasPro }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    settingSlider(L("字号"), value: $settings.value.fontSize, range: 22...72, step: 1, id: "fontSize")
                    settingSlider(L("行距"), value: $settings.value.lineSpacing, range: 0...36, step: 1, id: "lineSpacing")
                    settingSlider(L("文字区域高度"), value: $settings.value.heightRatio, range: 0.25...0.85, step: 0.05, id: "textHeight")
                    settingSlider(L("左右边距"), value: $settings.value.margin, range: 8...80, step: 2, id: "textMargin")
                    settingSlider(L("背景透明度"), value: $settings.value.backgroundOpacity, range: 0...1, step: 0.05, id: "backgroundOpacity")
                    Picker(L("文字颜色"), selection: Binding(
                        get: { fullAccess ? settings.value.textColor : previewColor ?? .warmWhite },
                        set: { color in
                            if fullAccess { settings.value.textColor = color }
                            else if color == .warmWhite { previewColor = nil }
                            else {
                                requestPreview(.color) { preview in
                                    if preview { previewColor = color } else { settings.value.textColor = color }
                                }
                            }
                        }
                    )) {
                        Text(L("暖白")).tag(PromptColor.warmWhite)
                        Text(L("纯白")).tag(PromptColor.white)
                        Text(L("琥珀金")).tag(PromptColor.amber)
                        Text(L("浅绿")).tag(PromptColor.green)
                    }
                }
                Section {
                    Toggle(L("水平镜像"), isOn: mirror(.horizontal, setting: \.mirrorHorizontal)).accessibilityIdentifier("mirrorHorizontal")
                    Toggle(L("垂直镜像"), isOn: mirror(.vertical, setting: \.mirrorVertical)).accessibilityIdentifier("mirrorVertical")
                    Toggle(L("开始前倒计时"), isOn: $settings.value.countdown).accessibilityIdentifier("countdownToggle")
                }
            }
            .scrollContentBackground(.hidden)
            .allowsHitTesting(previewOffer == nil)
            .accessibilityHidden(previewOffer != nil)
            .overlay {
                if let offer = previewOffer {
                    PremiumOfferPanel(feature: offer.feature, source: "appearance") {
                        guard let pendingOffer = previewOffer else { return }
                        previewOffer = nil
                        pendingOffer.use()
                    } onCancel: {
                        previewOffer = nil
                    }
                }
            }
            .navigationTitle(L("文字设置")).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(L("完成")) { dismiss() }
                        .disabled(previewOffer != nil)
                        .accessibilityIdentifier("closeAppearance")
                }
            }
            .sheet(isPresented: $showPaywall) { PaywallView() }
        }
        .presentationDetents([.fraction(0.45), .large])
        .presentationBackgroundInteraction(previewOffer == nil ? .enabled(upThrough: .fraction(0.45)) : .disabled)
        .presentationBackground(.ultraThinMaterial)
        .presentationDragIndicator(.visible)
        .interactiveDismissDisabled(previewOffer != nil)
    }
    private func mirror(_ direction: MirrorPreview, setting: WritableKeyPath<PromptSettings, Bool>) -> Binding<Bool> {
        Binding(
            get: { fullAccess ? settings.value[keyPath: setting] : previewMirror == direction },
            set: { enabled in
                if fullAccess { settings.value[keyPath: setting] = enabled }
                else if !enabled { previewMirror = nil }
                else {
                    requestPreview(.mirror) { preview in
                        if preview { previewMirror = direction } else { settings.value[keyPath: setting] = true }
                    }
                }
            }
        )
    }

    private func requestPreview(_ feature: PremiumFeature, perform: @escaping (Bool) -> Void) {
        PremiumOffer.request(feature, purchases: purchases, offer: $previewOffer, locked: { showPaywall = true }) { preview in
            if !preview || purchases.consumePreview(feature) { perform(preview) }
        }
    }

    private func settingSlider(_ title: String, value: Binding<Double>, range: ClosedRange<Double>, step: Double, id: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack { Text(title); Spacer(); Text(range.upperBound <= 1 ? String(format: "%.0f%%", value.wrappedValue * 100) : String(format: "%.0f", value.wrappedValue)).foregroundStyle(.secondary).monospacedDigit() }
            Slider(value: value, in: range, step: step).accessibilityLabel(title).accessibilityIdentifier(id)
        }.padding(.vertical, 4)
    }
}
