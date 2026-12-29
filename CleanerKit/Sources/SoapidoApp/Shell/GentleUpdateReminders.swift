import Foundation
import Sparkle

@MainActor
final class GentleUpdateReminders: NSObject, SPUStandardUserDriverDelegate {
    weak var updater: AppUpdater?

    @objc(supportsGentleScheduledUpdateReminders)
    nonisolated var supportsGentleScheduledUpdateReminders: Bool { true }

    @objc(standardUserDriverWillHandleShowingUpdate:forUpdate:state:)
    nonisolated func standardUserDriverWillHandleShowingUpdate(
        _ handleShowingUpdate: Bool,
        forUpdate update: SUAppcastItem,
        state: SPUUserUpdateState
    ) {
        let version = update.displayVersionString
        let userInitiated = state.userInitiated
        MainActor.assumeIsolated {
            updater?.updateWillShow(version: version, userInitiated: userInitiated)
        }
    }

    @objc(standardUserDriverDidReceiveUserAttentionForUpdate:)
    nonisolated func standardUserDriverDidReceiveUserAttention(forUpdate update: SUAppcastItem) {
        MainActor.assumeIsolated { updater?.waitingUpdateSeen() }
    }

    @objc(standardUserDriverWillFinishUpdateSession)
    nonisolated func standardUserDriverWillFinishUpdateSession() {
        MainActor.assumeIsolated { updater?.waitingUpdateSeen() }
    }
}
