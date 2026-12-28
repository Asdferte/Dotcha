import XCTest
@testable import DotGlasses

@MainActor
final class CameraTests: XCTestCase {
    private func heldCamera(duration: Duration = .seconds(60), owner: UUID = UUID()) throws -> CameraModel {
        let model = CameraModel()
        model.useDemo(true)
        model.mode = .full
        model.glassesID = "a"
        model.backgrounded = true
        let data = try XCTUnwrap(CameraModel.example().jpegData(compressionQuality: 0.8))
        model.holdDuration = duration
        model.takeDotPhoto(allowBackground: true, glasses: "a", captureMode: .preview, keepFor: owner) {
            if case .failure(let error) = $0 { XCTFail(error.message) }
        }
        model.receive(data, model.generation)
        XCTAssertEqual(model.phase, .holding)
        XCTAssertTrue(model.mayUseCamera)
        XCTAssertFalse(model.canShoot)
        XCTAssertNil(model.preview)
        XCTAssertNil(model.latest)
        return model
    }

    func testIdlePreviewClosesWithoutAnotherPhoto() async throws {
        let model = try heldCamera(duration: .milliseconds(80))
        model.capture()
        XCTAssertEqual(model.phase, .holding)
        try await Task.sleep(for: .milliseconds(220))
        XCTAssertNil(model.holdUntil)
        XCTAssertFalse(model.active)
        XCTAssertFalse(model.mayUseCamera)
        XCTAssertEqual(model.mode, .full)
        XCTAssertEqual(model.measurements.count, 1)
    }

    func testCloseDuringReusedShotFinishesOnlyThatPhoto() throws {
        let owner = UUID()
        let model = try heldCamera(owner: owner)
        let data = try XCTUnwrap(CameraModel.example().jpegData(compressionQuality: 0.8))
        let token = model.generation
        var shots = [Shot]()
        model.takeDotPhoto(allowBackground: true, glasses: "a", captureMode: .preview, keepFor: owner) {
            if case .success(let shot) = $0 { shots.append(shot) }
        }
        XCTAssertNil(model.holdUntil)
        XCTAssertEqual(model.phase, .shooting)
        model.releasePreview()
        model.receive(data, token)
        model.receive(data, token)
        XCTAssertEqual(shots.count, 1)
        XCTAssertTrue(try XCTUnwrap(shots.first).reusedConnection)
        XCTAssertFalse(model.active)
        XCTAssertNil(model.holdUntil)
        XCTAssertEqual(model.mode, .full)
    }

    func testHeldCameraRejectsAnotherOwnerAndReleasesOnRemoval() throws {
        let model = try heldCamera()
        var rejected = false
        model.takeDotPhoto(allowBackground: true, glasses: "a", captureMode: .preview, keepFor: UUID()) {
            if case .failure = $0 { rejected = true }
        }
        XCTAssertTrue(rejected)
        XCTAssertFalse(model.active)
        XCTAssertEqual(model.measurements.count, 1)
        let other = try heldCamera()
        other.updateGlasses(battery: 75, linked: true, wear: .doffed, hinge: .unknown)
        XCTAssertFalse(other.active)
        XCTAssertNil(other.holdUntil)
    }

    func testTurningOffRetentionClosesPreviewAndPreventsReopening() throws {
        let defaults = UserDefaults.standard
        let keys = ["handsFreeQuickCapture", "handsFreeKeepCameraOpen"]
        let saved = keys.map { defaults.object(forKey: $0) }
        defer { for (key, value) in zip(keys, saved) { defaults.set(value, forKey: key) } }
        for key in keys { defaults.removeObject(forKey: key) }
        let metrics = SessionMetrics()
        XCTAssertFalse(metrics.keepCameraOpen)
        metrics.quickCapture = true
        metrics.keepCameraOpen = true
        XCTAssertTrue(SessionMetrics().keepCameraOpen)
        let model = try heldCamera()
        metrics.camera = model
        metrics.quickCapture = false
        XCTAssertFalse(metrics.keepCameraOpen)
        XCTAssertFalse(model.active)
        XCTAssertFalse(SessionMetrics().keepCameraOpen)
    }

    private func connected() -> CameraModel {
        let model = CameraModel()
        model.useDemo(true)
        model.start()
        model.respondToPairing(confirm: true)
        return model
    }

    func testNoPhotoBeforeConfirmationAndCancel() {
        let model = CameraModel()
        model.useDemo(true)
        model.start()
        XCTAssertNotNil(model.code)
        model.capture()
        XCTAssertFalse(model.canShoot)
        model.stop()
        model.respondToPairing(confirm: true)
        XCTAssertNil(model.code)
        XCTAssertFalse(model.active)
        XCTAssertNil(model.latest)
        XCTAssertEqual(model.pairing.stage, .stopped)
        XCTAssertEqual(model.pairing.choice, .none)
    }

