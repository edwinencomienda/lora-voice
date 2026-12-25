enum WaveformStyle: String, CaseIterable, Identifiable {
    case springBars
    case flowingWave

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .springBars: return "Spring bars"
        case .flowingWave: return "Flowing wave"
        }
    }
}
