import os

public enum CleanerLog {
    static let subsystem = "com.canberkcakmak.soapido"

    public static let measurement = Logger(subsystem: subsystem, category: "measurement")
    public static let removal = Logger(subsystem: subsystem, category: "removal")
    public static let memory = Logger(subsystem: subsystem, category: "memory")
    public static let app = Logger(subsystem: subsystem, category: "app")
}
