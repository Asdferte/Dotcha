import SwiftUI

enum CueVolume: Int, CaseIterable {
    case soft, regular, clear
    var title: String {
        switch self { case .soft: tr("작게"); case .regular: tr("보통"); case .clear: tr("크게") }
    }
    var gain: Float {
        switch self { case .soft: 0.18; case .regular: 0.35; case .clear: 0.65 }
    }
    static var selected: Self {
        let saved = UserDefaults.standard.object(forKey: "cueVolume") as? Int
        return saved.flatMap(Self.init(rawValue:)) ?? .regular
    }
}

extension StandbyLength {
    var title: String { self == .unlimited ? tr("상시 대기") : tr("%@분", rawValue) }
}

struct RemoteSwitch: View {
    let remote: GlassesRemote
    var showDuration = false
    var body: some View {
        Toggle(isOn: Binding(get: { remote.enabled }, set: remote.setEnabledByUser)) {
            Label {
                ViewThatFits(in: .horizontal) {
                    HStack { title }.fixedSize()
                    VStack(alignment: .leading) { title }
                }
            } icon: { Image(systemName: "eyeglasses") }
                .font(.headline).foregroundStyle(Color.ink)
        }.tint(.green)
    }

    @ViewBuilder private var title: some View {
        Text(tr("안경 리모컨"))
        if showDuration && remote.pendingReturn != nil {
            Text(tr("안경 연결 대기")).font(.subheadline).foregroundStyle(.secondary)
        } else if showDuration && remote.unlimitedStandby {
            Text(tr("상시 대기")).font(.subheadline).foregroundStyle(Color.signal)
        }
    }
}

struct StandbyLengthPicker: View {
    @Bindable var remote: GlassesRemote
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        if textSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 4) {
                Text(tr("대기 시간")).font(.subheadline).foregroundStyle(.secondary)
                    .accessibilityAddTraits(.isHeader)
                ForEach(StandbyLength.allCases, id: \.self) { length in
                    let selected = length == remote.standbyLength
                    if length != StandbyLength.allCases.first { Divider() }
                    Button { remote.standbyLength = length } label: {
                        HStack {
                            Text(length.title)
                            Spacer()
                            if selected {
                                Image(systemName: "checkmark").fontWeight(.semibold).accessibilityHidden(true)
                            }
                        }.font(.body).foregroundStyle(Color.ink)
                            .padding(.vertical, 6).frame(maxWidth: .infinity, minHeight: 48)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                    .accessibilityIdentifier("standbyMinutes\(length.rawValue)")
                }
            }
        } else {
            Picker(tr("대기 시간"), selection: $remote.standbyLength) {
                ForEach(StandbyLength.allCases, id: \.self) { length in
                    Text(length.title).tag(length)
                }
            }
        }
    }
}

struct PhotoSizePicker: View {
    @Binding var selection: SessionMetrics.Size
    let segmented: Bool
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        if textSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 4) {
                if !segmented {
                    Text(tr("사진 전송")).font(.subheadline).foregroundStyle(.secondary)
                        .accessibilityAddTraits(.isHeader)
                }
                ForEach(SessionMetrics.Size.allCases, id: \.self) { size in
                    if size != SessionMetrics.Size.allCases.first { Divider() }
                    option(size)
                }
            }
        } else {
            let picker = Picker(tr("사진 전송"), selection: $selection) {
                ForEach(SessionMetrics.Size.allCases, id: \.self) { size in
                    Text("\(tr(size.rawValue)) · \(size.pixels)px").tag(size)
                }
            }
            if segmented { picker.pickerStyle(.segmented) }
            else { picker }
        }
    }

    private func option(_ size: SessionMetrics.Size) -> some View {
        let selected = selection == size
        let pixels = Text("\(size.pixels)px").font(.subheadline).foregroundStyle(.secondary)
        return Button { selection = size } label: {
            HStack {
                ViewThatFits(in: .horizontal) {
                    if textSize < .accessibility3 {
                        HStack(spacing: 12) { Text(tr(size.rawValue)); pixels }.fixedSize()
                    }
                    VStack(alignment: .leading, spacing: 2) { Text(tr(size.rawValue)); pixels }
                }
                Spacer(minLength: 4)
                Image(systemName: "checkmark").font(.body.weight(.semibold))
                    .opacity(selected ? 1 : 0).accessibilityHidden(true)
            }
            .font(.body).padding(.vertical, 6)
            .frame(maxWidth: .infinity, minHeight: 48).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(tr("%@, 긴 변 최대 %@픽셀", tr(size.rawValue), size.pixels))
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("photoSize\(size.pixels)")
    }
}

private struct StandbyHistoryView: View {
    let log: StandbyLog

    var body: some View {
        List {
            Section {
                Text(tr("단축어 앱에서 Bluetooth로 안경에 연결될 때 ‘안경 리모컨 복구’를 즉시 실행하도록 설정하세요."))
                    .font(.subheadline)
            }
            Section {
                if log.entries.isEmpty {
                    Text(tr("아직 복구 기록이 없습니다.")).foregroundStyle(.secondary)
                }
                ForEach(log.entries) { entry in
                    VStack(alignment: .leading, spacing: 5) {
                        Text(entry.result.label).font(.headline)
                        Text(entry.source.label + (entry.background ? tr(" · 백그라운드") : ""))
                        Text(entry.date, format: .dateTime.month().day().hour().minute().second())
                            .monospacedDigit()
                    }.font(.subheadline).foregroundStyle(.secondary)
                }
            } header: { Text(tr("최근 20건")) }
            if !log.entries.isEmpty {
                Button(tr("기록 지우기"), role: .destructive) { log.clear() }
            }
        }.navigationTitle(tr("리모컨 복구 기록"))
    }
}

