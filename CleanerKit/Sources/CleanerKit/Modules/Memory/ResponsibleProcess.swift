import Darwin

/// Uses the same rule as Activity Monitor to put helpers under their app.
enum ResponsibleProcess {
    private typealias Lookup = @convention(c) (pid_t) -> pid_t

    private static let lookup: Lookup? = {
        guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "responsibility_get_pid_responsible_for_pid")
        else { return nil }
        return unsafeBitCast(symbol, to: Lookup.self)
    }()

    static func pid(for pid: pid_t) -> pid_t {
        guard let lookup else { return pid }
        let responsible = lookup(pid)
        return responsible > 0 ? responsible : pid
    }
}