    func testHotspotFallbackDoesNotShoot() {
        let model = CameraModel()
        model.useDemo(true)
        model.start()
        model.respondToPairing(confirm: false)
        XCTAssertTrue(model.canShoot)
        XCTAssertEqual(model.connectionSummary, "모의 핫스팟 선택")
        XCTAssertEqual(model.pairing.choice, .hotspot)
        XCTAssertEqual(model.pairing.stage, .cancelled)
        XCTAssertNil(model.latest)
        XCTAssertTrue(model.measurements.isEmpty)
    }

    func testChoiceAndPairingArePreservedPerPhotoAndResetOnReconnect() throws {
        let model = connected()
        XCTAssertEqual(model.connectionSummary, "모의 페어링 완료")
        model.capture()
        model.receive(try XCTUnwrap(model.preview?.jpegData(compressionQuality: 0.8)), model.generation)
        model.reviewing = false
        model.stop()
        model.start()
        XCTAssertEqual(model.pairing.choice, .none)
        model.respondToPairing(confirm: false)
        model.capture()
        model.receive(try XCTUnwrap(model.preview?.jpegData(compressionQuality: 0.8)), model.generation)
        model.stop()
        XCTAssertEqual(model.measurements.map(\.pairing.choice), [.hotspot, .aware])
        XCTAssertEqual(model.measurements.map(\.pairing.stage), [.cancelled, .paired])
        model.useDemo(true)
        XCTAssertEqual(model.pairing, CameraPairing())
        XCTAssertTrue(model.measurements.isEmpty)
    }

    func testCancelledAwareAttemptDoesNotImplyHotspotSelection() {
        let model = CameraModel()
        model.phase = .starting
        model.glassesID = "local"
        model.code = "demo"
        model.pairing = CameraPairing(stage: .prompt)
        model.pairing.choose(aware: true)
        model.finishPairing(.cancelled("local"))
        XCTAssertEqual(model.pairing.choice, .aware)
        XCTAssertEqual(model.connectionSummary, "Aware 페어링 취소")
        XCTAssertNil(model.code)
        model.markReady()
        XCTAssertEqual(model.pairing.stage, .cancelled)
        model.stop()
        model.finishPairing(.succeeded("local"))
        XCTAssertEqual(model.pairing.stage, .cancelled)
        model.phase = .starting
        model.pairing = CameraPairing(stage: .waiting)
        model.finishPairing(.cancelled("local"))
        XCTAssertEqual(model.pairing.stage, .waiting)
        model.stop()
    }

    func testReadyFrameAndOtherDeviceResultCannotDismissPendingCode() throws {
        let model = CameraModel()
        model.phase = .starting
        model.glassesID = "local"
        model.code = "demo"
        model.pairing = CameraPairing(stage: .prompt)
        model.armTimeout(90, "timeout")
        let deadline = try XCTUnwrap(model.timeout)
        defer { model.stop() }
        model.markReady()
        model.finishPairing(.succeeded("other"))
        XCTAssertFalse(deadline.isCancelled)
        XCTAssertNotNil(model.code)
        XCTAssertFalse(model.canShoot)
        model.pairing.choose(aware: true)
        model.finishPairing(.succeeded("local"))
        XCTAssertTrue(deadline.isCancelled)
        XCTAssertNil(model.code)
        XCTAssertTrue(model.canShoot)
        XCTAssertEqual(model.connectionSummary, "Aware 페어링 완료")
    }

    func testReadyWithoutPromptDoesNotInferAPairedConnection() {
        let model = CameraModel()
        model.phase = .starting
        model.pairing = CameraPairing(stage: .waiting)
        model.markReady()
        XCTAssertEqual(model.pairing.stage, .noRequest)
        XCTAssertEqual(model.pairing.choice, .none)
        XCTAssertEqual(model.connectionSummary, "새 페어링 요청 없음")
    }

    func testFullDemoDoesNotShowAPreviewBeforeCapture() throws {
        let model = CameraModel()
        model.useDemo(true)
        model.mode = .full
        model.start()
        model.respondToPairing(confirm: true)
        XCTAssertTrue(model.canShoot)
        XCTAssertNil(model.preview)
        XCTAssertNil(model.latest)
        model.capture()
        model.receive(try XCTUnwrap(CameraModel.example().jpegData(compressionQuality: 0.9)), model.generation)
        XCTAssertTrue(model.reviewing)
        XCTAssertEqual(model.latest?.simulated, true)
        XCTAssertNil(model.preview)
        model.stop()
    }

