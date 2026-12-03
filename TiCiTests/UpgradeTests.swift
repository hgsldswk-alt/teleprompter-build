import XCTest
import CoreMedia
import UIKit

final class UpgradeTests: XCTestCase {
    func testMixedUTF16ParagraphsCuesAndTargetPace() {
        let body = "One two\n\nSkip 😀 me\n\n三四"
        let plan = ReadingPlan(body: body, cues: [
            ScriptCue(paragraph: 1, kind: .silent, text: ""),
            ScriptCue(paragraph: 2, kind: .pause, text: "")
        ])
        XCTAssertEqual(plan.tokens.map(\.text), ["one", "two", "三", "四"])
        XCTAssertEqual(plan.starts.count, 2)
        let next = plan.jump(from: 0, by: 1)
        XCTAssertTrue((body as NSString).substring(from: next).hasPrefix("三"))
        XCTAssertEqual(plan.nextPause(from: 0, through: next), next)
        XCTAssertEqual(plan.jump(from: next, by: -1), 0)
        XCTAssertEqual(plan.progress(at: plan.length), 1)
        var settings = PromptSettings()
        settings.targetSeconds = 90
        XCTAssertEqual(plan.remaining(at: 0, settings: settings), 90)
        XCTAssertEqual(plan.pageDuration(at: 0, settings: settings) + plan.pageDuration(at: next, settings: settings), 90, accuracy: 0.01)
        XCTAssertEqual(plan.remaining(at: plan.length, settings: settings), 0)
    }

    func testCueMovesWhenParagraphInsertedAndDropsOnDeletion() {
        let cue = ScriptCue(paragraph: 1, kind: .reminder, text: "watch")
        let old = "Start\nEnd"
        let inserted = CueEditing.relocate([cue], in: old, range: NSRange(location: 0, length: 0), replacement: "New\n")
        XCTAssertEqual(inserted.first?.paragraph, 2)
        XCTAssertEqual(inserted.first?.id, cue.id)
        XCTAssertTrue(CueEditing.relocate([cue], in: old, range: NSRange(location: 6, length: 3), replacement: "").isEmpty)
    }

    func testBackupRetainsRichTextAndProducesFreshIDs() throws {
        var script = Script(title: "Script", body: "Hello", readingOffset: 3)
        let rich = NSAttributedString(string: script.body, attributes: [
            .font: UIFont.boldSystemFont(ofSize: 18),
            .underlineStyle: NSUnderlineStyle.single.rawValue
        ])
        script.richText = try RichScriptText.rtf(rich)
        script.cues = [ScriptCue(paragraph: 0, kind: .reminder, text: "Look up")]
        let data = try ScriptBackup.encode([script])
        let restored = try XCTUnwrap(ScriptBackup.decode(data).first)
        XCTAssertNotEqual(restored.id, script.id)
        XCTAssertEqual(restored.cues, script.cues)
        XCTAssertEqual(restored.readingOffset, 3)
        XCTAssertEqual(RichScriptText.attributed(restored).attribute(.underlineStyle, at: 0, effectiveRange: nil) as? Int, 1)
    }

    func testWorkCodeCanBeImportedTwiceWithoutLeakingTextOrOverwriting() throws {
        let work = DIYWork(name: "Private name", kind: .template, body: "Private first\n\nPrivate second",
                           cues: [ScriptCue(paragraph: 1, kind: .reminder, text: "Private cue")], targetSeconds: 45)
        let shared = work.shareCopy(publicName: "Public", includeText: false)
        XCTAssertEqual(shared.body, "{{1}}\n\n{{2}}")
        XCTAssertEqual(shared.cues?.first?.text, "")
        let data = try DIYTransfer.encode(shared)
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("Private"))
        let code = try XCTUnwrap(DIYTransfer.code(data))
        let first = try XCTUnwrap(DIYTransfer.decodeCode(in: "Caption\n" + code))
        let second = try XCTUnwrap(DIYTransfer.decodeCode(in: "ticiprompt://import/" + code))
        XCTAssertNotEqual(first.id, second.id)
        XCTAssertEqual(first.name, "Public")
        XCTAssertEqual(second.targetSeconds, 45)
        XCTAssertTrue(second.received)
        XCTAssertThrowsError(try DIYTransfer.decode(Data(#"{"version":2}"#.utf8))) { error in
            guard case .newer? = error as? DIYTransferError else { return XCTFail("Wrong error: \(error)") }
        }
    }

    @MainActor func testWorkLibraryPersistsRepeatedImportAndManualScriptOrder() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let library = DIYStore(directory: folder)
        let work = DIYWork(name: "Example", kind: .template, body: "{{1}}")
        try library.add(work)
        try library.add(work)
        let reopened = DIYStore(directory: folder)
        XCTAssertEqual(reopened.works.count, 2)
        XCTAssertEqual(Set(reopened.works.map(\.id)).count, 2)
        let location = folder.appendingPathComponent("Scripts")
        let store = ScriptStore(directory: location, seed: false)
        let first = Script(title: "Alpha", body: "searchable")
        let second = Script(title: "Beta", body: "other")
        XCTAssertTrue(store.save(first))
        XCTAssertTrue(store.save(second))
        store.move(IndexSet(integer: 0), to: 2)
        let scripts = ScriptStore(directory: location, seed: false).scripts
        XCTAssertEqual(ScriptSort.manual.apply(scripts, query: "").map(\.id), [first.id, second.id])
        XCTAssertEqual(ScriptSort.title.apply(scripts, query: "SEARCH").map(\.id), [first.id])
    }

