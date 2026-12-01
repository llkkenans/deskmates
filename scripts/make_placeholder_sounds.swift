// Generates the soft placeholder sounds in App/Resources/Sounds (16-bit mono WAV).
// Small sfxr-style synthesis written here (no jsfxr / no dependency): square-ish tones with a
// quick attack and exponential decay, kept quiet and short.
// Run: swift scripts/make_placeholder_sounds.swift
import Foundation

let rate = 44_100.0

func tone(_ freq: Double, _ duration: Double, amp: Double = 0.22) -> [Double] {
    let n = Int(duration * rate)
    return (0..<n).map { i in
        let t = Double(i) / rate
        let attack = min(1, t / 0.006)
        let decay = exp(-t * 9)
        // Sine plus a little third harmonic: a soft "8-bit" tint without harshness.
        let wave = sin(2 * .pi * freq * t) + 0.18 * sin(2 * .pi * freq * 3 * t)
        return wave * attack * decay * amp
    }
}

func silence(_ duration: Double) -> [Double] { Array(repeating: 0, count: Int(duration * rate)) }

func mix(_ parts: [[Double]]) -> [Double] { parts.flatMap { $0 } }

func wav(_ samples: [Double]) -> Data {
    var data = Data()
    func u32(_ v: UInt32) { withUnsafeBytes(of: v.littleEndian) { data.append(contentsOf: $0) } }
    func u16(_ v: UInt16) { withUnsafeBytes(of: v.littleEndian) { data.append(contentsOf: $0) } }
    let pcm = samples.map { Int16(max(-1, min(1, $0)) * Double(Int16.max)) }
    data.append(contentsOf: Array("RIFF".utf8)); u32(UInt32(36 + pcm.count * 2))
    data.append(contentsOf: Array("WAVE".utf8))
    data.append(contentsOf: Array("fmt ".utf8)); u32(16); u16(1); u16(1); u32(UInt32(rate)); u32(UInt32(rate) * 2); u16(2); u16(16)
    data.append(contentsOf: Array("data".utf8)); u32(UInt32(pcm.count * 2))
    for s in pcm { withUnsafeBytes(of: s.littleEndian) { data.append(contentsOf: $0) } }
    return data
}

let out = URL(fileURLWithPath: "App/Resources/Sounds", isDirectory: true)
try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)

// A request needs me: two rising notes.
let request = mix([tone(659.25, 0.11), tone(880.0, 0.22)])
// A session finished: three quick notes, softer.
let done = mix([tone(523.25, 0.07, amp: 0.16), tone(659.25, 0.07, amp: 0.16), tone(783.99, 0.2, amp: 0.16)])
// Someone walked in.
let enter = mix([tone(440.0, 0.05, amp: 0.12), silence(0.03), tone(587.33, 0.12, amp: 0.12)])

for (name, samples) in [("request", request), ("done", done), ("enter", enter)] {
    try wav(samples).write(to: out.appendingPathComponent("\(name).wav"))
    print("wrote \(name).wav")
}
