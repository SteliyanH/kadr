import Accelerate
import Foundation

/// The result of measuring a signal's loudness. Added to kadr in 1.5, from kadr-audio.
public struct LoudnessMeasurement: Sendable, Equatable {
    /// Integrated loudness in LUFS, per ITU-R BS.1770-4.
    ///
    /// Negative for anything short of digital full scale. Typical speech sits around
    /// −20, a mastered music track around −9 to −14.
    public let integratedLUFS: Double
    /// `true` when nothing survived the absolute gate at −70 LUFS.
    ///
    /// Distinguished from "very quiet" because a normalising gain is meaningless
    /// here: multiplying silence by anything is still silence, and a naive
    /// calculation would ask for an enormous boost.
    public let isSilent: Bool

    public init(integratedLUFS: Double, isSilent: Bool) {
        self.integratedLUFS = integratedLUFS
        self.isSilent = isSilent
    }
}

/// Loudness measurement and normalisation, per ITU-R BS.1770-4 and EBU R 128.
///
/// Every social platform normalises on upload, and Instagram, TikTok and YouTube all
/// target roughly −14 LUFS. A composition mixed by ear is therefore re-levelled after
/// publishing, usually downward. Measuring and normalising before export is the only
/// way to control what the platform does rather than discover it.
///
/// ```swift
/// let measured = try await Loudness.measure(url: musicURL)
/// let music = AudioTrack(url: musicURL).normalized(from: measured, to: .social)
/// ```
///
/// Moved into kadr in 1.5 from kadr-audio, where these names stay as deprecated
/// aliases for a release. Two things changed on the way:
///
/// - **Correct at every sample rate.** The K-weighting filters are designed for the
///   signal's sample rate from the standard's analogue prototype. kadr-audio used the
///   coefficients the standard tabulates for 48 kHz at every rate, which is off at
///   44.1 kHz, where most consumer audio arrives.
/// - **Streaming.** ``measure(url:)`` reads the file in chunks and keeps one number per
///   100 ms, about 5 kB a minute, where kadr-audio held every sample: about 0.5 GB
///   for five minutes of stereo.
public enum Loudness {

    /// A platform's normalisation target.
    public enum Target: Sendable, Equatable {
        /// −14 LUFS. Instagram, TikTok and YouTube all sit at or near this.
        case social
        /// −16 LUFS, the common target for spoken-word podcasts.
        case podcast
        /// −23 LUFS, the EBU R 128 broadcast standard.
        case broadcast
        /// Any other target, in LUFS.
        case custom(Double)

        public var lufs: Double {
            switch self {
            case .social: return -14
            case .podcast: return -16
            case .broadcast: return -23
            case .custom(let value): return value
            }
        }
    }

    /// Integrated loudness of interleaved samples.
    ///
    /// - Parameters:
    ///   - samples: interleaved, normalised to `-1.0...1.0`.
    ///   - sampleRate: in hertz.
    ///   - channels: how many channels the samples interleave. Six are weighted as
    ///     5.1 in the usual order (L, R, C, LFE, Ls, Rs): the surrounds by 1.41 and
    ///     the LFE left out, as BS.1770 asks. Every other channel counts once.
    public static func integrated(samples: [Float], sampleRate: Double, channels: Int) -> LoudnessMeasurement {
        guard sampleRate > 0, channels > 0, samples.count >= channels else {
            return LoudnessMeasurement(integratedLUFS: -.infinity, isSilent: true)
        }
        var meter = LoudnessMeter(sampleRate: sampleRate, channels: channels)
        samples.withUnsafeBufferPointer { meter.add(interleaved: $0) }
        return meter.measurement()
    }

    /// The linear gain that moves `measurement` to `target`. 1 for silence.
    ///
    /// > **Boosting can clip.** A gain above 1.0 raises peaks as well as loudness,
    /// > and nothing here limits them. Platforms normalise downward far more often
    /// > than upward, so the common direction is the safe one, but a quiet source
    /// > pushed to −14 LUFS may distort.
    public static func gain(from measurement: LoudnessMeasurement, to target: Target) -> Double {
        guard !measurement.isSilent, measurement.integratedLUFS.isFinite else { return 1.0 }
        return pow(10.0, (target.lufs - measurement.integratedLUFS) / 20.0)
    }

    /// Loudness in LUFS of a K-weighted mean square power.
    static func loudness(ofPower power: Double) -> Double {
        power > 0 ? -0.691 + 10 * log10(power) : -.infinity
    }

