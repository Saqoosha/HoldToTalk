import Foundation

/// Turns a stretch of speech into a vector that is similar for the same speaker.
/// Not thread safe; `VoiceFilter` uses it on its own queue.
final class SpeakerModel {
    private let extractor: OpaquePointer
    private let dimension: Int

    init?(path: String) {
        let created = path.withCString { model in
            "cpu".withCString { provider in
                var config = SherpaOnnxSpeakerEmbeddingExtractorConfig()
                config.model = model
                config.num_threads = 1
                config.provider = provider
                return SherpaOnnxCreateSpeakerEmbeddingExtractor(&config)
            }
        }
        guard let created else { return nil }
        extractor = created
        dimension = Int(SherpaOnnxSpeakerEmbeddingExtractorDim(created))
    }

    deinit { SherpaOnnxDestroySpeakerEmbeddingExtractor(extractor) }

    /// Unit-length embedding. The library resamples to what the model expects.
    func embed(_ samples: [Float], sampleRate: Double) -> [Float]? {
        guard let stream = SherpaOnnxSpeakerEmbeddingExtractorCreateStream(extractor) else { return nil }
        defer { SherpaOnnxDestroyOnlineStream(stream) }
        SherpaOnnxOnlineStreamAcceptWaveform(stream, Int32(sampleRate), samples, Int32(samples.count))
        SherpaOnnxOnlineStreamInputFinished(stream)
        guard SherpaOnnxSpeakerEmbeddingExtractorIsReady(extractor, stream) == 1,
            let result = SherpaOnnxSpeakerEmbeddingExtractorComputeEmbedding(extractor, stream)
        else { return nil }
        defer { SherpaOnnxSpeakerEmbeddingExtractorDestroyEmbedding(result) }
        return normalized(Array(UnsafeBufferPointer(start: result, count: dimension)))
    }
}

func dot(_ a: [Float], _ b: [Float]) -> Float {
    zip(a, b).reduce(0) { $0 + $1.0 * $1.1 }
}

func normalized(_ v: [Float]) -> [Float] {
    let length = dot(v, v).squareRoot()
    return length > 0 ? v.map { $0 / length } : v
}
