import Foundation
import IOKit.hid

final class PermissionService: PermissionServicing {
    func checkInputMonitoring() -> IOHIDAccessType {
        IOHIDCheckAccess(kIOHIDRequestTypeListenEvent)
    }

    /// IOHIDRequestAccess waits for the answer, so it must not run on the main
    /// thread. The permission poll picks the answer up.
    func requestInputMonitoring() {
        DispatchQueue.global(qos: .userInitiated).async {
            _ = IOHIDRequestAccess(kIOHIDRequestTypeListenEvent)
        }
    }

    var isGranted: Bool {
        checkInputMonitoring() == kIOHIDAccessTypeGranted
    }
}
