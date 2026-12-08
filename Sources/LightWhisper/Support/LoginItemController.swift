import Foundation
import ServiceManagement

@MainActor
final class LoginItemController: ObservableObject {
    @Published private(set) var startsAtLogin: Bool = false
    @Published private(set) var statusMessage: String?

    init() {
        refresh()
    }

    func refresh() {
        startsAtLogin = SMAppService.mainApp.status == .enabled
    }

    func setStartsAtLogin(_ enabled: Bool) {
        do {
            if enabled {
                if SMAppService.mainApp.status != .enabled {
                    try SMAppService.mainApp.register()
                }
            } else {
                if SMAppService.mainApp.status == .enabled {
                    try SMAppService.mainApp.unregister()
                }
            }

            statusMessage = nil
            refresh()
        } catch {
            refresh()
            statusMessage = "Could not update Start at Login: \(error.localizedDescription)"
        }
    }

    func toggleStartsAtLogin() {
        setStartsAtLogin(!startsAtLogin)
    }
}
