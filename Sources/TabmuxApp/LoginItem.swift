import ServiceManagement

/// Opens tabmux when you log in.
final class LoginItem: ObservableObject {
    @Published private(set) var isOn = SMAppService.mainApp.status == .enabled

    /// It can also be changed in System Settings.
    func refresh() {
        isOn = SMAppService.mainApp.status == .enabled
    }

    func set(_ on: Bool) {
        try? on ? SMAppService.mainApp.register() : SMAppService.mainApp.unregister()
        // Once turned off in System Settings, it can only be turned on there.
        if on, SMAppService.mainApp.status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
        refresh()
    }
}
