import Foundation

private struct Voice {
  let frequency: Double
  let start: Double
  let amplitude: Double
  let decay: Double
}

private let sampleRate = 44_100
private let duration = 0.55
private let attack = 0.014
private let voices = [
  Voice(frequency: 293.66, start: 0, amplitude: 0.28, decay: 0.2),
  Voice(frequency: 587.33, start: 0, amplitude: 0.018, decay: 0.12),
  Voice(frequency: 440, start: 0.11, amplitude: 0.24, decay: 0.24),
  Voice(frequency: 880, start: 0.11, amplitude: 0.014, decay: 0.14),
]

private func appendASCII(_ string: String, to data: inout Data) {
  data.append(contentsOf: string.utf8)
}

private func appendLittleEndian<T: FixedWidthInteger>(
  _ value: T,
  to data: inout Data
) {
  var value = value.littleEndian
  withUnsafeBytes(of: &value) { data.append(contentsOf: $0) }
}

private func envelope(
  localTime: Double,
  globalTime: Double,
  decay: Double
) -> Double {
  guard localTime >= 0 else { return 0 }
  let attackGain = min(1, localTime / attack)
  let fadeDuration = 0.18
  let tailStart = duration - fadeDuration
  let fadeProgress = max(
    0,
    min(1, (globalTime - tailStart) / fadeDuration)
  )
  let tailGain = 0.5 * (1 + cos(Double.pi * fadeProgress))
  return attackGain * exp(-localTime / decay) * tailGain
}

let outputURL = URL(
  fileURLWithPath:
    CommandLine.arguments.dropFirst().first
    ?? "Resources/LimitBarChime.wav"
)
let frameCount = Int(Double(sampleRate) * duration)
var pcm = Data(capacity: frameCount * MemoryLayout<Int16>.size)

for frame in 0..<frameCount {
  let time = Double(frame) / Double(sampleRate)
  var sample = 0.0
  for voice in voices {
    let localTime = time - voice.start
    guard localTime >= 0 else { continue }
    sample +=
      sin(2 * Double.pi * voice.frequency * localTime)
      * voice.amplitude
      * envelope(
        localTime: localTime,
        globalTime: time,
        decay: voice.decay
      )
  }
  let softened = tanh(sample) * 0.68
  let integer = Int16(
    max(-1, min(1, softened)) * Double(Int16.max)
  )
  appendLittleEndian(integer, to: &pcm)
}

var wav = Data()
let dataSize = UInt32(pcm.count)
appendASCII("RIFF", to: &wav)
appendLittleEndian(UInt32(36) + dataSize, to: &wav)
appendASCII("WAVE", to: &wav)
appendASCII("fmt ", to: &wav)
appendLittleEndian(UInt32(16), to: &wav)
appendLittleEndian(UInt16(1), to: &wav)
appendLittleEndian(UInt16(1), to: &wav)
appendLittleEndian(UInt32(sampleRate), to: &wav)
appendLittleEndian(UInt32(sampleRate * 2), to: &wav)
appendLittleEndian(UInt16(2), to: &wav)
appendLittleEndian(UInt16(16), to: &wav)
appendASCII("data", to: &wav)
appendLittleEndian(dataSize, to: &wav)
wav.append(pcm)

try FileManager.default.createDirectory(
  at: outputURL.deletingLastPathComponent(),
  withIntermediateDirectories: true
)
try wav.write(to: outputURL, options: .atomic)
print(outputURL.path)
