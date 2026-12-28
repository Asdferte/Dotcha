import AVFoundation
import Speech

enum KoreanCommand: Equatable {
    case capture, confirm, ignore

    static let primary = "안경으로 확인해 줘"
    private static let primaryWords = primary.filter { !$0.isWhitespace }

    static func unfinishedPrimary(_ text: String) -> Bool {
        guard let part = words(text), part.hasPrefix("안경"), part != primaryWords else { return false }
        return primaryWords.hasPrefix(part)
    }

    private static let cameraScopes = ["안경으로", "안경카메라로", "안경사진으로"]
    private static let currentView = ["지금내가보고있는", "지금보이는"]
    private static let visualSubjects = [
        "이거", "이게", "이건", "이것", "저거", "저게", "저건", "저것", "여기", "저기", "사진",
        "내앞에", "눈앞에", "앞에있는", "내가보는", "내가보고있는", "지금보고있는", "지금내앞에",
        "지금눈앞에", "지금이거", "지금이게", "지금여기", "뭐라고", "뭐라적", "뭐라쓰", "뭐라써",
        "지금내가뭘보고", "지금내가뭐보고", "나지금뭐보고", "나지금뭘보고", "내가들고있는", "손에든", "앞에뭐", "지금앞에",
        "메뉴판", "표지판", "간판", "안내문", "이글", "이문장", "이사진", "이물건", "이제품",
        "이표지판", "이메뉴", "이약", "이꽃", "이식물", "이건물", "이색", "이숫자", "유통기한", "소비기한"
    ]
    private static let actions = ["읽어", "찍어", "알려", "번역해", "설명해", "확인해",
                                  "분석해", "봐", "찾아", "해석해", "묘사해", "구분해", "보내"]
    private static let requests = [
        "줘", "줘요", "주세요", "주시겠어요", "주겠어", "주겠어요", "줄래", "줄래요",
        "줄수있어", "줄수있어요", "줄수있을까", "줄수있을까요", "주실래요", "주실수있나요"
    ]
    private static let questions = [
        "뭐야", "뭐지", "뭘까", "뭔데", "뭐예요", "뭐에요", "뭔가요", "뭡니까", "뭔지알겠어",
        "뭐라고써있어", "뭐라고쓰여있어", "뭐라고적혀있어", "뭐라써있어", "뭐라적혀있어",
        "뭐라고써있나요", "뭐라고적혀있나요", "뭐라고쓰여있나요",
        "뭐라고써있지", "뭐라고적혀있지", "뭐라고쓰여있지", "뭐라고써있어요", "뭐라고적혀있어요", "뭐라고쓰여있어요",
        "뭐보고있어", "뭘보고있어", "뭐가있어", "뭐가있지", "뭐가있나요", "어디에쓰는거야",
        "무슨색이야", "무슨색이지", "무슨색인가요", "어떤색이야", "무슨뜻이야", "무슨말이야",
        "뭐하는거야", "어디야", "얼마야", "몇개야", "몇개보여", "어떤거야",
        "언제까지야", "언제까지지", "언제까지예요", "언제까지인가요", "얼마예요"
    ]
    private static let clarifyEndings = [
        "보여줘", "볼래", "읽어볼래", "읽을수있어", "볼수있어", "보여", "보여요",
        "보이나요", "어때", "어때요", "번역좀", "읽어봐", "설명좀", "번역가능해"
    ]
    private static let excluded = [
        "지마", "지말", "말아", "말고", "말자", "마세요", "취소", "필요없", "안찍", "싫어",
        "하지않", "그만", "찍지", "보내지", "보내면안", "아니", "아냐", "없이", "않", "안보내", "안해",
        "안확인", "안읽", "안봐", "안알려", "안돼", "안되", "금지", "거절", "절대", "나중에", "다음에",
        "한꺼번에", "여러장", "두장", "세장", "네장", "몇장", "연속", "장씩", "그리고", "대신", "말하면",
        "라고", "라는", "라며", "했는데", "했다고", "예시", "예를들어", "따라해"
    ]

