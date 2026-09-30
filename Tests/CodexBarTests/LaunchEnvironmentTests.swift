import Testing
@testable import CodexBar

@Test func bundledPathPutsTheLoginShellFirstAndAddsKnownToolFolders() {
    let merged = LaunchEnvironment.mergedPath(
        shell: "/Users/me/.local/bin:/opt/homebrew/bin:/usr/bin",
        current: "/usr/bin:/bin",
        home: "/Users/me"
    )

    #expect(merged == [
        "/Users/me/.local/bin", "/opt/homebrew/bin", "/usr/bin", "/bin",
        "/usr/local/bin", "/Users/me/.bun/bin",
    ].joined(separator: ":"))
}

@Test func bundledPathFallsBackToKnownToolFoldersWithoutALoginShell() {
    #expect(LaunchEnvironment.mergedPath(shell: nil, current: "/usr/bin:/bin", home: "/Users/me") == [
        "/usr/bin", "/bin", "/opt/homebrew/bin", "/usr/local/bin", "/Users/me/.bun/bin", "/Users/me/.local/bin",
    ].joined(separator: ":"))
}