struct PreferencesView: View {
    let remote: GlassesRemote
    @Bindable var metrics: SessionMetrics
    @AppStorage("cueVolume") private var volume = CueVolume.regular.rawValue
    @AppStorage("quietStandby") private var quietStandby = false
    @AppStorage("compactHints") private var compactHints = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    StandbyLengthPicker(remote: remote)
                    if remote.standbyLength == .unlimited { StandbyNotice() }
                    Toggle(tr("대기 안내음 작게"), isOn: $quietStandby).tint(.green)
                    NavigationLink {
                        StandbyHistoryView(log: remote.recoveryLog)
                    } label: {
                        Label(tr("리모컨 복구 기록"), systemImage: "clock.arrow.circlepath")
                    }.accessibilityIdentifier("standbyHistory")
                } header: { Text(tr("안경 리모컨")) } footer: {
                    Text(tr("다음 대기부터 적용됩니다. 리모컨을 직접 끄면 재착용하거나 앱을 다시 열어도 꺼져 있습니다. 핸즈프리 자동 시작은 별도로 허용하세요."))
                }
                Section {
                    PhotoSizePicker(selection: $metrics.size, segmented: false)
                    Picker(tr("통화 중 안내음"), selection: $volume) {
                        ForEach(CueVolume.allCases, id: \.rawValue) { v in Text(v.title).tag(v.rawValue) }
                    }
                    Toggle(tr("간단한 사용 안내"), isOn: $compactHints).tint(.green)
                } header: { Text(tr("핸즈프리")) } footer: {
                    Text(tr("안내음 크기는 %@에서 재생하는 소리에만 적용됩니다. 안경의 촬영 표시와 통화 음량은 그대로 유지됩니다.", AppIdentity.name))
                }
                Section(tr("안내음 구분")) {
                    LabeledContent(tr("리모컨 대기"), value: tr("길게 한 번, 짧게 한 번"))
                    LabeledContent(tr("핸즈프리 준비"), value: tr("짧게 세 번"))
                    LabeledContent(tr("촬영 확인 대기"), value: tr("올라갔다 내려가는 소리"))
                    LabeledContent(tr("촬영 요청"), value: tr("한 번"))
                    LabeledContent(tr("메시지 접수"), value: tr("두 번"))
                    LabeledContent(tr("핸즈프리 중단"), value: tr("낮고 긴 소리"))
                }.font(.subheadline)
            }
            .navigationTitle(tr("사용 설정"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button(tr("완료")) { dismiss() } }
        }.tint(.ink)
    }
}

// A brand illustration, never a live microphone or camera indicator.
struct DotAvatar: View {
    @Environment(\.colorScheme) private var scheme
    let size: CGFloat

    var body: some View {
        Image("DotAvatar").resizable().interpolation(.high).scaledToFit()
            .frame(width: size, height: size)
            .shadow(color: .black.opacity(scheme == .light ? 0.10 : 0),
                    radius: size * 0.055, y: size * 0.035)
            .accessibilityHidden(true)
    }
}

struct GlassesStatus: View {
    let model: CameraModel

    var body: some View {
        HStack(spacing: 7) {
            Image(systemName: "eyeglasses").accessibilityHidden(true)
            Text(model.simulated ? tr("모의 안경") : [model.deviceName, status].compactMap { $0 }.joined(separator: " · "))
                .privacySensitive()
            if let battery = model.glassesBattery {
                Label("\(battery)%", systemImage: icon(battery)).monospacedDigit()
                    .foregroundStyle(battery <= 15 ? Color.orange : .ink)
                    .accessibilityLabel(tr("안경 배터리 %@퍼센트", battery))
            }
        }.font(.subheadline).foregroundStyle(.secondary)
            .multilineTextAlignment(.center).accessibilityElement(children: .combine)
    }

    private var status: String {
        if !model.registered { return model.registering ? tr("등록 중") : tr("Meta AI 등록 필요") }
        if model.glassesLinked == true { return tr("연결됨") }
        return model.glassesLinked == false ? tr("안경 연결 대기") : tr("등록 완료 · 연결 확인 중")
    }
    private func icon(_ battery: Int) -> String {
        switch battery {
        case 0...10: "battery.0percent"
        case 11...35: "battery.25percent"
        case 36...60: "battery.50percent"
        case 61...85: "battery.75percent"
        default: "battery.100percent"
        }
    }
}

struct StandbyNotice: View {
    var body: some View {
        Text(tr("시간 제한 없이 대기합니다. 음악 재생 중에는 두 번 탭이 곡을 넘길 수 있고 대기가 해제될 수 있습니다. 제어 센터의 다음 곡 버튼도 발신할 수 있습니다."))
            .font(.footnote).foregroundStyle(.secondary)
    }
}
