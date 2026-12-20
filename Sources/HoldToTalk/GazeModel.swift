import CoreML
import Vision

/// Estimates where a face is looking, in degrees.
/// Model: MobileOne S0 trained on Gaze360 (github.com/yakhyo/gaze-estimation,
/// MIT), converted to Core ML by scripts/convert-gaze-model.py. It runs on the
/// Neural Engine, which costs the CPU about 2 ms a frame instead of about 34.
final class GazeModel {
    private let model: VNCoreMLModel

    init?() {
        let configuration = MLModelConfiguration()
        configuration.computeUnits = .cpuAndNeuralEngine
        guard let url = Bundle.main.url(forResource: "Gaze", withExtension: "mlmodelc"),
            let model = try? VNCoreMLModel(for: MLModel(contentsOf: url, configuration: configuration))
        else { return nil }
        self.model = model
    }

    /// `face` is Vision's normalized bounding box. Returns left-right and
    /// up-down angles; up-down is negative when looking down.
    func estimate(_ handler: VNImageRequestHandler, face: CGRect) -> (yaw: Double, pitch: Double)? {
        let request = VNCoreMLRequest(model: model)
        request.imageCropAndScaleOption = .scaleFill
        request.regionOfInterest = face.intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
        guard (try? handler.perform([request])) != nil,
            let results = request.results as? [VNCoreMLFeatureValueObservation],
            let yaw = results.first(where: { $0.featureName == "yaw" })?.featureValue.multiArrayValue?[0],
            let pitch = results.first(where: { $0.featureName == "pitch" })?.featureValue.multiArrayValue?[0]
        else { return nil }
        return (yaw.doubleValue, pitch.doubleValue)
    }
}
