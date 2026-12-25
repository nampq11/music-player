import Foundation
import PlayerCore

func songCountLabel(_ count: Int) -> String {
    count == 1 ? "1 song" : "\(count.formatted()) songs"
}

func collectionSummary(_ tracks: [Track]) -> String {
    "\(songCountLabel(tracks.count)) · \(timeString(tracks.reduce(0) { $0 + $1.duration }))"
}

func timeString(_ interval: Double) -> String {
    guard interval.isFinite, interval >= 0, interval < Double(Int.max) else { return "0:00" }
    let seconds = Int(interval)
    let tail = String(format: "%02d", seconds % 60)
    if seconds >= 3600 {
        return "\(seconds / 3600):" + String(format: "%02d", seconds / 60 % 60) + ":\(tail)"
    }
    return "\(seconds / 60):\(tail)"
}