    func testPortableStylePreservesReceiverCameraAndRemoteSettings() throws {
        var owner = PromptSettings()
        owner.textColor = .amber
        owner.paged = true
        owner.targetSeconds = 90
        owner.mirrorHorizontal = true
        owner.recordingQuality = "uhd60"
        owner.remoteEnabled = false
        let work = DIYWork(name: "Style", kind: .style, style: PortablePromptStyle(owner))
        let received = try DIYTransfer.decode(DIYTransfer.encode(work))
        var base = PromptSettings()
        base.cameraMode = true
        base.recordingQuality = "hd30"
        let applied = try XCTUnwrap(received.style?.applied(to: base))
        XCTAssertEqual(applied.recordingQuality, "hd30")
        XCTAssertTrue(applied.cameraMode)
        XCTAssertTrue(applied.remoteEnabled)
        XCTAssertEqual(applied.textColor, .amber)
        XCTAssertEqual(applied.targetSeconds, 90)
        XCTAssertTrue(applied.paged && applied.mirrorHorizontal)
    }

    func testPauseTimelineDropsGapAndWaitsForVideoOnResume() {
        func time(_ frame: Int64) -> CMTime { CMTime(value: frame, timescale: 30) }
        var timeline = RecordingTimeline()
        XCTAssertEqual(timeline.timestamp(time(12), video: true, after: time(11), frame: time(1)), time(12))
        timeline.toggle()
        XCTAssertNil(timeline.timestamp(time(30), video: true, after: time(12), frame: time(1)))
        timeline.toggle()
        XCTAssertNil(timeline.timestamp(time(56), video: false, after: time(12), frame: time(1)))
        XCTAssertEqual(timeline.timestamp(time(60), video: true, after: time(12), frame: time(1)), time(13))
        XCTAssertEqual(timeline.timestamp(time(61), video: false, after: time(13), frame: time(1)), time(14))
        timeline.toggle()
        timeline.toggle()
        XCTAssertEqual(timeline.timestamp(time(110), video: true, after: time(14), frame: time(1)), time(15))
    }

    func testTrimRatiosAndSRTTimecodes() {
        let source = CGSize(width: 1920, height: 1080)
        let crop = ClipAspect.portrait.centered(in: source)
        XCTAssertEqual(crop.height, 1056)
        XCTAssertEqual(crop.midX, 960)
        XCTAssertEqual(crop.width / crop.height, 9.0 / 16, accuracy: 0.002)
        XCTAssertEqual(ClipAspect.square.centered(in: source).size, CGSize(width: 1080, height: 1080))
        XCTAssertEqual(ClipAspect.landscape.centered(in: source).size, source)
        XCTAssertNil(ClipEdit(start: 12, end: 6, aspect: .landscape).bounded(by: 20))
        XCTAssertEqual(ClipEdit(start: 1, end: 4, aspect: .square).bounded(by: 10), 1...4)
        let srt = CaptionCue.srt([CaptionCue(start: 61.23, end: 62.5, text: "Hello"), CaptionCue(start: 10, end: 9, text: "Bad")])
        XCTAssertEqual(srt, "1\n00:01:01,230 --> 00:01:02,500\nHello\n")
    }

