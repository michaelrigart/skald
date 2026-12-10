import SkaldCore
import struct SkaldCore.TextRange
import Testing
@testable import Skald

private let chat = "com.example.chat"
private let notes = "com.example.notes"

private func router(keeping kept: [String]) -> EngineRouter {
    var settings = Settings()
    for app in kept { settings.appOverrides[app] = .thisMacOnly }
    return EngineRouter(settings: settings, appleAvailability: nil, thermalPaused: false, claudeKeyPresent: true)
}

private let capture = SelectionCapture(
    field: FieldID(app: notes, token: "1"), selection: TextRange(location: 0, length: 3), selectedText: "teh",
    context: ExpectedText(range: TextRange(location: 0, length: 7), text: "teh cat")
)

struct PanelPolicyTests {
    @Test func theCapturedAppsPolicyReachesTheOpeningPanel() {
        let policy = PanelPolicy.make(frontmost: chat, capture: capture, router: router(keeping: [notes]))
        #expect(policy.apps == PanelApps(frontmost: chat, captured: notes))
        #expect(policy.picker == [.thisMac])
        #expect(policy.defaultEngine == .thisMac)
        #expect(policy.keptApp == notes)
    }

    @Test func withoutACaptureTheFrontmostAppsPolicyApplies() {
        let open = PanelPolicy.make(frontmost: chat, capture: nil, router: router(keeping: [notes]))
        #expect(open.picker == [.thisMac, .claude])
        #expect(open.keptApp == nil)

        let kept = PanelPolicy.make(frontmost: chat, capture: nil, router: router(keeping: [chat]))
        #expect(kept.picker == [.thisMac])
        #expect(kept.keptApp == chat)
    }

    @Test func theFrontmostAppsPolicyReachesAPanelOnAFieldOfAnOnApp() {
        let policy = PanelPolicy.make(frontmost: chat, capture: capture, router: router(keeping: [chat]))
        #expect(policy.picker == [.thisMac])
        #expect(policy.defaultEngine == .thisMac)
        #expect(policy.keptApp == chat)
    }
}
