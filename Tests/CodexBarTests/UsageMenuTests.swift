import Testing
@testable import CodexBar

@Test @MainActor func statusTitleShowsBothCompactResetCountdowns() {
    #expect(UsageMenu.statusTitle(
        primaryRemaining: 13,
        secondaryRemaining: 30,
        primaryResetCountdown: "4h 25m",
        secondaryResetCountdown: "1d 7h",
        hasSnapshot: true,
        hasFailure: false,
        isStale: false
    ) == "13% (4h 25m) · 30% (1d 7h)")
}