    func testDuplicateAndStaleCallbacks() throws {
        let model = connected()
        let old = model.generation
        let data = try XCTUnwrap(model.preview?.jpegData(compressionQuality: 0.9))
        model.capture()
        model.stop()
        model.start()
        model.respondToPairing(confirm: true)
        model.capture()
        model.capture()
        model.receive(data, old)
        XCTAssertNil(model.latest)
        model.receive(data, model.generation)
        model.receive(data, model.generation)
        XCTAssertEqual(model.measurements.count, 1)
        XCTAssertEqual(model.latest?.data, data)
        XCTAssertTrue(model.reviewing)
        XCTAssertFalse(model.canShoot)
        model.stop()
    }

    func testMalformedDataAndRetry() {
        let model = connected()
        model.capture()
        model.receive(Data([0,1]), model.generation)
        XCTAssertFalse(model.active)
        XCTAssertNotNil(model.issue)
        XCTAssertNil(model.latest)
        XCTAssertEqual(model.measurements.count, 1)
        XCTAssertNil(model.measurements.first?.time)
        model.start()
        XCTAssertNil(model.issue)
        XCTAssertNotNil(model.code)
        model.stop()
    }

    func testTimeoutClosesSession() async throws {
        let model = connected()
        model.capture()
        model.armTimeout(0, "timeout")
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(model.issue, "timeout")
        XCTAssertFalse(model.active)
        XCTAssertNil(model.latest)
    }

    func testPermissionFailureAndDisconnect() {
        let model = CameraModel()
        model.useDemo(true)
        model.start()
        model.fail("권한 거부")
        XCTAssertNil(model.code)
        model.start()
        model.respondToPairing(confirm: true)
        XCTAssertTrue(model.canShoot)
        model.fail("연결 끊김")
        XCTAssertNil(model.preview)
        XCTAssertFalse(model.canShoot)
    }
}

#if targetEnvironment(simulator)
import MWDATCore
import MWDATMockDevice

extension CameraTests {
    func testDATPhotoFromMockGlasses() async throws {
        let model = CameraModel()
        model.configure()
        XCTAssertTrue(model.configured)
        let kit = MockDeviceKit.shared
        kit.enable()
        let glasses = try kit.pairGlasses(model: .rayBanMeta)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("fixture.jpg")
        let jpeg = try XCTUnwrap(CameraModel.example().jpegData(compressionQuality: 0.94))
        try jpeg.write(to: file)
        defer {
            model.stop()
            model.observers.forEach { $0.cancel() }
            try? FileManager.default.removeItem(at: file)
        }
        glasses.services.cameraCapture.setCapturedPhoto(fileURL: file)
        let bars = try XCTUnwrap(Bundle(for: CameraTests.self).url(forResource: "ColorBars", withExtension: "mp4"))
        glasses.services.camera.setCameraFeed(fileURL: bars)
        glasses.services.camera.setCapturedImage(fileURL: file)
        glasses.powerOn()
        glasses.unfold()
        glasses.don()
        for _ in 0..<100 {
            if model.registered, let id = model.glassesID,
               Wearables.shared.deviceForIdentifier(id)?.linkState == .connected { break }
            try await Task.sleep(for: .milliseconds(100))
        }
        XCTAssertTrue(model.registered)
        XCTAssertNotNil(model.selector?.activeDevice)
        XCTAssertEqual(model.glassesID, model.selector?.activeDevice)
        for mode in [CaptureMode.preview, .full] {
            model.mode = mode
            model.start()
            for _ in 0..<150 {
                if model.canShoot || model.issue != nil { break }
                try await Task.sleep(for: .milliseconds(100))
            }
            XCTAssertTrue(model.canShoot, model.issue ?? model.message)
            if mode == .preview { XCTAssertNotNil(model.preview) }
            model.capture()
            for _ in 0..<100 {
                if model.latest != nil || model.issue != nil { break }
                try await Task.sleep(for: .milliseconds(100))
            }
            XCTAssertNotNil(model.latest, model.issue ?? model.message)
            XCTAssertTrue(model.reviewing)
            XCTAssertEqual(model.measurements.first?.mode, mode)
            let session = model.session
            model.stop()
            model.reviewing = false
            model.latest = nil
            for _ in 0..<50 {
                if session?.state == .stopped { break }
                try await Task.sleep(for: .milliseconds(100))
            }
        }
        XCTAssertEqual(model.measurements.count, 2)
        // M6 must use the selected glasses, even when a new camera session starts in the background.
        model.backgrounded = true
        if let id = model.glassesID {
            for mode in [CaptureMode.full, .preview, .preview, .full] {
                let original = model.mode
                let count = model.measurements.count
                var outcome: Result<Shot, VoiceFailure>?
                model.takeDotPhoto(allowBackground: true, glasses: id, captureMode: mode) {
                    XCTAssertNil(outcome)
                    outcome = $0
                }
                XCTAssertEqual(model.mode, mode)
                XCTAssertFalse(model.matchesRequestedGlasses("different-identifier"))
                XCTAssertFalse(model.matchesRequestedGlasses(nil))
                for _ in 0..<200 {
                    if outcome != nil { break }
                    try await Task.sleep(for: .milliseconds(100))
                }
                switch outcome {
                case .success(let shot): XCTAssertFalse(shot.data.isEmpty)
                case .failure(let error): XCTFail(error.message)
                case nil: XCTFail("Timed out waiting for the selected glasses")
                }
                XCTAssertEqual(model.measurements.count, count + 1)
                XCTAssertEqual(model.measurements.first?.mode, mode)
                XCTAssertEqual(model.mode, original)
                XCTAssertNil(model.latest)
                XCTAssertNil(model.preview)
                XCTAssertNil(model.requestedGlassesID)
                XCTAssertFalse(model.mayUseCamera)
                try await model.waitForCameraRelease()
                XCTAssertFalse(model.active)
            }
            try await checkHeldHandsFree(model)
        } else { XCTFail("Missing selected glasses") }
        await kit.disable()
    }

