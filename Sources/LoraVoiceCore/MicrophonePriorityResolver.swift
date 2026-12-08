import Foundation

public struct MicrophoneIdentity: Equatable {
    public let uid: String
    public let name: String

    public init(uid: String, name: String) {
        self.uid = uid
        self.name = name
    }
}

public struct MicrophonePriorityGroup: Equatable {
    public let displayed: MicrophoneIdentity
    public var saved: [MicrophoneIdentity]
    public let isConnected: Bool
}

public enum MicrophonePriorityResolver {
    /// Group saved IDs only for presentation and ordering; no stored identities are deleted.
    /// Names shared by multiple connected devices are never grouped by name.
    public static func groups(priority: [MicrophoneIdentity], connected: [MicrophoneIdentity]) -> [MicrophonePriorityGroup] {
        let byID = Dictionary(connected.map { ($0.uid, $0) }, uniquingKeysWith: { first, _ in first })
        let byName = Dictionary(grouping: connected, by: { $0.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() })
        var result: [MicrophonePriorityGroup] = []
        var indices: [String: Int] = [:]
        for saved in priority {
            let name = saved.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let matches = byName[name] ?? []
            let live = byID[saved.uid] ?? (!name.isEmpty && matches.count == 1 ? matches[0] : nil)
            let displayed = live ?? saved
            if let index = indices[displayed.uid] {
                result[index].saved.append(saved)
            } else {
                indices[displayed.uid] = result.count
                result.append(MicrophonePriorityGroup(displayed: displayed, saved: [saved], isConnected: live != nil))
            }
        }
        return result
    }

    public static func resolve(priority: [MicrophoneIdentity], connected: [MicrophoneIdentity]) -> String? {
        groups(priority: priority, connected: connected).first(where: \.isConnected)?.displayed.uid
    }
}
