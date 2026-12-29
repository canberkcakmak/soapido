import Foundation

public enum CommandRedaction {
    static let secretFlags: Set<String> = [
        "--token", "--password", "--passwd", "--pass", "--secret", "--api-key",
        "--apikey", "--auth", "--auth-token", "--access-token", "--refresh-token",
        "--client-secret", "--key", "--private-key", "--credential", "--credentials",
        "-p", "-P",
    ]

    public static func display(_ command: [String]) -> String {
        redacted(command, placeholder: L("startup.runs.redacted")).joined(separator: " ")
    }

    static func redacted(_ command: [String], placeholder: String) -> [String] {
        var output: [String] = []
        var hideNext = false
        for element in command {
            if hideNext {
                output.append(placeholder)
                hideNext = false
                continue
            }
            if let equals = element.firstIndex(of: "="),
               element.hasPrefix("-"),
               secretFlags.contains(String(element[element.startIndex..<equals])) {
                output.append(String(element[element.startIndex...equals]) + placeholder)
                continue
            }
            output.append(element)
            hideNext = secretFlags.contains(element)
        }
        return output
    }
}
