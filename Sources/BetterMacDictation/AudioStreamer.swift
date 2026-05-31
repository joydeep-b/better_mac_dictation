@preconcurrency import AVFoundation
import Foundation

final class AudioStreamer {
    private let engine = AVAudioEngine()
    private let onPCM16Chunk: (Data) -> Void
    private var converter: AVAudioConverter?
    private var outputFormat: AVAudioFormat?

    init(onPCM16Chunk: @escaping (Data) -> Void) throws {
        self.onPCM16Chunk = onPCM16Chunk
    }

    func start() throws {
        let input = engine.inputNode
        let inputFormat = input.outputFormat(forBus: 0)
        guard let outputFormat = AVAudioFormat(
            commonFormat: .pcmFormatInt16,
            sampleRate: 24_000,
            channels: 1,
            interleaved: true
        ) else {
            throw DictationError.audio("Could not create 24 kHz PCM output format.")
        }

        guard let converter = AVAudioConverter(from: inputFormat, to: outputFormat) else {
            throw DictationError.audio("Could not create audio converter.")
        }

        self.converter = converter
        self.outputFormat = outputFormat

        input.removeTap(onBus: 0)
        input.installTap(onBus: 0, bufferSize: 2048, format: inputFormat) { [weak self] buffer, _ in
            self?.convertAndSend(buffer)
        }

        engine.prepare()
        try engine.start()
    }

    func stop() {
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
    }

    private func convertAndSend(_ buffer: AVAudioPCMBuffer) {
        guard let converter, let outputFormat else { return }

        let ratio = outputFormat.sampleRate / buffer.format.sampleRate
        let capacity = AVAudioFrameCount(Double(buffer.frameLength) * ratio) + 16
        guard let outputBuffer = AVAudioPCMBuffer(pcmFormat: outputFormat, frameCapacity: capacity) else {
            return
        }

        let provider = ConverterInputProvider(buffer: buffer)
        var error: NSError?
        converter.convert(to: outputBuffer, error: &error) { _, status in
            guard let buffer = provider.take() else {
                status.pointee = .noDataNow
                return nil
            }
            status.pointee = .haveData
            return buffer
        }

        guard error == nil, outputBuffer.frameLength > 0 else { return }
        let audioBuffer = outputBuffer.audioBufferList.pointee.mBuffers
        guard let data = audioBuffer.mData else { return }
        onPCM16Chunk(Data(bytes: data, count: Int(audioBuffer.mDataByteSize)))
    }
}

private final class ConverterInputProvider: @unchecked Sendable {
    private var buffer: AVAudioPCMBuffer?

    init(buffer: AVAudioPCMBuffer) {
        self.buffer = buffer
    }

    func take() -> AVAudioPCMBuffer? {
        defer { buffer = nil }
        return buffer
    }
}
