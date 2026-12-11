// Converts AVFoundation's seconds to the integer used by the song database.
// Missing duration can be NaN or infinity, even for a file with an audio track.
enum LocalAudioDuration {
    static func seconds(_ value: Double) -> Int {
        guard value.isFinite, value > 0 else { return 0 }
        let rounded = value.rounded()
        guard rounded <= Double(Int32.max) else { return 0 }
        return Int(rounded)
    }
}
