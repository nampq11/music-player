import AVFoundation
import Foundation

/// Captured after activation and on route notifications, never from the playhead clock.
struct ActiveAudioOutput {
    let route: String
    let sampleRate: Double
    let channels: Int

    init(_ session: AVAudioSession) {
        let ports = session.currentRoute.outputs.map { port in
            let name = port.portName.trimmingCharacters(in: .whitespacesAndNewlines)
            let kind: String =
                switch port.portType {
                case .builtInSpeaker: "Speaker"
                case .builtInReceiver: "Receiver"
                case .headphones: "Wired headphones"
                case .lineOut: "Line out"
                case .usbAudio: "USB audio"
                case .bluetoothA2DP, .bluetoothHFP, .bluetoothLE: "Bluetooth"
                case .airPlay: "AirPlay"
                case .carAudio: "Car audio"
                default: port.portType.rawValue
                }
            if name.isEmpty { return kind }
            if kind.isEmpty || name.caseInsensitiveCompare(kind) == .orderedSame { return name }
            return "\(name) (\(kind))"
        }.filter { !$0.isEmpty }
        route = ports.isEmpty ? "Unknown" : ports.joined(separator: ", ")
        sampleRate = session.sampleRate
        channels = session.outputNumberOfChannels
    }
}
