import CoreAudio
import Foundation
import os

/// The 24 ink strokes run from low to high frequencies. The private mono tap
/// feeds one serial I/O callback. Only band energies cross to the UI thread.
final class MusicSpectrum: @unchecked Sendable {
    typealias Levels = SIMD32<Float>
    static let count = 24
    // Work in native four-float vectors on both Apple silicon and Intel.
    // The filter states and running energies survive short device callbacks.
    private struct Group {
        var gain = SIMD4<Float>.zero
        var feedback = SIMD4<Float>.zero
        var decay = SIMD4<Float>.zero
        var z1 = SIMD4<Float>.zero
        var z2 = SIMD4<Float>.zero
        var sums = SIMD4<Float>.zero

        mutating func analyze(_ input: UnsafePointer<Float>, count: Int, stride: Int) {
            var a = z1
            var b = z2
            var energy = sums
            for i in 0..<count {
                let sample = input[i * stride]
                let x = gain * (sample.isFinite ? min(1, max(-1, sample)) : 0)
                let y = x + a
                a = b.addingProduct(feedback, y)
                b = (-x).addingProduct(-decay, y)
                energy = energy.addingProduct(y, y)
            }
            z1 = a
            z2 = b
            sums = energy
        }
    }
    private var groups = Array(repeating: Group(), count: count / 4)
    private var frames = 0
    private let block: Int
    private let peaks = OSAllocatedUnfairLock(initialState: Levels.zero)

    init(rate: Double) {
        block = max(1, Int(rate * 0.016))
        // Constant-Q bandpass sections with logarithmic spacing. No raw
        // samples are buffered, even between consecutive audio callbacks.
        for i in 0..<Self.count {
            let fraction = Double(i) / Double(Self.count - 1)
            let hz = 52 * pow(min(12000, rate * 0.42) / 52, fraction)
            let angle = 2 * Double.pi * hz / rate
            let alpha = sin(angle) / 8
            groups[i / 4].gain[i % 4] = Float(alpha / (1 + alpha))
            groups[i / 4].feedback[i % 4] = Float(2 * cos(angle) / (1 + alpha))
            groups[i / 4].decay[i % 4] = Float((1 - alpha) / (1 + alpha))
        }
    }

    func process(_ audio: AudioBuffer) {
        guard let data = audio.mData, audio.mNumberChannels > 0 else { return }
        let stream = data.assumingMemoryBound(to: Float.self)
        let stride = Int(audio.mNumberChannels)
        let length = Int(audio.mDataByteSize) / MemoryLayout<Float>.stride / stride
        var first = 0
        while first < length {
            let n = min(block - frames, length - first)
            let input = stream.advanced(by: first * stride)
            for i in groups.indices {
                groups[i].analyze(input, count: n, stride: stride)
            }
            frames += n
            first += n
            if frames == block {
                var power = Levels.zero
                for i in groups.indices {
                    let mean = groups[i].sums / Float(block)
                    for lane in 0..<4 { power[i * 4 + lane] = mean[lane] }
                    groups[i].sums = .zero
                }
                // Never wait on a reader on the real-time thread.
                _ = peaks.withLockIfAvailable { [power] in $0 = pointwiseMax($0, power) }
                frames = 0
            }
        }
    }

    func take() -> Levels {
        peaks.withLock { peak in
            defer { peak = .zero }
            return peak
        }
    }

    struct Envelope {
        private(set) var levels = Levels.zero
        private var bed = Levels.zero
        private var reference: Float = -50
        /// Faster attack than release. Silence always settles to zero, even
        /// when a paused player stops delivering buffers altogether.
        @discardableResult mutating func advance(power: Levels, seconds: Double) -> Bool {
            let was = levels
            let dt = min(0.5, max(0, seconds))
            // Follow the recent peak, but never turn the noise floor into a
            // full-scale beat. Keep the attack quicker than one display tick.
            let loudest = 10 * log10(max(1e-10, power.max()))
            reference = max(-50, min(-14, loudest), reference - Float(dt * 8))
            let rising = Float(1 - exp(-dt / 0.022))
            let falling = Float(1 - exp(-dt / 0.115))
            let drift = Float(1 - exp(-dt / 0.36))
            for i in 0..<MusicSpectrum.count {
                let neighbor = max(i > 0 ? power[i - 1] : 0, power[i + 1])
                let db = 10 * log10(max(1e-10, max(power[i], neighbor * 0.065)))
                let gate = min(1, max(0, (db + 76) / 18))
                let strength = gate * min(1, max(0, (db - reference + 34) / 34))
                // Accentuate an onset over a sustained note; a constant
                // signal must leave headroom for the next beat.
                let onset = max(0, strength - bed[i])
                bed[i] += drift * (strength - bed[i])
                if bed[i] < 0.0001 { bed[i] = 0 }
                let target = min(1, 0.80 * strength + 0.65 * onset)
                let next = was[i] + (target - was[i]) * (target > was[i] ? rising : falling)
                levels[i] = next < 0.005 ? 0 : next
            }
            return levels != was
        }
    }
}

