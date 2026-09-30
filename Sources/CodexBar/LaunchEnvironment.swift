import Foundation

enum LaunchEnvironment {
    /// An app opened from Finder gets launchd's minimal PATH, which lacks `codex`, `node`, and `bunx`.
    /// A terminal launch already has the right PATH, and the verify skill relies on overriding it.
    static func adoptLoginShellPathIfBundled() {
        guard Bundle.main.bundleURL.pathExtension == "app" else { return }
        setenv("PATH", mergedPath(
            shell: loginShellPath(),
            current: ProcessInfo.processInfo.environment["PATH"] ?? "",
            home: FileManager.default.homeDirectoryForCurrentUser.path
        ), 1)
    }

    static func mergedPath(shell: String?, current: String, home: String) -> String {
        let knownToolFolders = ["/opt/homebrew/bin", "/usr/local/bin", "\(home)/.bun/bin", "\(home)/.local/bin"]
        var seen = Set<String>()
        return ((shell ?? "").split(separator: ":").map(String.init)
            + current.split(separator: ":").map(String.init)
            + knownToolFolders)
            .filter { !$0.isEmpty && seen.insert($0).inserted }
            .joined(separator: ":")
    }

    /// Interactive login, so both `.zprofile` and `.zshrc` (where installers like Bun add PATH entries) apply.
    private static func loginShellPath() -> String? {
        let marker = "__CODEX_BAR_PATH__"
        let shell = ProcessInfo.processInfo.environment["SHELL"] ?? "/bin/zsh"
        guard
            let result = runProcessSync(
                URL(fileURLWithPath: shell),
                arguments: ["-l", "-i", "-c", "printf '\(marker)%s' \"$PATH\""],
                timeout: 5
            ),
            result.status == 0,
            let output = String(data: result.output, encoding: .utf8),
            let range = output.range(of: marker)
        else { return nil }
        return String(output[range.upperBound...])
    }
}
