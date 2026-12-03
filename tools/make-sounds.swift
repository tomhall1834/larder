// Makes Larder's tap sounds (LARD-81). Original, synthesised here, so no licence to track:
// see docs/credits.md. Run from the repo root: swift tools/make-sounds.swift
import Foundation

let rate = 44_100.0

/// One soft bell-like note: a sine with a couple of quiet overtones, a quick attack and an exponential fade.
struct Note { var hz: Double; var start: Double; var length: Double; var level: Double; var decay: Double }

func render(_ notes: [Note], seconds: Double) -> [Int16] {
    let count = Int(seconds * rate)
    var mix = [Double](repeating: 0, count: count)
    for note in notes {
        let first = Int(note.start * rate)
        let n = Int(note.length * rate)
        for i in 0..<n where first + i < count {
            let t = Double(i) / rate
            let attack = min(1, t / 0.004)
            let tail = min(1, Double(n - i) / (0.01 * rate)) // no click at the end
            let env = attack * tail * exp(-t * note.decay)
            let tone = sin(2 * .pi * note.hz * t) + 0.25 * sin(2 * .pi * note.hz * 2 * t) + 0.08 * sin(2 * .pi * note.hz * 3.01 * t)
            mix[first + i] += note.level * env * tone / 1.33
        }
    }
    return mix.map { Int16(max(-1, min(1, $0)) * Double(Int16.max)) }
}

func wav(_ samples: [Int16]) -> Data {
    var data = Data()
    func add<T: FixedWidthInteger>(_ value: T) { withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) } }
    let bytes = UInt32(samples.count * 2)
    data.append(contentsOf: Array("RIFF".utf8)); add(36 + bytes)
    data.append(contentsOf: Array("WAVEfmt ".utf8)); add(UInt32(16)); add(UInt16(1)); add(UInt16(1))
    add(UInt32(rate)); add(UInt32(rate) * 2); add(UInt16(2)); add(UInt16(16))
    data.append(contentsOf: Array("data".utf8)); add(bytes)
    samples.forEach { add($0) }
    return data
}

let sounds: [String: ([Note], Double)] = [
    // A short, quiet wooden tap.
    "tap": ([Note(hz: 1_320, start: 0, length: 0.06, level: 0.35, decay: 60)], 0.07),
    // Ticking something off: two quick rising notes.
    "tick": ([Note(hz: 880, start: 0, length: 0.09, level: 0.4, decay: 30),
              Note(hz: 1_318.5, start: 0.06, length: 0.14, level: 0.4, decay: 25)], 0.21),
    // Cooked it: a warm three-note ding (C major arpeggio).
    "cooked": ([Note(hz: 1_046.5, start: 0, length: 0.5, level: 0.4, decay: 7),
                Note(hz: 1_318.5, start: 0.09, length: 0.5, level: 0.35, decay: 7),
                Note(hz: 1_568, start: 0.18, length: 0.7, level: 0.35, decay: 5)], 0.9),
    // Timer done: a gentle chime, played twice.
    "chime": ([Note(hz: 784, start: 0, length: 0.6, level: 0.45, decay: 5),
               Note(hz: 1_046.5, start: 0.2, length: 0.8, level: 0.45, decay: 4),
               Note(hz: 784, start: 0.9, length: 0.6, level: 0.45, decay: 5),
               Note(hz: 1_046.5, start: 1.1, length: 0.9, level: 0.45, decay: 4)], 2.0),
]

for (name, (notes, seconds)) in sounds {
    let url = URL(fileURLWithPath: "Larder/Resources/Sounds/\(name).wav")
    try wav(render(notes, seconds: seconds)).write(to: url)
    print("Wrote", url.path)
}
