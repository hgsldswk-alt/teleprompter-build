import Foundation
import AVFoundation
import UIKit
import SwiftUI
import Combine

enum RecordingQuality: String, CaseIterable {
    case hd30, sd30, sd24, sd25, sd60, hd24, hd25, hd60, uhd24, uhd25, uhd30, uhd60
    var title: String {
        let resolution = width == 3840 ? "4K" : width == 1920 ? "1080p" : "720p"
        return resolution + " · " + String(fps)
    }
    var fps: Int32 { Int32(rawValue.suffix(2)) ?? 30 }
    var width: Int32 { rawValue.hasPrefix("uhd") ? 3840 : rawValue.hasPrefix("sd") ? 1280 : 1920 }
    var isStandard: Bool { width <= 1920 && fps == 30 }
    var bitrate: Int {
        switch width {
        case 3840: return fps == 60 ? 60_000_000 : 40_000_000
        case 1920: return fps == 60 ? 20_000_000 : 12_000_000
        default: return fps == 60 ? 10_000_000 : 6_000_000
        }
    }
}

final class CameraRecorder: NSObject, ObservableObject, AVCaptureVideoDataOutputSampleBufferDelegate, AVCaptureAudioDataOutputSampleBufferDelegate {
    let session = AVCaptureSession()
    @Published private(set) var isAvailable = false
    @Published private(set) var cameraDenied = false
    @Published private(set) var isRecording = false
    @Published private(set) var isFinishing = false
    @Published private(set) var isSwitchingCamera = false
    @Published private(set) var actualQuality: RecordingQuality = .hd30
    @Published private(set) var supportedQualities: [RecordingQuality] = [.hd30]
    struct Lens: Identifiable {
        let id: String
        let title: String
    }
    @Published private(set) var lenses: [Lens] = []
    @Published private(set) var canLockExposure = false
    @Published private(set) var canLockFocus = false
    @Published private(set) var exposureLocked = false
    @Published private(set) var focusLocked = false
    @Published private(set) var maxZoom: CGFloat = 1
    @Published private(set) var zoomFactor: CGFloat = 1
    @Published private(set) var isPaused = false
    @Published private(set) var routeName = ""
    @Published private(set) var micLevel: Double = 0
    @Published var message: String?
    private var lensID: String?
    private var timeline = RecordingTimeline()
    private var meterUpdated = 0.0
    private var wallStarted: Date?
    private var pausedAt: Date?
    private var pausedSeconds = 0.0
    private var rotationCoordinator: AVCaptureDevice.RotationCoordinator?
    private var rotationObservation: NSKeyValueObservation?
    private weak var previewLayer: AVCaptureVideoPreviewLayer?
    private var previewFrozen = false
    private var captureCoordinator: AVCaptureDevice.RotationCoordinator?
    private var captureDeviceID: String?

    func attachPreview(_ layer: AVCaptureVideoPreviewLayer) {
        previewLayer = layer
        queue.async {
            let device = self.cameraInput?.device
            DispatchQueue.main.async { self.rebuildRotationCoordinator(device) }
        }
    }

    private func rebuildRotationCoordinator(_ device: AVCaptureDevice?) {
        rotationObservation = nil
        rotationCoordinator = nil
        guard let device else { return }
        let coordinator = AVCaptureDevice.RotationCoordinator(device: device, previewLayer: previewLayer)
        rotationCoordinator = coordinator
        rotationObservation = coordinator.observe(\.videoRotationAngleForHorizonLevelPreview, options: [.initial, .new]) { [weak self] coordinator, _ in
            let angle = coordinator.videoRotationAngleForHorizonLevelPreview
            DispatchQueue.main.async {
                guard let self, !self.previewFrozen, self.rotationCoordinator === coordinator else { return }
                self.updatePreviewAngle(angle)
            }
        }
    }
    private func updatePreviewAngle(_ angle: CGFloat) {
        guard let connection = previewLayer?.connection else { return }
        if connection.isVideoRotationAngleSupported(angle) { connection.videoRotationAngle = angle }
    }
    var onFinished: ((URL, TimeInterval, Bool, RecordingAudioReport) -> Void)?
    private var onAudioSample: ((CMSampleBuffer, Bool) -> Void)?
    private let queue = DispatchQueue(label: "TiCi.capture", qos: .userInitiated)
    private let videoOutput = AVCaptureVideoDataOutput()
    private let audioOutput = AVCaptureAudioDataOutput()
    private var cameraInput: AVCaptureDeviceInput?
    private var audioInput: AVCaptureDeviceInput?
    private var writer: AVAssetWriter?
    private var videoWriter: AVAssetWriterInput?
    private var audioWriter: AVAssetWriterInput?
    private var startTime: CMTime?
    private var lastTime: CMTime?
    private var outputURL: URL?
    private var audioReport = RecordingAudioReport(status: .awaitingSamples)
    private var lastMicrophoneSample: TimeInterval?
    private var lastSampleRoute: [String] = []
    private var lastWrittenAudioTime: CMTime?
    private var wroteAudibleAudio = false
    private var recording = false
    private var finishing = false
    private var interrupted = false
    private var failureHandled = false
    private var observers: [NSObjectProtocol] = []
    private var position: AVCaptureDevice.Position = .front
    private var quality: RecordingQuality = .hd30
    private var backgroundTask: UIBackgroundTaskIdentifier = .invalid