    // Keep sentence boundaries. Removing punctuation everywhere can join a command
    // to an unrelated conversation or a quotation.
    private static func words(_ text: String, name: String? = nil) -> String? {
        let edges = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ".!?。？！"))
        var phrase = text.trimmingCharacters(in: edges)
        if let name, !name.isEmpty {
            for address in [name + "야", name + "아", name] where phrase.hasPrefix(address) {
                let rest = phrase.dropFirst(address.count)
                if address != name || rest.first?.isWhitespace == true || rest.first == "," || rest.first == "，" {
                    phrase = String(rest.drop(while: { $0.isWhitespace || $0 == "," || $0 == "，" }))
                    break
                }
            }
        }
        var input = phrase.filter { !$0.isWhitespace }
        for scope in cameraScopes + ["응", "네", "그래"] where input.hasPrefix(scope + ",") || input.hasPrefix(scope + "，") {
            input.remove(at: input.index(input.startIndex, offsetBy: scope.count))
        }
        guard !input.isEmpty, input.count <= 48, input.allSatisfy({ $0.isLetter || $0.isNumber }) else { return nil }
        return input
    }

    static func turnsOffHandsFree(_ text: String, name: String? = nil) -> Bool {
        guard let input = words(text, name: name) else { return false }
        return ["핸즈프리", "핸즈프리모드", "핸드프리"].contains { prefix in
            ["꺼", "꺼줘", "꺼줘요", "꺼주세요", "끄기", "종료", "종료해줘", "중지", "그만"].contains {
                input == prefix + $0
            }
        }
    }

    static func confirmsPhoto(_ text: String, name: String? = nil) -> Bool {
        guard var input = words(text, name: name) else { return false }
        if let yes = ["응", "네", "그래"].first(where: input.hasPrefix) {
            input.removeFirst(yes.count)
        }
        return ["찍어", "찍어줘", "찍어줘요", "찍어주세요", "사진찍어줘", "한장찍어줘",
                "사진한장찍어줘", "사진보내줘", "촬영해줘", "찍어서보내줘"].contains(input)
    }

    static func classify(_ text: String, name: String? = nil, handsFree: Bool = false) -> Self {
        guard let input = words(text, name: name) else { return .ignore }
        let scope = cameraScopes.first(where: input.hasPrefix)
        let body = String(input.dropFirst(scope?.count ?? 0)).replacingOccurrences(of: "좀해", with: "해")
        // "뭐라고 쓰여 있어" is a visual question, unlike a quoted instruction.
        let checked = body.replacingOccurrences(of: "뭐라고", with: "뭐라")
        guard !cameraScopes.contains(where: body.contains),
              !excluded.contains(where: checked.contains),
              !body.contains(where: { $0.isNumber }) || !body.contains("장") else { return .ignore }
        let current = currentView.contains(where: body.hasPrefix)
        guard scope != nil || current || visualSubjects.contains(where: body.hasPrefix) else { return .ignore }

        let request = requests.first(where: body.hasSuffix)
        let action = request.flatMap { suffix in
            let stem = body.dropLast(suffix.count)
            return actions.first(where: stem.hasSuffix)
        }
        let question = questions.first(where: body.hasSuffix)
        let endingLength: Int
        if let action, let request {
            endingLength = action.count + request.count
        } else if let question {
            endingLength = question.count
        } else {
            return clarifyEndings.contains(where: body.hasSuffix) ? .confirm : .ignore
        }
        let subject = String(body.dropLast(endingLength))
        guard !["줘", "주세요", "줄래", "뭐야", "뭐지", "주겠어", "보여줘"].contains(where: subject.contains)
        else { return .ignore }
        if scope != nil || (current && !handsFree) { return .capture }
        return .confirm
    }
}

// The tap runs on a real-time queue. Speech accepts buffers from that queue.
private final class SpeechBufferSink: @unchecked Sendable {
    let request = SFSpeechAudioBufferRecognitionRequest()
    func tap() -> AVAudioNodeTapBlock {
        { [self] buffer, _ in request.append(buffer) }
    }
}

@MainActor protocol CommandListener: AnyObject {
    func listen(onReady: @escaping @MainActor () -> Void,
                _ callback: @escaping (Result<String, VoiceFailure>) -> Void)
    func stop()
}

@MainActor final class KoreanListener: CommandListener {
    private let handsFree: Bool
    private var silence: Task<Void, Never>?
    private var lastPartial: ContinuousClock.Instant?
    private var opened = ContinuousClock.now
    private var engine: AVAudioEngine?
    private var sink: SpeechBufferSink?
    private var recognizer: SFSpeechRecognizer?
    private var recognition: SFSpeechRecognitionTask?
    private var timer: Task<Void, Never>?
    private var current = UUID()
    private var completion: ((Result<String, VoiceFailure>) -> Void)?

    init(handsFree: Bool = false) { self.handsFree = handsFree }

    // A short command can arrive as a single final result after a long silence.
    // In that case the request's start time isn't the age of the utterance.
    static func isFresh(opened: ContinuousClock.Instant, lastPartial: ContinuousClock.Instant?,
                        received: ContinuousClock.Instant, now: ContinuousClock.Instant) -> Bool {
        received >= opened && received.duration(to: now) < .seconds(3)
            && opened.duration(to: now) < .seconds(49)
            && (lastPartial ?? received).duration(to: now) < .seconds(4)
    }

    func listen(onReady: @escaping @MainActor () -> Void,
                _ callback: @escaping (Result<String, VoiceFailure>) -> Void) {
        stop()
        let token = current
        completion = callback
        if SFSpeechRecognizer.authorizationStatus() == .authorized {
            begin(token, onReady: onReady)
            return
        }
        SFSpeechRecognizer.requestAuthorization { @Sendable [weak self] state in
            Task { @MainActor in
                guard let self, self.current == token else { return }
                guard state == .authorized else {
                    self.finish(.failure(VoiceFailure(tr("설정에서 음성 인식을 허용하거나 촬영 버튼을 이용하세요."))))
                    return
                }
                self.begin(token, onReady: onReady)
            }
        }
    }

