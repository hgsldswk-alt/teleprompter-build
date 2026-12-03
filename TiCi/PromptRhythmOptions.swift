import SwiftUI

extension PromptColor {
    var title: String {
        switch self {
        case .warmWhite: return L("暖白")
        case .white: return L("白色")
        case .amber: return L("琥珀")
        case .green: return L("绿色")
        }
    }
}

extension ReadingGuide {
    var title: String {
        switch self {
        case .line: return L("阅读线")
        case .arrows: return L("箭头")
        case .band: return L("当前句带")
        case .none: return L("关闭")
        }
    }
}

struct TargetTimeControl: View {
    @Binding var seconds: Int
    var body: some View {
        HStack {
            Text(L("目标时长"))
            Spacer()
            Menu {
                Button(L("自动")) { seconds = 0 }
                ForEach([30, 60, 90, 120, 180, 300, 600, 1800], id: \.self) { value in
                    Button(durationText(value)) { seconds = value }
                }
            } label: {
                Label(seconds == 0 ? L("自动") : durationText(seconds), systemImage: "chevron.up.chevron.down")
                    .font(.subheadline)
            }.buttonStyle(.borderless)
            TextField(L("秒数"), value: $seconds, format: .number.grouping(.never))
                .keyboardType(.numberPad).multilineTextAlignment(.trailing)
                .frame(width: 56).textFieldStyle(.roundedBorder)
                .accessibilityLabel(L("秒数"))
        }
        .onChange(of: seconds) { _, value in
            let bounded = min(7200, max(0, value))
            if value != bounded { seconds = bounded }
        }
        .accessibilityElement(children: .contain).accessibilityIdentifier("targetDuration")
    }
}

struct PromptRhythmOptions: View {
    @Binding var value: PromptSettings

    var body: some View {
        Section(L("走稿节奏")) {
            Picker(L("走稿方式"), selection: $value.paged) {
                Text(L("连续滚动")).tag(false)
                Text(L("按段分页")).tag(true)
            }.accessibilityIdentifier("pageMode")
            TargetTimeControl(seconds: $value.targetSeconds)
            Slider(value: $value.speed, in: 0.5...2, step: 0.05) { Text(L("滚动速度")) }
            Toggle(L("开始前倒计时"), isOn: $value.countdown)
            Stepper(value: $value.recordingCountdown, in: 0...10) {
                LabeledContent(L("录前倒计时"), value: value.recordingCountdown == 0 ? L("关闭") : durationText(value.recordingCountdown))
            }
        }
        Section(L("文字区")) {
            Picker(L("阅读指引"), selection: $value.guide) {
                ForEach(ReadingGuide.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            Slider(value: $value.guidePosition, in: 0.12...0.75) { Text(L("阅读线位置")) }
            Slider(value: $value.heightRatio, in: 0.25...0.85) { Text(L("文字区高度")) }
            Slider(value: Binding(get: { value.leftMargin ?? value.margin }, set: { value.leftMargin = $0 }), in: 8...80) { Text(L("左边距")) }
            Slider(value: Binding(get: { value.rightMargin ?? value.margin }, set: { value.rightMargin = $0 }), in: 8...80) { Text(L("右边距")) }
        }
    }
}

struct ReadingGuideOverlay: View {
    var settings: PromptSettings
    var body: some View {
        GeometryReader { proxy in
            let y = proxy.size.height * settings.readingPosition(mirrored: settings.mirrorVertical)
            switch settings.guide {
            case .line:
                Rectangle().fill(Design.amber.opacity(0.8)).frame(height: 1).padding(.horizontal, 12).offset(y: y)
            case .arrows:
                HStack {
                    Image(systemName: "arrowtriangle.right.fill")
                    Spacer()
                    Image(systemName: "arrowtriangle.left.fill")
                }.font(.caption2).foregroundStyle(Design.amber).padding(.horizontal, 4).offset(y: y)
            case .band:
                RoundedRectangle(cornerRadius: 4).fill(Design.amber.opacity(0.15))
                    .frame(height: settings.fontSize + settings.lineSpacing).offset(y: y)
            case .none: EmptyView()
            }
        }.allowsHitTesting(false).accessibilityHidden(true)
    }
}