    override init() {
        super.init()
        let center = NotificationCenter.default
        for name in [AVCaptureSession.wasInterruptedNotification, UIApplication.didEnterBackgroundNotification,
                     AVAudioSession.interruptionNotification, AVCaptureSession.runtimeErrorNotification] {
            observers.append(center.addObserver(forName: name, object: nil, queue: nil) { [weak self] _ in
                self?.queue.async { [weak self] in self?.finish(interruption: true) }
            })
        }
        observers.append(center.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: nil) { [weak self] note in
            let reason = (note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt).flatMap(AVAudioSession.RouteChangeReason.init(rawValue:))
            guard reason == .oldDeviceUnavailable || reason == .newDeviceAvailable else { return }
            self?.queue.async { [weak self] in
                guard let self else { return }
                self.lastMicrophoneSample = nil
                if reason == .oldDeviceUnavailable, self.audioReport.status != .silent { self.finish(interruption: true) }
            }
        })
    }
    deinit { observers.forEach(NotificationCenter.default.removeObserver) }

    func prepare() async {
        if Demo.has("-recording-fixture") {
            DispatchQueue.main.async { self.isAvailable = true }
            return
        }
        #if targetEnvironment(simulator)
        DispatchQueue.main.async { self.isAvailable = false }
        return
        #else
        let status = AVCaptureDevice.authorizationStatus(for: .video)
        var allowed = status == .authorized
        if status == .notDetermined { allowed = await AVCaptureDevice.requestAccess(for: .video) }
        guard allowed else { DispatchQueue.main.async { self.cameraDenied = true }; return }
        guard !Task.isCancelled else { return }
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            queue.async {
                self.configureCamera()
                continuation.resume()
            }
        }
        #endif
    }

    private func configureCamera() {
        guard !recording, !finishing else { return }
        session.beginConfiguration()
        defer { session.commitConfiguration() }
        let devices = AVCaptureDevice.DiscoverySession(deviceTypes: [.builtInWideAngleCamera, .builtInUltraWideCamera, .builtInTelephotoCamera,
                                                                     .builtInTrueDepthCamera], mediaType: .video, position: .unspecified).devices
        let previous = cameraInput
        guard let device = devices.first(where: { $0.uniqueID == lensID }) ??
                AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: position),
              let input = try? AVCaptureDeviceInput(device: device) else {
            DispatchQueue.main.async { self.isAvailable = previous != nil }; return
        }
        if let previous { session.removeInput(previous) }
        guard session.canAddInput(input) else {
            if let previous, session.canAddInput(previous) { session.addInput(previous) }
            DispatchQueue.main.async { self.isAvailable = previous != nil }
            return
        }
        session.addInput(input)
        position = device.position
        lensID = device.uniqueID
        cameraInput = input
        captureCoordinator = AVCaptureDevice.RotationCoordinator(device: device, previewLayer: nil)
        captureDeviceID = device.uniqueID
        session.automaticallyConfiguresApplicationAudioSession = false
        if session.outputs.isEmpty {
            videoOutput.alwaysDiscardsLateVideoFrames = true
            videoOutput.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange]
            videoOutput.setSampleBufferDelegate(self, queue: queue)
            if session.canAddOutput(videoOutput) { session.addOutput(videoOutput) }
        }
        let supported = RecordingQuality.allCases.filter { candidate in self.format(for: candidate, device: device) != nil }
        if !supported.contains(quality) { quality = supported.first(where: \.isStandard) ?? supported.first ?? .hd30 }
        if session.canSetSessionPreset(.inputPriority) { session.sessionPreset = .inputPriority }
        applyQuality(device)
        let lenses = devices.map {
            Lens(id: $0.uniqueID, title: ($0.position == .front ? L("前置") : L("后置")) + " · " + $0.localizedName)
        }
        DispatchQueue.main.async {
            self.isAvailable = true
            self.cameraDenied = false
            self.supportedQualities = supported
            self.lenses = lenses
            self.rebuildRotationCoordinator(device)
        }
        self.publishControls(device)
    }

    private func format(for quality: RecordingQuality, device: AVCaptureDevice) -> AVCaptureDevice.Format? {
        device.formats.first { format in
            let size = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
            return size.width == quality.width && size.height == quality.width * 9 / 16 &&
                format.videoSupportedFrameRateRanges.contains { $0.minFrameRate <= Double(quality.fps) && $0.maxFrameRate >= Double(quality.fps) }
        }
    }

    private func applyQuality(_ device: AVCaptureDevice) {
        guard let format = format(for: quality, device: device) else { return }
        do {
            try device.lockForConfiguration()
            device.activeFormat = format
            let duration = CMTime(value: 1, timescale: quality.fps)
            device.activeVideoMinFrameDuration = duration
            device.activeVideoMaxFrameDuration = duration
            device.unlockForConfiguration()
            let actual = quality
            DispatchQueue.main.async { self.actualQuality = actual }
            publishControls(device)
        } catch { DispatchQueue.main.async { self.message = error.localizedDescription } }
    }

    func preview() { queue.async { if self.cameraInput != nil, !self.session.isRunning { self.session.startRunning() } } }
    func setAudioHandler(_ handler: @escaping (CMSampleBuffer, Bool) -> Void) { queue.async { self.onAudioSample = handler } }
    func stopPreview() {
        queue.async {
            guard !self.recording, !self.finishing else { return }
            if self.session.isRunning { self.session.stopRunning() }
            self.disconnectMicrophone()
        }
    }
    private func disconnectMicrophone() {
        guard let input = audioInput else { return }
        session.beginConfiguration()
        session.removeInput(input)
        session.removeOutput(audioOutput)
        audioInput = nil
        lastMicrophoneSample = nil
        DispatchQueue.main.async { self.routeName = ""; self.micLevel = 0 }
        session.commitConfiguration()
    }
    @MainActor func switchCamera() {
        guard !isRecording, !isFinishing, !isSwitchingCamera else { return }
        isSwitchingCamera = true
        queue.async {
            guard !self.recording, !self.finishing else {
                DispatchQueue.main.async { self.isSwitchingCamera = false }; return
            }
            self.position = self.position == .front ? .back : .front
            self.lensID = nil
            self.configureCamera()
            if !self.session.isRunning { self.session.startRunning() }
            DispatchQueue.main.async { self.isSwitchingCamera = false }
        }
    }
    @MainActor func selectLens(_ id: String) {
        guard !isRecording, !isFinishing, !isSwitchingCamera else { return }
        isSwitchingCamera = true
        queue.async {
            self.lensID = id
            self.configureCamera()
            DispatchQueue.main.async { self.isSwitchingCamera = false }
        }
    }

    private func publishControls(_ device: AVCaptureDevice) {
        let lockExposure = device.isExposureModeSupported(.locked)
        let lockFocus = device.isFocusModeSupported(.locked)
        let exposure = device.exposureMode == .locked
        let focus = device.focusMode == .locked
        let maximum = min(6, device.maxAvailableVideoZoomFactor)
        let zoom = device.videoZoomFactor
        DispatchQueue.main.async {
            self.canLockFocus = lockFocus; self.canLockExposure = lockExposure
            self.focusLocked = focus; self.exposureLocked = exposure
            self.maxZoom = maximum; self.zoomFactor = zoom
        }
    }

    private func configureControls(_ change: @escaping (AVCaptureDevice) -> Void) {
        queue.async {
            guard let device = self.cameraInput?.device else { return }
            do {
                try device.lockForConfiguration()
                change(device)
                device.unlockForConfiguration()
                self.publishControls(device)
            } catch { DispatchQueue.main.async { self.message = error.localizedDescription } }
        }
    }

    func zoom(by multiplier: CGFloat) {
        configureControls { device in
            device.videoZoomFactor = min(min(6, device.maxAvailableVideoZoomFactor), max(device.minAvailableVideoZoomFactor, device.videoZoomFactor * multiplier))
        }
    }

    func toggleExposure() {
        configureControls { device in
            let mode: AVCaptureDevice.ExposureMode = device.exposureMode == .locked ? .continuousAutoExposure : .locked
            if device.isExposureModeSupported(mode) { device.exposureMode = mode }
        }
    }

    func toggleFocus() {
        configureControls { device in
            let mode: AVCaptureDevice.FocusMode = device.focusMode == .locked ? .continuousAutoFocus : .locked
            if device.isFocusModeSupported(mode) { device.focusMode = mode }
        }
    }

    @MainActor private func startClock() {
        wallStarted = Date()
        pausedAt = nil
        pausedSeconds = 0
        isPaused = false
    }

    @MainActor func activeDuration(at date: Date) -> TimeInterval {
        guard let wallStarted else { return 0 }
        return max(0, (pausedAt ?? date).timeIntervalSince(wallStarted) - pausedSeconds)
    }

    @MainActor func togglePause() {
        guard isRecording, !isFinishing else { return }
        let date = Date()
        if let pausedAt { pausedSeconds += date.timeIntervalSince(pausedAt); self.pausedAt = nil }
        else { pausedAt = date }
        isPaused = pausedAt != nil
        queue.async { if self.recording { self.timeline.toggle() } }
    }

    func setQuality(_ value: RecordingQuality) {
        queue.async {
            guard !self.recording, !self.finishing, let device = self.cameraInput?.device else { return }
            guard self.format(for: value, device: device) != nil else { return }
            self.quality = value
            self.session.beginConfiguration()
            self.applyQuality(device)
            self.session.commitConfiguration()
        }
    }

    func checkMicrophone() async -> Bool {
        if Demo.has("-recording-fixture") { return !Demo.has("-fixture-mic-unavailable") }
        var allowed = AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
        if AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined { allowed = await AVCaptureDevice.requestAccess(for: .audio) }
        guard allowed, !Task.isCancelled else { return false }
        let configured: Bool = await withCheckedContinuation { continuation in
            queue.async {
                self.lastMicrophoneSample = nil
                do {
                    let audio = AVAudioSession.sharedInstance()
                    try audio.setCategory(.playAndRecord, mode: .videoRecording, options: [.defaultToSpeaker, .allowBluetooth])
                    try audio.setActive(true)
                    if self.audioInput == nil {
                        guard let mic = AVCaptureDevice.default(for: .audio) else { continuation.resume(returning: false); return }
                        let input = try AVCaptureDeviceInput(device: mic)
                        self.session.beginConfiguration()
                        guard self.session.canAddInput(input), self.session.canAddOutput(self.audioOutput) else {
                            self.session.commitConfiguration(); continuation.resume(returning: false); return
                        }
                        self.session.addInput(input)
                        self.session.addOutput(self.audioOutput)
                        self.audioOutput.setSampleBufferDelegate(self, queue: self.queue)
                        self.audioInput = input
                        self.session.commitConfiguration()
                    }
                    continuation.resume(returning: true)
                } catch { continuation.resume(returning: false) }
            }
        }
        guard configured else { return false }
        for _ in 0..<15 {
            if await hasLiveMicrophone() { return true }
            do { try await Task.sleep(for: .milliseconds(100)) } catch { return false }
        }
        return false
    }

    private var inputRoute: [String] {
        AVAudioSession.sharedInstance().currentRoute.inputs.map { $0.portName }
    }

    private var microphoneIsLive: Bool {
        let route = inputRoute
        guard !route.isEmpty, route == lastSampleRoute, let lastMicrophoneSample else { return false }
        return ProcessInfo.processInfo.systemUptime - lastMicrophoneSample <= 0.75
    }

    @MainActor func hasLiveMicrophone() async -> Bool {
        if Demo.has("-recording-fixture") { return !Demo.has("-fixture-mic-unavailable") }
        return await withCheckedContinuation { continuation in
            queue.async { continuation.resume(returning: self.microphoneIsLive) }
        }
    }

    enum StartResult: Equatable { case started, microphoneUnavailable, failed }

    @MainActor func start(orientation: UIInterfaceOrientation, watermark: Bool, trialEligible: Bool, silent: Bool) async -> StartResult {
        guard !isSwitchingCamera, !Task.isCancelled else { return .failed }
        #if DEBUG
        if Demo.has("-recording-fixture") {
            startFixture(watermark: watermark, trialEligible: trialEligible)
            return .started
        }
        #endif
        return await withCheckedContinuation { continuation in
            queue.async {
                guard !self.recording, !self.finishing, let device = self.cameraInput?.device else { continuation.resume(returning: .failed); return }
                guard silent || self.microphoneIsLive else { continuation.resume(returning: .microphoneUnavailable); return }
                if silent { self.disconnectMicrophone() }
                if self.captureDeviceID != device.uniqueID || self.captureCoordinator == nil {
                    self.captureCoordinator = AVCaptureDevice.RotationCoordinator(device: device, previewLayer: nil)
                    self.captureDeviceID = device.uniqueID
                }
                guard let captureAngle = self.captureCoordinator?.videoRotationAngleForHorizonLevelCapture else { continuation.resume(returning: .failed); return }
                do {
                    let directory = VideoSaver.recordingsDirectory(demo: Demo.enabled)
                    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                    let url = directory.appendingPathComponent(UUID().uuidString).appendingPathExtension("mov")
                    self.audioReport = RecordingAudioReport(status: silent ? .silent : .awaitingSamples, route: silent ? [] : self.inputRoute)
                    self.lastWrittenAudioTime = nil
                    self.timeline = RecordingTimeline()
                    self.wroteAudibleAudio = false
                    try VideoSaver.writeMetadata(url: url, watermark: watermark, trialEligible: trialEligible, audio: self.audioReport)
                    let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
                    writer.movieFragmentInterval = CMTime(seconds: 5, preferredTimescale: 600)
                    self.writer = writer
                    self.outputURL = url
                    self.videoWriter = nil
                    self.audioWriter = nil
                    self.startTime = nil
                    self.lastTime = nil
                    self.interrupted = false
                    self.failureHandled = false
                    if let connection = self.videoOutput.connection(with: .video), connection.isVideoRotationAngleSupported(captureAngle) {
                        connection.videoRotationAngle = captureAngle
                        if connection.isVideoMirroringSupported { connection.automaticallyAdjustsVideoMirroring = false; connection.isVideoMirrored = false }
                    }
                    self.recording = true
                    DispatchQueue.main.async {
                        self.previewFrozen = true
                        if let angle = self.rotationCoordinator?.videoRotationAngleForHorizonLevelPreview { self.updatePreviewAngle(angle) }
                        self.startClock()
                        AppDelegate.lock(orientation); self.isRecording = true
                    }
                    if !self.session.isRunning { self.session.startRunning() }
                    continuation.resume(returning: .started)
                } catch { DispatchQueue.main.async { self.message = error.localizedDescription }; continuation.resume(returning: .failed) }
            }
        }
    }

    @MainActor func stop() {
        #if DEBUG
        if Demo.has("-recording-fixture") { finishFixture(); return }
        #endif
        queue.async { self.finish(interruption: false) }
    }

    #if DEBUG
    @MainActor private func startFixture(watermark: Bool, trialEligible: Bool) {
        fixtureOptions = (watermark, trialEligible)
        startClock()
        isRecording = true
    }

    @MainActor private var fixtureOptions: (watermark: Bool, trialEligible: Bool)?

    @MainActor private func finishFixture() {
        guard let options = fixtureOptions else { return }
        fixtureOptions = nil
        isPaused = false
        isFinishing = true
        isRecording = false
        Task {
            defer { isFinishing = false }
            let audio = RecordingAudioReport(status: .silent)
            let directory = VideoSaver.recordingsDirectory(demo: true)
            let url = directory.appendingPathComponent(UUID().uuidString).appendingPathExtension("mov")
            do {
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                try VideoSaver.writeMetadata(url: url, watermark: options.watermark, trialEligible: options.trialEligible, audio: audio)
                try await Self.writeFixture(to: url)
                onFinished?(url, 1, false, audio)
            } catch { message = error.localizedDescription }
        }
    }

    nonisolated private static func writeFixture(to url: URL) async throws {
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 64, AVVideoHeightKey: 64
        ])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: 64, kCVPixelBufferHeightKey as String: 64
        ])
        guard writer.canAdd(input) else { throw CocoaError(.fileWriteUnknown) }
        writer.add(input)
        guard writer.startWriting() else { throw writer.error ?? CocoaError(.fileWriteUnknown) }
        writer.startSession(atSourceTime: .zero)
        guard let pool = adaptor.pixelBufferPool else { throw CocoaError(.fileWriteUnknown) }
        var pixel: CVPixelBuffer?
        guard CVPixelBufferPoolCreatePixelBuffer(nil, pool, &pixel) == kCVReturnSuccess, let pixel else {
            throw CocoaError(.fileWriteUnknown)
        }
        CVPixelBufferLockBaseAddress(pixel, [])
        if let base = CVPixelBufferGetBaseAddress(pixel) {
            base.initializeMemory(as: UInt8.self, repeating: 0, count: CVPixelBufferGetBytesPerRow(pixel) * 64)
        }
        CVPixelBufferUnlockBaseAddress(pixel, [])
        for frame in 0..<2 {
            for _ in 0..<100 where !input.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(10)) }
            guard input.isReadyForMoreMediaData, adaptor.append(pixel, withPresentationTime: CMTime(value: Int64(frame), timescale: 1)) else {
                throw writer.error ?? CocoaError(.fileWriteUnknown)
            }
        }
        input.markAsFinished()
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            writer.finishWriting { continuation.resume() }
        }
        guard writer.status == .completed else { throw writer.error ?? CocoaError(.fileWriteUnknown) }
    }
    #endif

    private func finish(interruption: Bool) {
        guard recording, !finishing else { return }
        recording = false
        finishing = true
        interrupted = interruption
        DispatchQueue.main.async {
            self.isRecording = false
            self.isPaused = false
            self.isFinishing = true
            AppDelegate.lock(nil)
            self.backgroundTask = UIApplication.shared.beginBackgroundTask(withName: "Finish recording") { [weak self] in
                guard let self, self.backgroundTask != .invalid else { return }
                UIApplication.shared.endBackgroundTask(self.backgroundTask)
                self.backgroundTask = .invalid
            }
        }
        guard let writer, let url = outputURL else { complete(nil, duration: 0, interruption: interruption); return }
        let duration = startTime.flatMap { start in lastTime.map { max(0, CMTimeGetSeconds($0 - start)) } } ?? 0
        if writer.status == .writing {
            videoWriter?.markAsFinished()
            audioWriter?.markAsFinished()
            writer.finishWriting {
                self.queue.async { self.complete(url, duration: duration, interruption: interruption || writer.status != .completed) }
            }
        } else {
            if writer.status == .unknown { writer.cancelWriting() }
            complete(url, duration: duration, interruption: interruption || writer.status == .failed)
        }
    }

    private func complete(_ url: URL?, duration: Double, interruption: Bool) {
        let writerError = writer?.error
        if audioReport.status == .awaitingSamples { audioReport.fail(.noSamples) }
        if audioReport.status == .captured, !wroteAudibleAudio { audioReport.fail(.noSignal) }
        let audio = audioReport
        writer = nil; videoWriter = nil; audioWriter = nil; finishing = false
        DispatchQueue.main.async {
            self.isFinishing = false
            self.previewFrozen = false
            if let angle = self.rotationCoordinator?.videoRotationAngleForHorizonLevelPreview { self.updatePreviewAngle(angle) }
            if let writerError { self.message = L("录制写入中断，已保留文件。") + "\n" + writerError.localizedDescription }
            if let url { self.onFinished?(url, duration, interruption, audio) }
            if self.backgroundTask != .invalid { UIApplication.shared.endBackgroundTask(self.backgroundTask); self.backgroundTask = .invalid }
        }
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput incoming: CMSampleBuffer, from connection: AVCaptureConnection) {
        let isVideo = output === videoOutput
        let audioPower = isVideo ? -Float.infinity : (connection.audioChannels.map(\.averagePowerLevel).max() ?? -Float.infinity)
        guard CMSampleBufferDataIsReady(incoming), CMSampleBufferGetNumSamples(incoming) > 0 else { return }
        if !isVideo {
            lastMicrophoneSample = ProcessInfo.processInfo.systemUptime
            lastSampleRoute = inputRoute
            if !recording || audioReport.status != .silent {
                onAudioSample?(incoming, audioPower > -38)
            }
            if ProcessInfo.processInfo.systemUptime - meterUpdated > 0.15 {
                meterUpdated = ProcessInfo.processInfo.systemUptime
                let route = lastSampleRoute.joined(separator: " · ")
                let level = Double(audioPower.isFinite ? min(1, max(0, (audioPower + 60) / 60)) : 0)
                DispatchQueue.main.async { self.routeName = route; self.micLevel = level }
            }
        }
        guard recording, let writer else { return }
        if writer.status == .failed || writer.status == .cancelled { failWritingOnce(); return }
        let rawTime = CMSampleBufferGetPresentationTimeStamp(incoming)
        guard let time = timeline.timestamp(rawTime, video: isVideo, after: lastTime, frame: CMTime(value: 1, timescale: quality.fps)) else { return }
        if !isVideo, let lastWrittenAudioTime, time <= lastWrittenAudioTime { return }
        let sampleBuffer: CMSampleBuffer
        if timeline.removed > .zero {
            var timing = CMSampleTimingInfo(duration: .invalid, presentationTimeStamp: .invalid, decodeTimeStamp: .invalid)
            guard CMSampleBufferGetSampleTimingInfo(incoming, at: 0, timingInfoOut: &timing) == noErr else { return }
            timing.presentationTimeStamp = time
            if timing.decodeTimeStamp.isNumeric { timing.decodeTimeStamp = timing.decodeTimeStamp - timeline.removed }
            var retimed: CMSampleBuffer?
            guard CMSampleBufferCreateCopyWithNewTiming(allocator: kCFAllocatorDefault, sampleBuffer: incoming,
                                                       sampleTimingEntryCount: 1, sampleTimingArray: &timing,
                                                       sampleBufferOut: &retimed) == noErr, let retimed else { return }
            sampleBuffer = retimed
        } else { sampleBuffer = incoming }
        if writer.status == .unknown, isVideo {
            guard let description = CMSampleBufferGetFormatDescription(sampleBuffer) else { return }
            let size = CMVideoFormatDescriptionGetDimensions(description)
            let video = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264,
                AVVideoWidthKey: Int(size.width), AVVideoHeightKey: Int(size.height),
                AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: quality.bitrate, AVVideoExpectedSourceFrameRateKey: quality.fps]])
            video.expectsMediaDataInRealTime = true
            guard writer.canAdd(video) else { failWritingOnce(); return }
            writer.add(video)
            videoWriter = video
            if audioReport.status != .silent {
                let audio = AVAssetWriterInput(mediaType: .audio, outputSettings: [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 44100, AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 128000])
                audio.expectsMediaDataInRealTime = true
                if writer.canAdd(audio) { writer.add(audio); audioWriter = audio }
                else { audioReport.fail(.cannotAddTrack) }
            }
            guard writer.startWriting() else { failWritingOnce(); return }
            writer.startSession(atSourceTime: time)
            startTime = time
        }
        guard writer.status == .writing, let startTime, time >= startTime else { return }
        let input = isVideo ? videoWriter : audioWriter
        if let input, input.isReadyForMoreMediaData {
            if !input.append(sampleBuffer) {
                if !isVideo { audioReport.fail(.appendFailed) }
                failWritingOnce()
                return
            }
            if isVideo {
                lastTime = time
                if audioReport.status != .silent, CMTimeGetSeconds(time - (lastWrittenAudioTime ?? startTime)) > 2 {
                    audioReport.fail(.samplesStopped)
                }
            } else {
                lastWrittenAudioTime = time
                wroteAudibleAudio = wroteAudibleAudio || audioPower > -80
                if audioReport.status == .awaitingSamples { audioReport.status = .captured }
                if audioReport.firstSampleSeconds == nil { audioReport.firstSampleSeconds = CMTimeGetSeconds(time - startTime) }
                for route in lastSampleRoute where !audioReport.route.contains(route) { audioReport.route.append(route) }
            }
        }
        if writer.status == .failed || writer.status == .cancelled { failWritingOnce() }
    }

    private func failWritingOnce() {
        guard !failureHandled else { return }
        failureHandled = true
        finish(interruption: true)
    }
}

struct CameraPreview: UIViewRepresentable {
    let camera: CameraRecorder
    final class Surface: UIView {
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
        var preview: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
    }
    func makeUIView(context: Context) -> Surface {
        let view = Surface()
        view.preview.videoGravity = .resizeAspectFill
        view.preview.session = camera.session
        camera.attachPreview(view.preview)
        return view
    }
    func updateUIView(_ view: Surface, context: Context) {}
}
