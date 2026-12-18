/// Raw values are persisted. IDs 11 through 18 belonged to retired sets.
enum SoundEffectSet: Int, CaseIterable, Identifiable {
    case sound1 = 6
    case sound2 = 10
    case loraKeys = 19
    case loraFelt = 20

    static func saved(_ value: Int) -> Self {
        if (11...18).contains(value) { return .loraKeys }
        return Self(rawValue: value) ?? .loraFelt
    }

    var id: Int { rawValue }
    var playsOnRelease: Bool { self != .sound1 && self != .sound2 }

    var displayName: String {
        switch self {
        case .sound1: return "Sound 1"
        case .sound2: return "Sound 2"
        case .loraKeys: return "Lora Keys"
        case .loraFelt: return "Lora Felt"
        }
    }

    enum Cue: String, CaseIterable {
        case start, stop, cancel, done, error
    }

    func resource(_ cue: Cue) -> (name: String, ext: String)? {
        switch self {
        case .sound1, .sound2:
            guard cue != .done, cue != .error else { return nil }
            let prefix = self == .sound1 ? "sound1" : "sound2"
            return ("\(prefix)-\(cue == .start ? "start" : "stop")", "wav")
        case .loraKeys: return ("lora-keys-\(cue.rawValue)", "wav")
        case .loraFelt: return ("lora-felt-\(cue.rawValue)", "wav")
        }
    }
}