    private func checkHeldHandsFree(_ model: CameraModel) async throws {
        let defaults = UserDefaults.standard
        let keys = ["handsFreeQuickCapture", "handsFreeKeepCameraOpen"]
        let saved = keys.map { defaults.object(forKey: $0) }
        let listener = FakeListener()
        let room = FakeRoom()
        let visual = VisualQuestion(continuous: listener)
        defer {
            visual.end()
            for (key, value) in zip(keys, saved) { defaults.set(value, forKey: key) }
        }
        visual.metrics.quickCapture = true
        visual.metrics.keepCameraOpen = true
        model.backgrounded = false
        visual.begin(PersonalDot(workspace: "workspace", id: "dot", thread: "thread", name: "Dot"), on: room)
        visual.startHandsFree(model, bluetooth: true, muted: false)
        model.backgrounded = true
        XCTAssertFalse(model.active)
        var firstSession: UUID?
        var previousDeadline: ContinuousClock.Instant?
        for count in 1...2 {
            let command = try XCTUnwrap(listener.callback)
            command(.success("안경으로 확인해줘"))
            command(.success("안경으로 확인해줘"))
            for _ in 0..<240 {
                if !visual.handsFree || (visual.sentCount == count && visual.armed) { break }
                try await Task.sleep(for: .milliseconds(100))
            }
            XCTAssertEqual(visual.sentCount, count, visual.status)
            XCTAssertEqual(room.uploads.count, count)
            XCTAssertEqual(room.uploads, room.submissions)
            XCTAssertEqual(model.phase, .holding)
            XCTAssertNil(model.previewShotListener)
            XCTAssertNil(model.preview)
            XCTAssertNil(model.latest)
            let deadline = try XCTUnwrap(model.holdUntil)
            if let previousDeadline { XCTAssertGreaterThan(deadline, previousDeadline) }
            if let firstSession { XCTAssertEqual(model.generation, firstSession) }
            firstSession = model.generation
            previousDeadline = deadline
            let row = try XCTUnwrap(visual.metrics.photos.first)
            XCTAssertEqual(row.reusedConnection, count == 2)
            XCTAssertTrue(row.heldOpen)
        }
        let size = visual.metrics.size
        XCTAssertEqual(visual.metrics.photos(for: .preview, size: size).count, 1)
        XCTAssertEqual(visual.metrics.photos(for: .preview, size: size, reused: true).count, 1)
        visual.muted()
        XCTAssertFalse(visual.handsFree)
        XCTAssertFalse(model.active)
        XCTAssertNil(model.holdUntil)
        try await model.waitForCameraRelease()
    }
}
#endif

extension CameraTests {
    @MainActor func testDashboardBatteryNeverCarriesOverWhenDeviceIsLost() {
        let camera = CameraModel()
        camera.updateBattery(43, linked: true)
        XCTAssertEqual(camera.glassesBattery, 43)
        camera.updateBattery(55, linked: false)
        XCTAssertNil(camera.glassesBattery)
        camera.updateBattery(101, linked: true)
        XCTAssertNil(camera.glassesBattery)
        camera.updateBattery(0, linked: true)
        XCTAssertEqual(camera.glassesBattery, 0)
        camera.clearDeviceListener()
        XCTAssertNil(camera.glassesLinked)
        XCTAssertNil(camera.glassesBattery)
    }
}
