import Network
import SwiftUI

@MainActor @Observable
final class NetworkStatus {
    var label = "확인 중"
    private let monitor = NWPathMonitor()
    init() {
        monitor.pathUpdateHandler = { [weak self] path in
            let label = path.status != .satisfied ? "경로 없음" :
                path.usesInterfaceType(.wifi) ? "Wi-Fi" : path.usesInterfaceType(.cellular) ? "셀룰러" : "기타"
            Task { @MainActor in self?.label = label }
        }
        monitor.start(queue: DispatchQueue(label: "DotGlasses.path"))
    }
    deinit { monitor.cancel() }
}

struct Diagnostics: View {
    let model: CameraModel
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            List {
                Section {
                    LabeledContent("안경", value: model.deviceName ?? "검색 중")
                    LabeledContent("등록", value: model.registered ? "완료" : "필요")
                    LabeledContent("카메라 권한", value: model.cameraPermission)
                }
                Section {
                    LabeledContent("사용자 선택", value: model.pairing.choice.rawValue)
                    LabeledContent("Aware 페어링", value: model.pairing.stage.rawValue)
                    LabeledContent("사진 전송 경로", value: model.simulated ? "모의 기기" : "미확인")
                } header: {
                    if model.simulated {
                        Text(model.active ? "이번 모의 연결" : "최근 모의 연결")
                    } else {
                        Text(model.active ? "이번 연결" : "최근 연결")
                    }
                } footer: {
                    if model.pairing.choice == .hotspot {
                        Text("핫스팟을 선택하면 Aware 페어링 취소를 요청합니다. 앱에서는 사진별 전송 경로를 확인할 수 없습니다.")
                            .accessibilityIdentifier("hotspotPairingHint")
                    } else {
                        Text("페어링이 완료돼도 앱에서는 사진별 전송 경로를 확인할 수 없습니다.")
                    }
                }
                Section {
                    LabeledContent("앱 기본 설정", value: model.policy)
                    LabeledContent("Aware 지원", value: model.supportsAware ? "지원" : "미지원")
                    LabeledContent("기본 네트워크", value: model.network.label)
                } header: {
                    Text("iPhone")
                } footer: {
                    Text("기본 네트워크는 인터넷 접속을 보장하지 않습니다.")
                }
                #if DEBUG
                Section {
                    Toggle("모의 기기 사용", isOn: Binding(get: { model.simulated }, set: { model.useDemo($0) }))
                        .tint(.green).disabled(model.active || model.registering)
                } footer: { Text("연결을 중단하고 전환하세요. 최근 사진과 측정 기록이 초기화됩니다.") }
                #endif
                Section {
                    if model.measurements.isEmpty { Text("아직 촬영 기록이 없습니다.").foregroundStyle(.secondary) }
                    else {
                        let results = model.measurements.compactMap(\.time).sorted()
                        LabeledContent("성공 / 전체", value: "\(results.count) / \(model.measurements.count)")
                        if let maximum = results.last {
                            let mid = (results[results.count / 2] + results[(results.count - 1) / 2]) / 2
                            LabeledContent("중앙값 / 최장",value: String(format: "%.2f초 / %.2f초",mid,maximum))
                        }
                        ForEach(model.measurements) { item in
                            VStack(alignment:.leading,spacing:5) {
                                LabeledContent(item.mode.rawValue, value:item.time.map { String(format:"%.2f초",$0) } ?? "실패")
                                Group {
                                    Text(item.pairing.measurementLabel)
                                    Text("기본망 \(item.network) · \(item.bytes) B")
                                }.font(.caption).foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        Button("측정 기록 초기화",role:.destructive) { model.measurements.removeAll() }
                    }
                } header: { Text(model.simulated ? "모의 촬영 기록" : "촬영 요청부터 iPhone 수신까지") }
                footer: { Text("사진은 직접 저장할 때만 보관함에 추가됩니다. 앱은 최근 사진 한 장과 최대 100회 측정 결과를 메모리에만 보관합니다.") }
            }
            .navigationTitle("연결 진단")
            .toolbar { Button("완료") { dismiss() } }
        }.tint(.ink)
    }
}