/// This aggregate has just one private input, the system playback tap. It
/// never changes the user's audio device, playback level or mute state.
@available(macOS 14.2, *)
private final class PlaybackTap {
    private var tap = AudioObjectID(kAudioObjectUnknown)
    private var device = AudioDeviceID(kAudioObjectUnknown)
    private var callback: AudioDeviceIOProcID?
    private var started = false
    private enum Failure: Error {
        case setup(OSStatus)
        case format
    }
    private func check(_ code: OSStatus) throws {
        if code != noErr { throw Failure.setup(code) }
    }

    func start() throws -> MusicSpectrum {
        let description = CATapDescription(monoGlobalTapButExcludeProcesses: [])
        description.name = "墨页 · 音乐随动"
        description.uuid = UUID()
        description.isPrivate = true
        description.muteBehavior = .unmuted
        try check(AudioHardwareCreateProcessTap(description, &tap))

        var address = AudioObjectPropertyAddress(
            mSelector: kAudioTapPropertyFormat, mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain)
        var format = AudioStreamBasicDescription()
        var size = UInt32(MemoryLayout.size(ofValue: format))
        try check(AudioObjectGetPropertyData(tap, &address, 0, nil, &size, &format))
        guard format.mFormatID == kAudioFormatLinearPCM, format.mBitsPerChannel == 32,
            format.mFormatFlags & kAudioFormatFlagIsFloat != 0, (8000...384000).contains(format.mSampleRate)
        else { throw Failure.format }
        let meter = MusicSpectrum(rate: format.mSampleRate)
        let definition: [String: Any] = [
            kAudioAggregateDeviceNameKey: description.name,
            kAudioAggregateDeviceUIDKey: UUID().uuidString,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceTapAutoStartKey: false,
            kAudioAggregateDeviceTapListKey: [
                [kAudioSubTapUIDKey: description.uuid.uuidString, kAudioSubTapDriftCompensationKey: true]
            ],
        ]
        try check(AudioHardwareCreateAggregateDevice(definition as CFDictionary, &device))
        try check(
            AudioDeviceCreateIOProcIDWithBlock(&callback, device, nil) { _, input, _, _, _ in
                guard input.pointee.mNumberBuffers > 0 else { return }
                meter.process(input.pointee.mBuffers)
            })
        guard let callback else { throw Failure.format }
        try check(AudioDeviceStart(device, callback))
        started = true
        return meter
    }

    deinit {
        if let callback {
            if started { AudioDeviceStop(device, callback) }
            AudioDeviceDestroyIOProcID(device, callback)
        }
        if device != kAudioObjectUnknown { AudioHardwareDestroyAggregateDevice(device) }
        if tap != kAudioObjectUnknown { AudioHardwareDestroyProcessTap(tap) }
    }
}

/// Serialize setup and teardown away from both the audio and window threads.
/// Repeated open/close requests cannot leave two taps running concurrently.
actor MusicCapture {
    #if INTEGRATION
        let fixture = MusicSpectrum(rate: 48000)
        var isListening: Bool { active != nil }
    #endif
    private var source: AnyObject?
    private var active: UUID?
    func start(_ session: UUID) -> MusicSpectrum? {
        #if INTEGRATION
            // Tests use an in-memory signal, never system audio or a permission prompt.
            guard !Task.isCancelled else { return nil }
            active = session
            return fixture
        #else
            guard #available(macOS 14.2, *), !Task.isCancelled else { return nil }
            source = nil
            active = nil
            let tap = PlaybackTap()
            guard let meter = try? tap.start(), !Task.isCancelled else { return nil }
            source = tap
            active = session
            return meter
        #endif
    }

    func stop(_ session: UUID) {
        guard session == active else { return }
        source = nil
        active = nil
    }
}
