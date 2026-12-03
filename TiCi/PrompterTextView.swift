import SwiftUI
import UIKit

struct PrompterTextView: UIViewRepresentable {
    let text: String
    let tokens: [VoiceAligner.Token]
    var settings: PromptSettings
    var running: Bool
    var targetOffset: Int
    var onManualSeek: (Int) -> Void
    var onProgress: (Int) -> Void
    var onTap: () -> Void
    var source: Script? = nil
    var baseOffset = 0
    var isPage = false
    var endOffset: Int? = nil
    var pausedForCue = false
    var continuousTargetSeconds: Double? = nil

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> UITextView {
        let storage = NSTextStorage()
        let layout = NSLayoutManager()
        storage.addLayoutManager(layout)
        let container = NSTextContainer(size: .zero)
        container.widthTracksTextView = true
        layout.addTextContainer(container)
        let view = UITextView(frame: .zero, textContainer: container)
        view.isEditable = false
        view.isSelectable = false
        view.backgroundColor = .clear
        view.showsVerticalScrollIndicator = false
        view.textContainer.lineFragmentPadding = 0
        view.delegate = context.coordinator
        view.accessibilityIdentifier = "prompterText"
        view.accessibilityLabel = L("提词正文")
        view.accessibilityTraits = .staticText
        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.tapped))
        tap.cancelsTouchesInView = false
        view.addGestureRecognizer(tap)
        context.coordinator.view = view
        context.coordinator.startDisplayLink()
        return view
    }

    func updateUIView(_ view: UITextView, context: Context) {
        context.coordinator.parent = self
        context.coordinator.update()
    }

    static func dismantleUIView(_ view: UITextView, coordinator: Coordinator) {
        coordinator.link?.invalidate()
        view.delegate = nil
    }

    final class Coordinator: NSObject, UITextViewDelegate {
        var parent: PrompterTextView
        weak var view: UITextView?
        var link: CADisplayLink?
        private var timestamp: CFTimeInterval = 0
        private var lastSettings: PromptSettings?
        private var lastText = ""
        private var lastBaseOffset = -1
        private var richSource: NSAttributedString?
        private var baseColors: NSAttributedString?
        private var lastSourceID: UUID?
        private var lastSize: CGSize = .zero
        private var shadedOffset = 0
        private var target: CGFloat?
        private var lastTarget = -1
        private var dragging = false
        private var progress = 0
        private var pointsPerSecond: CGFloat = 0
        private var timingTokens: [VoiceAligner.Token] = []
        private var restoreOffset: Int?
        private var stationaryElapsed = 0.0

        init(_ parent: PrompterTextView) { self.parent = parent }
        func startDisplayLink() {
            link = CADisplayLink(target: self, selector: #selector(tick(_:)))
            let maxRate = Float(view?.window?.screen.maximumFramesPerSecond ?? UIScreen.main.maximumFramesPerSecond)
            link?.preferredFrameRateRange = CAFrameRateRange(minimum: min(30, maxRate), maximum: maxRate, preferred: maxRate)
            link?.add(to: .main, forMode: .common)
        }

        func update() {
            guard let view else { return }
            let old = lastSettings
            let changedText = lastText != parent.text || lastBaseOffset != parent.baseOffset
            if lastSourceID != parent.source?.id {
                lastSourceID = parent.source?.id
                richSource = parent.source?.richText.flatMap { try? RichScriptText.read($0) }
            }
            let localTarget = max(0, parent.targetOffset - parent.baseOffset)
            let changedTypography = old?.fontSize != parent.settings.fontSize || old?.lineSpacing != parent.settings.lineSpacing || old?.textColor != parent.settings.textColor
            let changedLayout = changedTypography || old?.margin != parent.settings.margin || old?.leftMargin != parent.settings.leftMargin ||
                old?.rightMargin != parent.settings.rightMargin || old?.guidePosition != parent.settings.guidePosition ||
                old?.mirrorHorizontal != parent.settings.mirrorHorizontal || old?.mirrorVertical != parent.settings.mirrorVertical
            if changedText { restoreOffset = localTarget; stationaryElapsed = 0 }
            else if changedLayout { restoreOffset = parent.settings.scrollMode == .voice ? localTarget : currentOffset() }
            if changedText || changedTypography {
                let paragraph = NSMutableParagraphStyle()
                paragraph.lineSpacing = parent.settings.lineSpacing
                let attributes: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: parent.settings.fontSize, weight: .semibold),
                    .foregroundColor: Design.promptColor(parent.settings.textColor), .paragraphStyle: paragraph]
                let saved = view.contentOffset
                let rendered = NSMutableAttributedString(string: parent.text, attributes: attributes)
                let range = NSRange(location: parent.baseOffset, length: rendered.length)
                if let richSource, NSMaxRange(range) <= richSource.length,
                   (richSource.string as NSString).substring(with: range) == parent.text {
                    richSource.enumerateAttributes(in: range) { attrs, oldRange, _ in
                        let part = NSRange(location: oldRange.location - range.location, length: oldRange.length)
                        if let oldFont = attrs[.font] as? UIFont {
                            let traits = oldFont.fontDescriptor.symbolicTraits.intersection([.traitBold, .traitItalic])
                            if !traits.isEmpty, let descriptor = UIFont.systemFont(ofSize: parent.settings.fontSize).fontDescriptor.withSymbolicTraits(traits) {
                                rendered.addAttribute(.font, value: UIFont(descriptor: descriptor, size: parent.settings.fontSize), range: part)
                            }
                        }
                        if let underlined = attrs[.underlineStyle] { rendered.addAttribute(.underlineStyle, value: underlined, range: part) }
                        if let color = attrs[.foregroundColor] as? UIColor,
                           color != .black, color != .label { rendered.addAttribute(.foregroundColor, value: color, range: part) }
                    }
                }
                baseColors = rendered
                view.attributedText = rendered
                view.contentOffset = saved
                lastText = parent.text
                lastBaseOffset = parent.baseOffset
                shadedOffset = 0
                shade(to: restoreOffset ?? localTarget)
            }
            if changedText || timingTokens.count != parent.tokens.count {
                timingTokens = parent.tokens
                lastSize = .zero
            }
            if changedLayout { lastSize = .zero }
            view.transform = CGAffineTransform(scaleX: parent.settings.mirrorHorizontal ? -1 : 1, y: parent.settings.mirrorVertical ? -1 : 1)
            if changedText || changedLayout || old?.chineseRate != parent.settings.chineseRate || old?.englishRate != parent.settings.englishRate || old?.targetSeconds != parent.settings.targetSeconds {
                lastSize = .zero
            }
            lastSettings = parent.settings
        }

        private var readingY: CGFloat {
            guard let view else { return 0 }
            return view.bounds.height * parent.settings.guidePosition
        }

        private func updateInsets() {
            guard let view, view.bounds.size != lastSize else { return }
            if restoreOffset == nil { restoreOffset = parent.settings.scrollMode == .voice ? max(0, parent.targetOffset - parent.baseOffset) : progress }
            lastSize = view.bounds.size
            let left = parent.settings.leftMargin ?? parent.settings.margin
            let right = parent.settings.rightMargin ?? parent.settings.margin
            view.textContainerInset = UIEdgeInsets(top: readingY, left: parent.settings.mirrorHorizontal ? right : left,
                                                  bottom: view.bounds.height, right: parent.settings.mirrorHorizontal ? left : right)
            view.layoutManager.ensureLayout(for: view.textContainer)
            pointsPerSecond = ReadingPace.pointsPerSecond(tokens: timingTokens, layout: view.layoutManager,
                                                         container: view.textContainer, settings: parent.settings)
            if let seconds = parent.continuousTargetSeconds {
                pointsPerSecond = y(for: parent.endOffset ?? view.textStorage.length) / max(1, seconds)
            }
            lastTarget = -1
        }

        private func y(for offset: Int) -> CGFloat {
            guard let view, view.textStorage.length > 0 else { return 0 }
            let index = min(max(0, offset), view.textStorage.length - 1)
            let glyph = view.layoutManager.glyphIndexForCharacter(at: index)
            let rect = view.layoutManager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
            return min(max(0, rect.minY + view.textContainerInset.top - readingY), max(0, view.contentSize.height - view.bounds.height))
        }

        private func currentOffset() -> Int {
            guard let view else { return 0 }
            let point = CGPoint(x: view.textContainerInset.left + 2, y: view.contentOffset.y + readingY + 2)
            guard let position = view.closestPosition(to: point) else { return 0 }
            return view.offset(from: view.beginningOfDocument, to: position)
        }

        private func shade(to raw: Int) {
            guard let view else { return }
            let offset = min(max(0, raw), view.textStorage.length)
            guard offset != shadedOffset else { return }
            let lower = min(offset, shadedOffset)
            let length = abs(offset - shadedOffset)
            baseColors?.enumerateAttribute(.foregroundColor, in: NSRange(location: lower, length: length)) { value, range, _ in
                let color = value as? UIColor ?? Design.promptColor(parent.settings.textColor)
                view.textStorage.addAttribute(.foregroundColor, value: offset > shadedOffset ? color.withAlphaComponent(0.42) : color, range: range)
            }
            shadedOffset = offset
        }

        @objc func tick(_ display: CADisplayLink) {
            let elapsed = timestamp == 0 ? 0 : min(0.05, display.timestamp - timestamp)
            timestamp = display.timestamp
            guard let view, view.bounds.height > 0 else { return }
            updateInsets()
            if let restoreOffset, !dragging {
                target = y(for: restoreOffset)
                progress = restoreOffset
                lastTarget = parent.targetOffset
                self.restoreOffset = nil
            }
            if !dragging, lastTarget != parent.targetOffset {
                lastTarget = parent.targetOffset
                let local = min(view.textStorage.length, max(0, parent.targetOffset - parent.baseOffset))
                progress = local
                target = y(for: local)
            }
            if !dragging, let target {
                let difference = target - view.contentOffset.y
                if abs(difference) < 0.5 { self.target = nil; view.contentOffset.y = target }
                else { view.contentOffset.y += difference * min(1, elapsed * 9) }
            } else if parent.running, !parent.isPage, !parent.pausedForCue, parent.settings.scrollMode == .constant, !dragging {
                let last = parent.endOffset.map { max(0, $0 - parent.baseOffset) } ?? view.textStorage.length
                let endY = y(for: last)
                let speed = parent.settings.targetSeconds > 0 ? 1 : parent.settings.speed
                let step = elapsed * pointsPerSecond * speed
                let nextY = min(endY, view.contentOffset.y + step)
                view.contentOffset.y = nextY
                if endY < 0.5 { stationaryElapsed += elapsed }
                let atEnd = nextY >= endY && (endY >= 0.5 || stationaryElapsed >= (parent.continuousTargetSeconds ?? 1))
                let offset = atEnd ? view.textStorage.length : currentOffset()
                if abs(offset - progress) >= 4 || (atEnd && offset != progress) {
                    progress = offset
                    parent.onProgress(offset + parent.baseOffset)
                }
            }
            let offset = dragging ? currentOffset() : parent.settings.scrollMode == .constant ? progress : parent.targetOffset - parent.baseOffset
            if abs(offset - shadedOffset) >= 4 { shade(to: offset) }
        }

        @objc func tapped() { parent.onTap() }
        func scrollViewWillBeginDragging(_ scrollView: UIScrollView) { dragging = true; target = nil }
        func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
            if !decelerate { finishDragging() }
        }
        func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) { finishDragging() }
        private func finishDragging() {
            restoreOffset = nil
            progress = currentOffset()
            parent.onManualSeek(progress + parent.baseOffset)
            lastTarget = progress + parent.baseOffset
            stationaryElapsed = 0
            dragging = false
        }
    }
}

enum ReadingPace {
    static func pointsPerSecond(tokens: [VoiceAligner.Token], layout: NSLayoutManager,
                                container: NSTextContainer, settings: PromptSettings) -> CGFloat {
        guard !tokens.isEmpty else { return 0 }
        let glyphs = layout.glyphRange(for: container)
        var lineCount = 0
        layout.enumerateLineFragments(forGlyphRange: glyphs) { _, _, _, _, _ in lineCount += 1 }
        guard lineCount > 0 else { return 0 }
        let han = tokens.filter(\.isHan).count
        let minutes = settings.targetSeconds > 0 ? Double(settings.targetSeconds) / 60 :
            Double(han) / settings.chineseRate + Double(tokens.count - han) / settings.englishRate
        guard minutes > 0 else { return 0 }
        let averageUnitsPerLine = Double(tokens.count) / Double(lineCount)
        let averageLineHeight = layout.usedRect(for: container).height / CGFloat(lineCount)
        let unitsPerSecond = Double(tokens.count) / (minutes * 60)
        return averageLineHeight * CGFloat(unitsPerSecond / averageUnitsPerLine)
    }
}
