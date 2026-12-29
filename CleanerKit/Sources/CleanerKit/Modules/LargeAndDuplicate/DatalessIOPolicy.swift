import Darwin
import Foundation

/// Tells the kernel that this process would rather fail than download a file.
public enum DatalessIOPolicy {
    private static let typeMaterializeDatalessFiles: Int32 = 3
    private static let typeTriggerResolve: Int32 = 5
    private static let scopeProcess: Int32 = 0
    private static let materializeDatalessFilesOff: Int32 = 1
    private static let triggerResolveOff: Int32 = 1

    private static let applied: Bool = {
        let dataless = setiopolicy_np(
            typeMaterializeDatalessFiles,
            scopeProcess,
            materializeDatalessFilesOff
        ) == 0
        let triggers = setiopolicy_np(typeTriggerResolve, scopeProcess, triggerResolveOff) == 0
        if !dataless || !triggers {
            CleanerLog.measurement.error(
                "dataless i/o policy refused: dataless=\(dataless, privacy: .public) triggers=\(triggers, privacy: .public)"
            )
        }
        return dataless && triggers
    }()

    @discardableResult
    public static func apply() -> Bool { applied }
}
