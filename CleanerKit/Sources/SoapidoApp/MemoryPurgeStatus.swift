import CleanerKit

enum MemoryPurgeStatus: Equatable {
    case idle
    case working
    case needsApproval
    case unavailable
    case freed(PurgeResult)
    case failed(String)
}
