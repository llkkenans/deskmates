// Generates the app sounds in App/Resources/Sounds (16-bit mono WAV): soft mallet (marimba-like)
// and glass-bell (simple FM) tones. Original synthesis, no samples, no dependency.
// Run: swift scripts/make_sounds.swift [output dir]   (default App/Resources/Sounds)
import Foundation
let rate = 44_100.0
// Marimba / soft bell: a sine fundamental with a quieter 4x partial that dies fast, gentle attack.
func mallet(_ f: Double, _ d: Double, amp: Double = 0.28, decay: Double = 7) -> [Double] {
    (0..<Int(d * rate)).map { i in
        let t = Double(i) / rate
        let body = sin(2 * .pi * f * t) * exp(-t * decay)
        let strike = 0.35 * sin(2 * .pi * f * 4 * t) * exp(-t * decay * 5)
        let attack = min(1, t / 0.004)
        let release = min(1, (d - t) / 0.02)
        return (body + strike) * attack * release * amp
    }
}
// Glassy bell (simple FM): for questions and approvals.
func glass(_ f: Double, _ d: Double, amp: Double = 0.22, decay: Double = 5) -> [Double] {
    (0..<Int(d * rate)).map { i in
        let t = Double(i) / rate
        let mod = 1.6 * exp(-t * 8) * sin(2 * .pi * f * 3.5 * t)
        let release = min(1, (d - t) / 0.02)
        return sin(2 * .pi * f * t + mod) * exp(-t * decay) * min(1, t / 0.003) * release * amp
    }
}
func rest(_ d: Double) -> [Double] { Array(repeating: 0, count: Int(d * rate)) }
// Overlap notes a little so they ring together, like a real instrument.
func ring(_ parts: [([Double], Double)]) -> [Double] {
    var out: [Double] = []
    for (samples, start) in parts {
        let s = Int(start * rate)
        if out.count < s + samples.count { out += Array(repeating: 0, count: s + samples.count - out.count) }
        for (i, v) in samples.enumerated() { out[s + i] += v }
    }
    return out
}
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
let C5 = 523.25, E5 = 659.25, G5 = 783.99, C6 = 1046.5, A5 = 880.0, D5 = 587.33, F5 = 698.46, A4 = 440.0, E4 = 329.63
let sounds: [(String, [Double])] = [
    ("enter", ring([(mallet(G5, 0.5, amp: 0.2), 0), (mallet(C6, 0.6, amp: 0.2), 0.09)])),
    ("request", ring([(glass(A5, 0.6), 0), (glass(A5, 0.7), 0.16)])),
    ("question", ring([(glass(E5, 0.5, amp: 0.18), 0), (glass(A5, 0.8, amp: 0.2), 0.12)])),
    ("done", ring([(mallet(C5, 0.6), 0), (mallet(E5, 0.6), 0.08), (mallet(G5, 0.9), 0.16)])),
    ("error", ring([(mallet(F5, 0.5, amp: 0.24, decay: 9), 0), (mallet(D5 / 1.06, 0.7, amp: 0.24, decay: 8), 0.13)])),
]
let out = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "App/Resources/Sounds", isDirectory: true)
try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
for (n, s) in sounds { try wav(s).write(to: out.appendingPathComponent("\(n).wav")) }
print("ok")
