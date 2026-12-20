import AVFoundation
import Vision
import os

/// Tells whether the user faces the screen, from the built-in camera.
///
/// Ten times a second: Vision gives the head's left-right angle and where the
/// pupils sit in the eyes, which catch turning away and glancing aside. A gaze
/// model gives the up-down angle, which catches looking down at the keyboard.
/// Frames are never stored.
final class GazeMonitor: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable {
    /// Measured on one person: with these, screen and camera stayed open,
    /// keyboard, both sides and sideways glances stayed closed.
    private static let yawLimit = 6.0
    private static let pupilLimit = 0.1
    private static let downLimit = 10.0
    /// Two frames facing the screen to open, five away (0.5 s) to close.
    private static let framesToOpen = 2
    private static let framesAway = 5

    struct Pose: Codable {
        var yaw: Double
        var pupil: Double
        var pitch: Double
    }

    private let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "sh.saqoo.HoldToTalk.gaze", qos: .utility)
    private let log = Logger(subsystem: "sh.saqoo.HoldToTalk", category: "gaze")
    private let onChange: @Sendable (Bool) -> Void
    private let onCalibrated: @Sendable (Pose) -> Void

    // Used only on `queue`.
    private var lastFrame = 0.0
    private var center: Pose?
    private var calibration: [Pose]?
    private var awayCount = 0
    private var facingCount = 0
    private var model: GazeModel?
    private var isLooking = false

    init(
        center: Pose?, onChange: @escaping @Sendable (Bool) -> Void,
        onCalibrated: @escaping @Sendable (Pose) -> Void
    ) {
        self.center = center
        self.onChange = onChange
        self.onCalibrated = onCalibrated
        super.init()
    }

    /// Fails without camera permission or a camera.
    func start() async -> Bool {
        guard await AVCaptureDevice.requestAccess(for: .video),
            let camera = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .unspecified)
                ?? AVCaptureDevice.default(for: .video),
            let input = try? AVCaptureDeviceInput(device: camera)
        else { return false }
        return queue.sync {
            session.beginConfiguration()
            session.sessionPreset = .vga640x480
            guard session.canAddInput(input) else { return false }
            session.addInput(input)
            let output = AVCaptureVideoDataOutput()
            output.alwaysDiscardsLateVideoFrames = true
            output.setSampleBufferDelegate(self, queue: queue)
            session.addOutput(output)
            session.commitConfiguration()
            // Ten frames a second is all that is used; asking for more costs CPU in the camera driver.
            if (try? camera.lockForConfiguration()) != nil {
                let tenth = CMTime(value: 1, timescale: 10)
                if camera.activeFormat.videoSupportedFrameRateRanges.contains(where: { $0.minFrameDuration <= tenth && tenth <= $0.maxFrameDuration }) {
                    camera.activeVideoMinFrameDuration = tenth
                    camera.activeVideoMaxFrameDuration = tenth
                }
                camera.unlockForConfiguration()
            }
            if center == nil { calibration = [] }
            if model == nil { model = GazeModel() }
            guard model != nil else { return false }
            session.startRunning()
            log.info("camera: \(camera.localizedName, privacy: .public)")
            return true
        }
    }

    func stop() {
        queue.sync {
            session.stopRunning()
            setLooking(false)
        }
    }

    /// Takes the next two seconds as looking at the screen.
    func calibrate() {
        queue.async { self.calibration = [] }
    }

    func captureOutput(
        _ output: AVCaptureOutput, didOutput buffer: CMSampleBuffer, from connection: AVCaptureConnection
    ) {
        let time = CMSampleBufferGetPresentationTimeStamp(buffer).seconds
        guard time - lastFrame >= 0.095, let image = CMSampleBufferGetImageBuffer(buffer) else { return }
        lastFrame = time
        let pose = measure(image)

        if var samples = calibration {
            if let pose { samples.append(pose) }
            calibration = samples
            guard samples.count >= 20 else { return }
            let center = Pose(
                yaw: Self.median(samples.map(\.yaw)), pupil: Self.median(samples.map(\.pupil)),
                pitch: Self.median(samples.map(\.pitch)))
            self.center = center
            calibration = nil
            onCalibrated(center)
            log.info("gaze calibrated")
        }
        guard let center else { return }
        let facing =
            pose.map {
                abs($0.yaw - center.yaw) < Self.yawLimit && abs($0.pupil - center.pupil) < Self.pupilLimit
                    && $0.pitch - center.pitch > -Self.downLimit
            } ?? false
        if facing {
            awayCount = 0
            facingCount += 1
            if facingCount >= Self.framesToOpen { setLooking(true) }
        } else {
            facingCount = 0
            awayCount += 1
            if awayCount >= Self.framesAway { setLooking(false) }
        }
    }

    private func setLooking(_ looking: Bool) {
        guard looking != isLooking else { return }
        isLooking = looking
        onChange(looking)
    }

    /// The largest face's left-right angle in degrees, the pupils' horizontal
    /// place in the eyes (0 to 1), and the gaze's up-down angle in degrees.
    private func measure(_ image: CVPixelBuffer) -> Pose? {
        let handler = VNImageRequestHandler(cvPixelBuffer: image)
        let faces = VNDetectFaceRectanglesRequest()
        faces.revision = VNDetectFaceRectanglesRequestRevision3
        try? handler.perform([faces])
        guard let face = (faces.results ?? []).max(by: { $0.boundingBox.width < $1.boundingBox.width }),
            let radians = face.yaw?.doubleValue
        else { return nil }
        let yaw = radians * 180 / .pi
        // Turned well away: nothing else can change the answer, so skip the rest.
        if abs(yaw) > 30 { return Pose(yaw: yaw, pupil: .nan, pitch: .nan) }
        let landmarks = VNDetectFaceLandmarksRequest()
        landmarks.inputFaceObservations = [face]
        try? handler.perform([landmarks])
        let marks = landmarks.results?.first?.landmarks
        let pupils = [(marks?.leftEye, marks?.leftPupil), (marks?.rightEye, marks?.rightPupil)].compactMap {
            eye, pupil -> Double? in
            guard let points = eye?.normalizedPoints, let center = pupil?.normalizedPoints.first,
                let left = points.map(\.x).min(), let right = points.map(\.x).max(), right > left
            else { return nil }
            return (center.x - left) / (right - left)
        }
        guard !pupils.isEmpty else { return nil }
        guard let gaze = model?.estimate(handler, face: face.boundingBox) else { return nil }
        return Pose(yaw: yaw, pupil: pupils.reduce(0, +) / Double(pupils.count), pitch: gaze.pitch)
    }

    private static func median(_ values: [Double]) -> Double {
        values.sorted()[values.count / 2]
    }
}
