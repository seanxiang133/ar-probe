// 全部音频由代码合成，无外部素材依赖

import Foundation

final class MusicSynth {

    static let shared = MusicSynth()

    private var melodyCache: [Int: URL] = [:]
    private var sfxCache: [Int: URL] = [:]

    private let sampleRate = 44_100

    // MARK: 旋律

    private let melodies: [[(Double, Double)]] = [
        // 0：舒缓（默认第一张唱片）
        [(261.63, 0.45), (329.63, 0.45), (392.00, 0.45), (523.25, 0.90),
         (392.00, 0.45), (329.63, 0.45), (261.63, 0.90)],
        // 1：跳跃
        [(523.25, 0.22), (587.33, 0.22), (659.25, 0.22), (783.99, 0.44),
         (659.25, 0.22), (587.33, 0.22), (523.25, 0.44)],
        // 2：低沉
        [(196.00, 0.55), (233.08, 0.55), (261.63, 0.55), (311.13, 0.55),
         (261.63, 1.10)],
        // 3：八音盒循环
        [(783.99, 0.28), (659.25, 0.28), (523.25, 0.28), (587.33, 0.28),
         (659.25, 0.28), (523.25, 0.56), (0.0, 0.30)]
    ]

    func wavURL(for index: Int) throws -> URL {
        if let cached = melodyCache[index] { return cached }

        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let url = docs.appendingPathComponent("melody\(index).wav")
        if FileManager.default.fileExists(atPath: url.path) {
            melodyCache[index] = url
            return url
        }

        let melody = melodies[index % melodies.count]
        var loopSamples: [Float] = []

        for (freq, dur) in melody {
            let count = Int(Double(sampleRate) * dur)
            let attack = Double(sampleRate) * 0.012
            let release = Double(sampleRate) * 0.10
            for i in 0..<count {
                let t = Double(i) / Double(sampleRate)
                var v = sin(2 * .pi * freq * t)
                v += 0.35 * sin(2 * .pi * freq * 2 * t)
                v += 0.15 * sin(2 * .pi * freq * 3 * t)
                var env = 1.0
                if Double(i) < attack { env = Double(i) / attack }
                let remaining = Double(count - i)
                if remaining < release { env *= remaining / release }
                let amp = (index == 3) ? 0.34 : 0.22
                loopSamples.append(Float(v * env * amp))
            }
            loopSamples.append(contentsOf: Array(repeating: 0, count: Int(Double(sampleRate) * 0.05)))
        }

        // 唱片循环 6 遍（约 18 秒），八音盒 8 遍（约 20 秒）
        let repeats = (index == 3) ? 8 : 6
        var samples: [Float] = []
        samples.reserveCapacity(loopSamples.count * repeats)
        for _ in 0..<repeats { samples.append(contentsOf: loopSamples) }

        try MusicSynth.makeWAV(samples: samples, sampleRate: sampleRate).write(to: url)
        melodyCache[index] = url
        return url
    }

    // MARK: 音效

    enum Sfx: Int {
        case pickup = 0
        case place = 1
        case collect = 2
        case deny = 3
        case swap = 4
        case power = 5
    }

    func sfxURL(_ kind: Sfx) throws -> URL {
        if let cached = sfxCache[kind.rawValue] { return cached }

        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let url = docs.appendingPathComponent("sfx\(kind.rawValue).wav")
        if FileManager.default.fileExists(atPath: url.path) {
            sfxCache[kind.rawValue] = url
            return url
        }

        try MusicSynth.makeWAV(samples: makeSfxSamples(kind), sampleRate: sampleRate).write(to: url)
        sfxCache[kind.rawValue] = url
        return url
    }

    private func makeSfxSamples(_ kind: Sfx) -> [Float] {
        let sr = Double(sampleRate)
        var out: [Float] = []

        func tone(_ f0: Double, _ f1: Double, _ dur: Double, _ amp: Double) {
            let n = max(1, Int(sr * dur))
            for i in 0..<n {
                let p = Double(i) / Double(n)
                let f = f0 + (f1 - f0) * p
                let t = Double(i) / sr
                let env = sin(Double.pi * p)
                out.append(Float(sin(2 * .pi * f * t) * env * amp))
            }
        }
        func gap(_ dur: Double) {
            out.append(contentsOf: Array(repeating: 0, count: Int(sr * dur)))
        }

        switch kind {
        case .pickup:
            tone(880, 1320, 0.12, 0.38)
        case .place:
            tone(320, 180, 0.10, 0.42); gap(0.015)
            tone(520, 520, 0.07, 0.20)
        case .collect:
            tone(523.25, 523.25, 0.09, 0.30); gap(0.02)
            tone(659.25, 659.25, 0.09, 0.30); gap(0.02)
            tone(783.99, 783.99, 0.09, 0.30); gap(0.02)
            tone(1046.5, 1046.5, 0.22, 0.32)
        case .deny:
            tone(300, 190, 0.18, 0.30)
        case .swap:
            tone(440, 660, 0.10, 0.30); gap(0.01)
            tone(660, 880, 0.12, 0.28)
        case .power:
            tone(180, 420, 0.16, 0.30)
        }
        return out
    }

    // MARK: WAV 封装

    static func makeWAV(samples: [Float], sampleRate: Int) -> Data {
        var d = Data()
        let dataSize = samples.count * 2
        let byteRate = sampleRate * 2

        d.append(contentsOf: Array("RIFF".utf8))
        d.append(u32(UInt32(36 + dataSize)))
        d.append(contentsOf: Array("WAVE".utf8))
        d.append(contentsOf: Array("fmt ".utf8))
        d.append(u32(16))
        d.append(u16(1))
        d.append(u16(1))
        d.append(u32(UInt32(sampleRate)))
        d.append(u32(UInt32(byteRate)))
        d.append(u16(2))
        d.append(u16(16))
        d.append(contentsOf: Array("data".utf8))
        d.append(u32(UInt32(dataSize)))

        for s in samples {
            let clamped = max(-1.0, min(1.0, Double(s)))
            vAppend(&d, Int16(clamped * 32_767.0))
        }
        return d
    }

    private static func vAppend(_ d: inout Data, _ v: Int16) {
        var x = UInt16(bitPattern: v).littleEndian
        d.append(Data(bytes: &x, count: 2))
    }

    private static func u16(_ v: UInt16) -> Data {
        var x = v.littleEndian
        return Data(bytes: &x, count: 2)
    }

    private static func u32(_ v: UInt32) -> Data {
        var x = v.littleEndian
        return Data(bytes: &x, count: 4)
    }
}
