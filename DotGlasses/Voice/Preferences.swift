import SwiftUI

enum CueVolume: Int, CaseIterable {
    case soft, regular, clear
    var title: String {
        switch self { case .soft: "작게"; case .regular: "보통"; case .clear: "크게" }
    }
    var gain: Float {
        switch self { case .soft: 0.18; case .regular: 0.35; case .clear: 0.65 }
    }
    static var selected: Self {
        let saved = UserDefaults.standard.object(forKey: "cueVolume") as? Int
        return saved.flatMap(Self.init(rawValue:)) ?? .regular
    }
}

struct StandbyLengthPicker: View {
    @Bindable var remote: GlassesRemote
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        if textSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 4) {
                Text("대기 시간").font(.subheadline).foregroundStyle(.secondary)
                    .accessibilityAddTraits(.isHeader)
                ForEach(StandbyLength.allCases, id: \.self) { length in
                    let selected = length == remote.standbyLength
                    if length != StandbyLength.allCases.first { Divider() }
                    Button { remote.standbyLength = length } label: {
                        HStack {
                            Text("\(length.rawValue)분")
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
            Picker("대기 시간", selection: $remote.standbyLength) {
                ForEach(StandbyLength.allCases, id: \.self) { length in
                    Text("\(length.rawValue)분").tag(length)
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
                    Text("사진 전송").font(.subheadline).foregroundStyle(.secondary)
                        .accessibilityAddTraits(.isHeader)
                }
                ForEach(SessionMetrics.Size.allCases, id: \.self) { size in
                    if size != SessionMetrics.Size.allCases.first { Divider() }
                    option(size)
                }
            }
        } else {
            let picker = Picker("사진 전송", selection: $selection) {
                ForEach(SessionMetrics.Size.allCases, id: \.self) { size in
                    Text("\(size.rawValue) · \(size.pixels)px").tag(size)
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
                        HStack(spacing: 12) { Text(size.rawValue); pixels }.fixedSize()
                    }
                    VStack(alignment: .leading, spacing: 2) { Text(size.rawValue); pixels }
                }
                Spacer(minLength: 4)
                Image(systemName: "checkmark").font(.body.weight(.semibold))
                    .opacity(selected ? 1 : 0).accessibilityHidden(true)
            }
            .font(.body).padding(.vertical, 6)
            .frame(maxWidth: .infinity, minHeight: 48).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(size.rawValue), 긴 변 최대 \(size.pixels)픽셀")
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("photoSize\(size.pixels)")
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
                    Toggle("대기 안내음 작게", isOn: $quietStandby).tint(.green)
                } header: { Text("안경 리모컨") } footer: {
                    Text("다음 대기부터 적용됩니다. 안경 리모컨과 핸즈프리 자동 시작은 매번 직접 허용해야 합니다.")
                }
                Section {
                    PhotoSizePicker(selection: $metrics.size, segmented: false)
                    Picker("통화 중 안내음", selection: $volume) {
                        ForEach(CueVolume.allCases, id: \.rawValue) { v in Text(v.title).tag(v.rawValue) }
                    }
                    Toggle("간단한 사용 안내", isOn: $compactHints).tint(.green)
                } header: { Text("핸즈프리") } footer: {
                    Text("안내음 크기는 \(AppIdentity.name)에서 재생하는 소리에만 적용됩니다. 안경의 촬영 표시와 통화 음량은 그대로 유지됩니다.")
                }
                Section("안내음 구분") {
                    LabeledContent("리모컨 대기", value: "길게 한 번, 짧게 한 번")
                    LabeledContent("핸즈프리 준비", value: "짧게 세 번")
                    LabeledContent("촬영 확인 대기", value: "올라갔다 내려가는 소리")
                    LabeledContent("촬영 요청", value: "한 번")
                    LabeledContent("메시지 접수", value: "두 번")
                    LabeledContent("핸즈프리 중단", value: "낮고 긴 소리")
                }.font(.subheadline)
            }
            .navigationTitle("사용 설정")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("완료") { dismiss() } }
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
            Text(model.simulated ? "모의 안경" : [model.deviceName, status].compactMap { $0 }.joined(separator: " · "))
                .privacySensitive()
            if let battery = model.glassesBattery {
                Label("\(battery)%", systemImage: icon(battery)).monospacedDigit()
                    .foregroundStyle(battery <= 15 ? Color.orange : .ink)
                    .accessibilityLabel("안경 배터리 \(battery)퍼센트")
            }
        }.font(.subheadline).foregroundStyle(.secondary)
            .multilineTextAlignment(.center).accessibilityElement(children: .combine)
    }

    private var status: String {
        if !model.registered { return model.registering ? "등록 중" : "Meta AI 등록 필요" }
        if model.glassesLinked == true { return "연결됨" }
        return model.glassesLinked == false ? "안경 연결 대기" : "등록 완료 · 연결 확인 중"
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
