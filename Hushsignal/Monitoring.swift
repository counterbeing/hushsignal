import AVFoundation

enum OutputFailure: Error { case unavailable }

enum Monitoring {
    static let debounce: Duration = .milliseconds(1400)
    static let recoveryWindow: Duration = .seconds(20)

    static func retryDelay(attempt: Int, conservingPower: Bool) -> Duration {
        if conservingPower { return .seconds(30) }
        return .seconds(min(30, 1 << min(max(1, attempt), 5)))
    }
}

enum LossCue {
    static func buffer() -> AVAudioPCMBuffer? {
        let rate = 48_000.0
        let count = AVAudioFrameCount(rate * 0.64)
        guard let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: count),
              let samples = buffer.floatChannelData?[0] else { return nil }
        func ping(_ t: Double) -> Double {
            guard t >= 0 && t < 0.44 else { return 0 }
            let fade = min(1, t / 0.018, (0.44 - t) / 0.07)
            let phase = 2 * Double.pi * (530 * t - 155 * t * t)
            return fade * exp(-9 * t) * (sin(phase) + 0.08 * sin(2 * phase))
        }
        for index in 0..<Int(count) {
            let t = Double(index) / rate
            samples[index] = Float(0.068 * (ping(t) + 0.23 * ping(t - 0.18)))
        }
        buffer.frameLength = count
        return buffer
    }
}
