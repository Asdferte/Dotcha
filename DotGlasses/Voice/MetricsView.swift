import SwiftUI

struct CallTimingLabel: View {
    let item: DotCall.Attempt

    var body: some View {
        let duration = item.latency.map { String(format: "%.2f초", $0) } ?? "미연결"
        let background = item.startedInBackground ? "배경 발신" : (item.background ? "배경 전환" : nil)
        ViewThatFits(in: .horizontal) {
            HStack {
                Text(item.source).fixedSize()
                if let background { Text(background).foregroundStyle(.secondary).fixedSize() }
                Spacer(minLength: 8)
                Text(duration).fixedSize()
            }
            VStack(alignment: .leading, spacing: 4) {
                TimingHeading(title: item.source, value: duration)
                if let background { Text(background).foregroundStyle(.secondary) }
            }
        }.monospacedDigit().frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct TimingHeading: View {
    let title: String
    let value: String
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        ViewThatFits(in: .horizontal) {
            if textSize < .accessibility4 {
                HStack {
                    Text(title).bold().fixedSize()
                    Spacer(minLength: 8)
                    Text(value).fixedSize()
                }
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(title).bold()
                Text(value)
            }
        }
    }
}

struct MetricsView: View {
    let call: DotCall
    @Bindable var metrics: SessionMetrics
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var textSize
    @State private var reset = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    PhotoSizePicker(selection: $metrics.size, segmented: true)
                } header: { Text("핸즈프리 사진") }
                footer: {
                    Text("다음 촬영부터 적용돼요. 절약은 전송 크기와 화질을 낮춰요. 작은 글씨에는 기본을 권장해요.")
                }
                photoSummary
                callSummary
                battery
                Section {
                    Button("측정 기록 초기화", role: .destructive) { reset = true }
                        .disabled(call.busy || metrics.mode != nil)
                } footer: {
                    Text("메모리에 사진 질문 50건, 통화 10건, 배터리 30구간까지 보관합니다. 통화와 리모컨 대기 종료 후 초기화할 수 있습니다.")
                }
            }
            .navigationTitle("속도와 배터리")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("완료") { dismiss() } }
            .confirmationDialog("사진 질문 측정값, 최근 통화와 배터리 기록을 지울까요?", isPresented: $reset) {
                Button("기록 초기화", role: .destructive) {
                    guard !call.busy, metrics.mode == nil else { return }
                    metrics.clear()
                    call.clearHistory()
                }
            }
            .onAppear { metrics.refresh() }
        }.tint(.ink)
    }

    private func seconds(_ value: Double?) -> String {
        value.map { String(format: "%.2f초", $0) } ?? "미확인"
    }

    @ViewBuilder private func summary(_ name: String, _ values: [Double], inlineTitle: String? = nil) -> some View {
        if let result = SessionMetrics.summary(values) {
            ViewThatFits(in: .horizontal) {
                if !textSize.isAccessibilitySize {
                    HStack {
                        Text(inlineTitle ?? name).fixedSize()
                        Spacer(minLength: 8)
                        Text(seconds(result.median) + " / " + seconds(result.longest))
                            .foregroundStyle(.secondary).fixedSize()
                    }.accessibilityElement(children: .combine)
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text(name).fontWeight(.medium)
                    durationRow("중앙값", result.median)
                    durationRow("최장", result.longest)
                }
            }.monospacedDigit()
        }
    }

    private func durationRow(_ title: String, _ duration: Double) -> some View {
        HStack {
            Text(title).foregroundStyle(.secondary)
            Spacer(minLength: 6)
            Text(seconds(duration)).lineLimit(1).minimumScaleFactor(0.8)
        }.font(.footnote).accessibilityElement(children: .combine)
    }

    @ViewBuilder private var photoSummary: some View {
        let items = metrics.photos
        Section {
            if items.isEmpty {
                Text("핸즈프리에서 “안경으로 확인해 줘”라고 말해 보세요.").foregroundStyle(.secondary)
            } else {
                ForEach(SessionMetrics.Size.allCases, id: \.self) { size in
                    let group = items.filter { $0.size == size }
                    let accepted = group.compactMap(\.accepted)
                    if !group.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            let count = Text("접수 \(accepted.count) / \(group.count)")
                                .foregroundStyle(accepted.isEmpty ? Color.secondary : Color.signal)
                            ViewThatFits(in: .horizontal) {
                                HStack {
                                    Text(size.rawValue).bold().fixedSize()
                                    Spacer(minLength: 8)
                                    count.fixedSize()
                                }
                                VStack(alignment: .leading) { Text(size.rawValue).bold(); count }
                            }
                            .accessibilityElement(children: .combine)
                            .accessibilityAddTraits(.isHeader)
                            .accessibilityIdentifier("photoSummary\(size.pixels)")
                            summary("사진 수신", group.compactMap(\.arrival))
                            summary("메시지 접수", accepted)
                            summary("다음 음성 신호", group.compactMap(\.output))
                        }.font(.subheadline)
                    }
                }
                ForEach(items) { item in
                    DisclosureGroup {
                        LabeledContent("상태", value: item.result.rawValue + (item.accepted == nil ? " · " + item.step : ""))
                        LabeledContent("촬영 요청 → 수신", value: seconds(item.arrival))
                        if let shutter = item.shutterToPhone, let arrival = item.arrival {
                            VStack(alignment: .leading, spacing: 5) {
                                LabeledContent("카메라 준비 등", value: seconds(arrival - shutter))
                                LabeledContent("셔터 → 사진 데이터 수신", value: seconds(shutter))
                            }.frame(maxWidth: .infinity, alignment: .leading)
                            .font(.caption).foregroundStyle(.secondary).padding(.leading, 12)
                        }
                        if let ready = item.prepared, let arrival = item.arrival {
                            LabeledContent("JPEG 변환", value: seconds(ready - arrival))
                        }
                        if let bytes = item.bytes {
                            LabeledContent("전송 사진", value: ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file))
                        }
                        if let duration = item.preflightTime {
                            LabeledContent("촬영과 병행한 전송 준비", value: seconds(duration))
                            if let timing = item.preparation { webSteps(timing, transfer: nil) }
                        }
                        if let upload = item.uploaded, let ready = item.prepared {
                            let wait = max(0, (item.preflightTime ?? 0) - ready)
                            if wait > 0 { LabeledContent("전송 준비 추가 대기", value: seconds(wait)) }
                            LabeledContent("업로드", value: seconds(upload - ready - wait))
                            if let timing = item.upload { webSteps(timing, transfer: "파일 전송") }
                        }
                        if let accepted = item.accepted, let upload = item.uploaded {
                            LabeledContent("메시지 전송", value: seconds(accepted - upload))
                            if let timing = item.post { webSteps(timing, transfer: "메시지 등록") }
                            LabeledContent("요청 → 접수", value: seconds(accepted))
                            LabeledContent("요청 → 다음 음성 신호", value: seconds(item.output))
                            if item.output == nil, let audio = item.estimatedOutput {
                                LabeledContent("수신 음량 기준 추정", value: seconds(audio))
                            }
                        }
                    } label: {
                        ViewThatFits(in: .horizontal) {
                            HStack {
                                Text(item.time, format: .dateTime.hour().minute().second())
                                Text(item.size.rawValue)
                                if item.background { Text("배경").foregroundStyle(.secondary) }
                                Spacer()
                                Text(item.accepted == nil ? item.result.rawValue : seconds(item.accepted))
                            }.fixedSize(horizontal: true, vertical: false)
                            VStack(alignment: .leading) {
                                Text(item.time, format: .dateTime.hour().minute().second())
                                Text(item.size.rawValue + (item.background ? " · 배경" : ""))
                                Text(item.accepted == nil ? item.result.rawValue : seconds(item.accepted))
                            }
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    }.font(.subheadline).monospacedDigit().accessibilityIdentifier("photoTiming")
                }
            }
        } header: { Text(textSize.isAccessibilitySize ? "사진 질문" : "사진 질문 · 중앙값 / 최장") }
        footer: {
            Text("촬영 요청부터 잽니다. 하위 항목 중 동시에 진행한 시간은 겹칠 수 있습니다. 각 단계에 도달한 건만 시간에 포함합니다. 접수 후 30초 안에 온 첫 음성 출력 신호는 다른 대화일 수 있습니다. 배경 표시는 실제 잠금 여부를 알려주지 않습니다.")
        }
    }

    private func webSteps(_ timing: WebTiming, transfer: String?) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            LabeledContent("계정 확인", value: seconds(timing.auth))
            if transfer != nil {
                LabeledContent(timing.parallel ? "대화방 확인 · 동시 진행" : "대화방 확인", value: seconds(timing.profile))
            }
            if let transfer { LabeledContent(transfer, value: seconds(timing.transfer)) }
        }.frame(maxWidth: .infinity, alignment: .leading)
        .font(.caption).foregroundStyle(.secondary).padding(.leading, 12)
    }

    private var callSummary: some View {
        Section {
            if call.busy {
                LabeledContent("현재 통화 연결", value: seconds(call.latency))
                LabeledContent("첫 음성 신호", value: seconds(call.firstOutput))
            }
            let connected = call.recent.compactMap(\.latency)
            LabeledContent("종료한 통화 중 연결", value: "\(connected.count) / \(call.recent.count)")
            summary("통화 연결", connected, inlineTitle: "연결 중앙값 / 최장")
            ForEach(call.recent) { item in
                DisclosureGroup {
                    LabeledContent("오디오 준비", value: seconds(item.audioReady))
                    LabeledContent("통화 연결", value: seconds(item.latency))
                    LabeledContent("첫 음성 신호", value: seconds(item.firstOutput))
                    if item.firstOutput == nil, let audio = item.estimatedAudio {
                        LabeledContent("수신 음량 기준 추정", value: seconds(audio))
                    }
                    LabeledContent("일시 단절 복구", value: "\(item.recoveries)회")
                } label: {
                    CallTimingLabel(item: item)
                }
            }.font(.subheadline).accessibilityIdentifier("callTiming")
        } header: { Text("발신 요청부터 걸린 시간") }
        footer: { Text("통화 채널이 출력 시작 신호를 보내지 않으면 미확인으로 표시합니다. 수신 음량이 커진 시점은 추정치로 따로 표시합니다. 실제 안경에서 들린 시점이나 답변 내용은 알 수 없습니다.") }
    }

    private func batteryLabel(_ title: String, from start: SessionMetrics.Level?,
                              to end: SessionMetrics.Level?, charge: SessionMetrics.Charge) -> some View {
        LabeledContent(title) {
            if let start, let end {
                let levels = "\(start.percent)% → \(end.percent)%"
                let delta = end.percent - start.percent
                let status: String = switch charge {
                case .detected: "충전 감지"
                case .unknown: "충전 미확인"
                case .unplugged: String(format: "%+d%%p", delta)
                }
                let spoken = charge != .unplugged ? status : (delta == 0 ? "변화 없음" :
                    "\(abs(delta))퍼센트포인트 " + (delta < 0 ? "감소" : "증가"))
                ViewThatFits(in: .horizontal) {
                    Text(levels + " · " + status).fixedSize()
                    VStack(alignment: textSize.isAccessibilitySize ? .leading : .trailing, spacing: 3) {
                        ViewThatFits(in: .horizontal) {
                            Text(levels).fixedSize()
                            VStack(alignment: .leading) {
                                Text("시작 \(start.percent)%")
                                Text("종료 \(end.percent)%")
                            }
                        }
                        Text(status)
                    }
                }.accessibilityElement(children: .ignore)
                    .accessibilityLabel("시작 \(start.percent)%, 종료 \(end.percent)%, \(spoken)")
            } else { Text("미확인") }
        }
    }

    private func row(_ item: SessionMetrics.Segment) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            TimingHeading(title: item.mode.rawValue,
                          value: Duration.seconds(item.seconds).formatted(.time(pattern: .hourMinuteSecond)))
            batteryLabel("iPhone", from: item.phoneStart, to: item.phoneEnd, charge: item.phoneCharge)
            batteryLabel("안경", from: item.glassesStart, to: item.glassesEnd, charge: item.glassesCharge)
        }.font(.subheadline).monospacedDigit()
    }

    private var battery: some View {
        Section {
            if let item = metrics.current {
                Button("현재 구간 새로고침", systemImage: "arrow.clockwise") { metrics.refresh() }
                row(item)
            }
            if metrics.segments.isEmpty && metrics.current == nil {
                Text("리모컨 대기나 통화를 시작하면 잔량을 측정합니다.").foregroundStyle(.secondary)
            }
            ForEach(metrics.segments) { row($0) }
        } header: { Text("배터리 · 구간 시작과 종료") }
        footer: { Text("모드가 바뀔 때와 이 화면을 열거나 새로고침할 때만 읽어요. 충전을 감지했거나 충전 여부를 알 수 없으면 잔량 차이를 표시하지 않아요. 다른 앱 사용량도 포함돼요.") }
    }
}