    func testRemoteConflictAndMIDIButtonFiltering() {
        var buttons = RemoteBindings()
        XCTAssertFalse(buttons.assign(" ", to: .record))
        XCTAssertTrue(buttons.assign(" ", to: .record, replace: true))
        XCTAssertEqual(buttons.action(for: " "), .record)
        XCTAssertEqual(MIDIButtonEvent(word: 0x2090_3C7F)?.key, "midi:1:Note 60")
        XCTAssertEqual(MIDIButtonEvent(word: 0x2090_3C00)?.pressed, false)
        XCTAssertEqual(MIDIButtonEvent(word: 0x20B2_407F)?.key, "midi:3:CC 64")
        XCTAssertNil(MIDIButtonEvent(word: 0x2080_3C7F))
    }

    func testReviewDoesNotCountSameRecordingOnTwoDays() {
        var progress = CoreReviewProgress()
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let first = Date(timeIntervalSince1970: 3600)
        let second = first.addingTimeInterval(86400)
        progress.record(id: "recording-a", at: first, calendar: calendar)
        progress.record(id: "recording-a", at: second, calendar: calendar)
        XCTAssertFalse(progress.isEligible)
        progress.record(id: "prompt-b", at: second, calendar: calendar)
        XCTAssertTrue(progress.isEligible)
    }

    func testWordReportsAnExplicitBlankPage() throws {
        let xml = Data(#"<w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main"><w:body><w:p><w:r><w:t>First</w:t><w:br w:type="page"/><w:br w:type="page"/><w:t>Third</w:t></w:r></w:p></w:body></w:document>"#.utf8)
        let (body, blank) = try TextImporter.wordPages(xml)
        XCTAssertEqual(body, "First\n\nThird")
        XCTAssertEqual(blank, [2])
    }

    func testBinaryWordReadsMainStoryAndRejectsBrokenChain() throws {
        var doc = Data(repeating: 0, count: 13 * 512)
        func put(_ number: Int, _ offset: Int, _ length: Int = 4) {
            for i in 0..<length { doc[offset + i] = UInt8(truncatingIfNeeded: number >> (8 * i)) }
        }
        let end = 0xFFFF_FFFE
        let free = 0xFFFF_FFFF
        doc.replaceSubrange(0..<8, with: [0xD0, 0xCF, 0x11, 0xE0, 0xA1, 0xB1, 0x1A, 0xE1])
        put(0xFFFE, 28, 2); put(9, 30, 2); put(6, 32, 2)
        put(1, 44); put(1, 48); put(4096, 56); put(11, 60); put(1, 64); put(end, 68)
        for index in 0..<109 { put(index == 0 ? 0 : free, 76 + index * 4) }
        for index in 0..<128 { put(free, 512 + index * 4) }
        put(0xFFFF_FFFD, 512); put(end, 516)
        for index in 2...8 { put(index + 1, 512 + index * 4) }
        for index in 9...11 { put(end, 512 + index * 4) }
        func entry(_ name: String, _ index: Int, _ type: Int, _ sector: Int, _ size: Int) throws {
            let base = 1024 + index * 128
            let data = try XCTUnwrap((name + "\0").data(using: .utf16LittleEndian))
            doc.replaceSubrange(base..<(base + data.count), with: data)
            put(data.count, base + 64, 2); put(type, base + 66, 1)
            put(sector, base + 116); put(size, base + 120)
        }
        try entry("Root Entry", 0, 5, 10, 64)
        try entry("WordDocument", 1, 2, 2, 4096)
        try entry("0Table", 2, 2, 0, 21)
        let word = 1536
        let content = "Hello\r世界"
        put(0xA5EC, word, 2); put(0x00C1, word + 2, 2)
        put(14, word + 32, 2); put(22, word + 62, 2)
        put(content.utf16.count, word + 76); put(93, word + 152, 2)
        put(0, word + 418); put(21, word + 422)
        let bytes = try XCTUnwrap(content.data(using: .utf16LittleEndian))
        doc.replaceSubrange((word + 512)..<(word + 512 + bytes.count), with: bytes)
        let table = 5632
        put(2, table, 1); put(16, table + 1)
        put(content.utf16.count, table + 9); put(512, table + 15)
        put(end, 6144)
        XCTAssertEqual(try TextImporter.text(data: doc, extension: "doc"), "Hello\n世界")
        put(2, 512 + 2 * 4)
        XCTAssertThrowsError(try TextImporter.text(data: doc, extension: "doc"))
    }
}