    private func begin(_ token: UUID, onReady: @MainActor () -> Void) {
        guard let recognizer = SFSpeechRecognizer(locale: CommandLanguage.current.speechLocale),
              recognizer.supportsOnDeviceRecognition, recognizer.isAvailable else {
            finish(.failure(VoiceFailure(tr("이 기기에서 한국어 오프라인 인식을 사용할 수 없습니다. 촬영 버튼을 이용하세요."))))
            return
        }
        self.recognizer = recognizer
        let sink = SpeechBufferSink()
        self.sink = sink
        sink.request.requiresOnDeviceRecognition = true
        sink.request.shouldReportPartialResults = handsFree
        sink.request.contextualStrings = CommandLanguage.current.hints
        // CallKit and WebRTC retain ownership of AVAudioSession, including Bluetooth routing.
        let audio = AVAudioEngine()
        let node = audio.inputNode
        let format = node.outputFormat(forBus: 0)
        guard format.channelCount > 0, format.sampleRate > 0 else {
            finish(.failure(VoiceFailure(tr("통화 마이크를 함께 사용할 수 없습니다. 촬영 버튼을 이용하세요."))))
            return
        }
        self.engine = audio
        node.installTap(onBus: 0, bufferSize: 1024, format: nil, block: sink.tap())
        opened = .now
        recognition = recognizer.recognitionTask(with: sink.request) { @Sendable [weak self] result, error in
            let received = ContinuousClock.now
            let text = result?.isFinal == true ? result?.bestTranscription.formattedString : nil
            let partial = result?.isFinal == false ? result?.bestTranscription.formattedString : nil
            let failed = error != nil
            Task { @MainActor in
                guard let self, self.current == token else { return }
                if self.handsFree {
                    guard Self.isFresh(opened: self.opened, lastPartial: text == nil ? nil : self.lastPartial,
                                       received: received, now: .now) else {
                        self.finish(.success(""))
                        return
                    }
                    if failed {
                        // Long silent windows can end without a transcript. Avoid retry loops on fast failures.
                        if self.lastPartial == nil, self.opened.duration(to: .now) > .seconds(4) {
                            self.finish(.success(""))
                            return
                        }
                    } else if let text {
                        self.finish(.success(text))
                        return
                    } else if let partial {
                        self.waitForPause(token, received: received, partial: partial)
                        return
                    }
                }
                if let text, !failed { self.finish(.success(text)) }
                else if failed { self.finish(.failure(VoiceFailure(tr("음성 요청을 확인하지 못했어요. 촬영 버튼으로도 질문할 수 있습니다.")))) }
            }
        }
        do { try audio.start() }
        catch {
            finish(.failure(VoiceFailure(tr("통화 중 음성 인식이 제한됐습니다. 촬영 버튼을 이용하세요."))))
            return
        }
        onReady()
        let duration: Duration = handsFree ? .seconds(45) : .seconds(7)
        timer = Task { [weak self] in
            do { try await Task.sleep(for: duration) } catch { return }
            guard let self, current == token else { return }
            if handsFree, lastPartial == nil { finish(.success("")) }
            else if handsFree { return } // The pending pause task will finalize the utterance.
            else { finalize(token) }
        }
    }

    // Partial results only delimit an utterance. Never trigger a photo until Speech finalizes it.
    private func waitForPause(_ token: UUID, received: ContinuousClock.Instant, partial: String) {
        guard engine != nil else { return }
        lastPartial = received
        let pause: Duration = CommandLanguage.current.unfinishedPrimary(partial) ? .milliseconds(1650) : .milliseconds(950)
        silence?.cancel()
        silence = Task { [weak self] in
            do { try await Task.sleep(for: pause) } catch { return }
            guard let self, current == token else { return }
            finalize(token)
        }
    }

    private func finalize(_ token: UUID) {
        closeInput()
        timer?.cancel()
        timer = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(3)) } catch { return }
            guard let self, current == token else { return }
            finish(.failure(VoiceFailure(tr("음성 요청 시간이 지났어요."))))
        }
    }

    private func closeInput() {
        if let engine {
            engine.inputNode.removeTap(onBus: 0)
            engine.stop()
            self.engine = nil
            sink?.request.endAudio()
        }
    }

    private func finish(_ result: Result<String, VoiceFailure>) {
        let callback = completion
        stop()
        callback?(result)
    }

    func stop() {
        current = UUID()
        timer?.cancel()
        timer = nil
        silence?.cancel()
        silence = nil
        lastPartial = nil
        completion = nil
        closeInput()
        recognition?.cancel()
        recognition = nil
        recognizer = nil
        sink = nil
    }
}