    /// BS.1770's K-weighting for `sampleRate`: a high shelf for the head, then the
    /// RLB high-pass, as `[b0, b1, b2, a1, a2]` per stage, designed by the bilinear
    /// transform from the analogue prototype the standard's 48 kHz table comes from.
    static func kWeighting(sampleRate: Double) -> (shelf: [Double], highPass: [Double]) {
        // High shelf, +4 dB above about 1.7 kHz.
        let f0 = 1681.974450955533, gain = 3.999843853973347, q = 0.7071752369554196
        let k = tan(.pi * f0 / sampleRate)
        let vh = pow(10, gain / 20)
        let vb = pow(vh, 0.4996667741545416)
        let a0 = 1 + k / q + k * k
        let shelf = [
            (vh + vb * k / q + k * k) / a0,
            2 * (k * k - vh) / a0,
            (vh - vb * k / q + k * k) / a0,
            2 * (k * k - 1) / a0,
            (1 - k / q + k * k) / a0,
        ]
        // High-pass at about 38 Hz.
        let hf = 38.13547087602444, hq = 0.5003270373238773
        let hk = tan(.pi * hf / sampleRate)
        let hd = 1 + hk / hq + hk * hk
        let highPass = [1, -2, 1, 2 * (hk * hk - 1) / hd, (1 - hk / hq + hk * hk) / hd]
        return (shelf, highPass)
    }
}

/// Integrated loudness, fed in chunks. Keeps one weighted power per 100 ms step: the
/// 400 ms gating blocks, overlapping by 75%, are four consecutive steps.
struct LoudnessMeter {
    let sampleRate: Double
    let channels: Int
    private let weights: [Double]
    private let stepLength: Int
    private var filters: [vDSP.Biquad<Double>]
    /// Σ over channels of weight × sum of squares, per completed step.
    private var steps: [Double] = []
    private var pendingSum = 0.0
    private var pendingCount = 0
    private var frames = 0

    init(sampleRate: Double, channels: Int) {
        self.sampleRate = sampleRate
        self.channels = channels
        // BS.1770 channel weights. Spelled out with types: an untyped literal in a
        // closure here took older compilers longer than they allow to type-check.
        let surround: [Double] = [1, 1, 1, 0, 1.41, 1.41]   // L, R, C, LFE, Ls, Rs
        self.weights = channels == 6 ? surround : [Double](repeating: 1, count: channels)
        self.stepLength = max(1, Int((sampleRate * 0.1).rounded()))
        let (shelf, highPass) = Loudness.kWeighting(sampleRate: sampleRate)
        self.filters = (0..<channels).map { _ in
            vDSP.Biquad(coefficients: shelf + highPass, channelCount: 1, sectionCount: 2, ofType: Double.self)!
        }
    }

    mutating func add(interleaved samples: UnsafeBufferPointer<Float>) {
        let count = samples.count / channels
        guard count > 0 else { return }
        var filtered: [[Double]] = []
        var channel = [Double](repeating: 0, count: count)
        for c in 0..<channels {
            for frame in 0..<count { channel[frame] = Double(samples[frame * channels + c]) }
            filtered.append(filters[c].apply(input: channel))
        }
        var position = 0
        while position < count {
            let length = min(stepLength - pendingCount, count - position)
            for c in 0..<channels where weights[c] > 0 {
                filtered[c].withUnsafeBufferPointer { buffer in
                    let slice = UnsafeBufferPointer(rebasing: buffer[position..<(position + length)])
                    pendingSum += weights[c] * vDSP.sumOfSquares(slice)
                }
            }
            pendingCount += length
            position += length
            if pendingCount == stepLength {
                steps.append(pendingSum)
                pendingSum = 0
                pendingCount = 0
            }
        }
        frames += count
    }

    func measurement() -> LoudnessMeasurement {
        guard frames > 0 else { return LoudnessMeasurement(integratedLUFS: -.infinity, isSilent: true) }
        guard steps.count >= 4 else {
            // Shorter than one block: measure it whole rather than call it silent.
            // A 200 ms sound effect isn't silence.
            let lufs = Loudness.loudness(ofPower: (steps.reduce(0, +) + pendingSum) / Double(frames))
            return LoudnessMeasurement(integratedLUFS: lufs, isSilent: !lufs.isFinite)
        }
        let blockLength = Double(4 * stepLength)
        // Typed and split: a four-term sum in an untyped closure took older compilers
        // (CI's oldest Xcode 26) longer than they allow to type-check.
        var blocks: [Double] = []
        blocks.reserveCapacity(steps.count - 3)
        for k in 0...(steps.count - 4) {
            let sum: Double = steps[k] + steps[k + 1] + steps[k + 2] + steps[k + 3]
            blocks.append(sum / blockLength)
        }
        // Absolute gate: blocks quieter than −70 LUFS never count.
        let absolute = blocks.filter { Loudness.loudness(ofPower: $0) > -70 }
        guard !absolute.isEmpty else { return LoudnessMeasurement(integratedLUFS: -.infinity, isSilent: true) }
        // Relative gate: 10 LU below the loudness of what survived the first.
        let threshold = Loudness.loudness(ofPower: absolute.reduce(0, +) / Double(absolute.count)) - 10
        let gated = absolute.filter { Loudness.loudness(ofPower: $0) > threshold }
        let surviving = gated.isEmpty ? absolute : gated
        return LoudnessMeasurement(
            integratedLUFS: Loudness.loudness(ofPower: surviving.reduce(0, +) / Double(surviving.count)),
            isSilent: false
        )
    }
}
