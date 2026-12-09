import Foundation
import SkaldCore
import Testing
@testable import Skald

/// An account no real Skald item uses, written before each case and emptied after it.
private let testKeychain = KeychainStore(service: "com.michaelrigart.skald.tests", account: "pipeline-feed-tests")
private let placeholder = "pipeline-feed-test-value"
private let appSources = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appending(path: "Skald")

/// What the feed told the pipeline, with the router the `LiveRouter` held, and the starts seen, at the moment of each update.
private actor RecordingPipeline: PipelineControl {
    private let liveRouter: LiveRouter
    private(set) var starts = 0
    private(set) var updates: [(settings: Settings, router: EngineRouter, startsSeen: Int)] = []
    private(set) var pauses: [Bool] = []
    private(set) var claudeResets = 0

    init(liveRouter: LiveRouter) {
        self.liveRouter = liveRouter
    }

    func start() {
        starts += 1
    }

    func update(settings: Settings) async {
        let startsSeen = starts
        updates.append((settings, await liveRouter.current, startsSeen))
    }

    func setPaused(_ paused: Bool) {
        pauses.append(paused)
    }

    func resetClaude() {
        claudeResets += 1
    }
}

/// The conditions the feed reads, which a case can change.
private final class ConditionsBox {
    var apple: UnavailableReason?
    var thermalPaused = false
}

/// What the feed told its owner, in the order it did.
private final class OwnerLog {
    enum Event { case settingsChanged, routed }

    private(set) var events: [Event] = []
    private(set) var changes: [(settings: Settings, previous: Settings)] = []
    private(set) var routers: [EngineRouter] = []

    func settingsChanged(_ settings: Settings, previous: Settings) {
        events.append(.settingsChanged)
        changes.append((settings, previous))
    }

    func routed(_ router: EngineRouter) {
        events.append(.routed)
        routers.append(router)
    }
}

@Suite(.serialized, .timeLimit(.minutes(1))) struct PipelineFeedTests {
    private static let mail = "com.apple.mail"

    private struct Harness {
        let model: SettingsModel
        let liveRouter: LiveRouter
        let recorder: RecordingPipeline
        let feed: PipelineFeed
        let owner = OwnerLog()
        let box: ConditionsBox
    }

    /// A model with Claude typing on, so Mail's Dutch starts out going to Claude. Writes the test Keychain item;
    /// the caller deletes it.
    private func makeHarness() async throws -> Harness {
        try testKeychain.write(placeholder)
        var settings = Settings()
        settings.claudeTyping = true
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("skald-tests-\(UUID().uuidString)", isDirectory: true)
        let model = SettingsModel(settings: settings, store: SettingsStore(directory: directory), keychain: testKeychain, readOnly: false)
        let box = ConditionsBox()
        let conditions = { PipelineFeed.Conditions(apple: box.apple, thermalPaused: box.thermalPaused, claudeKeyPresent: model.claudeKeyStored) }
        let liveRouter = LiveRouter(PipelineFeed.router(model.settings, conditions()))
        let recorder = RecordingPipeline(liveRouter: liveRouter)
        let feed = PipelineFeed(model: model, liveRouter: liveRouter, pipeline: recorder, conditions: conditions)
        let harness = Harness(model: model, liveRouter: liveRouter, recorder: recorder, feed: feed, box: box)
        feed.onSettingsChange = { [owner = harness.owner] settings, previous in owner.settingsChanged(settings, previous: previous) }
        feed.onRouted = { [owner = harness.owner] _, router in owner.routed(router) }
        try #require(await liveRouter.current.typing(.nl, app: Self.mail) == .claude)
        return harness
    }

    @Test func keepingAnAppOnThisMacReroutesItsDutchOnDeviceBeforeThePipelineHearsOfIt() async throws {
        defer { try? testKeychain.delete() }
        let harness = try await makeHarness()
        harness.model.setApp(Self.mail, mode: .thisMacOnly)
        harness.feed.stop()
        await harness.feed.drained()
        let update = try #require(await harness.recorder.updates.last)
        #expect(update.settings.appOverrides == [Self.mail: .thisMacOnly])
        #expect(update.router.typing(.nl, app: Self.mail) != .claude)
        #expect(update.router.typing(.nl, app: Self.mail) == update.router.onDevice(.nl))
        #expect(await harness.liveRouter.current.typing(.nl, app: Self.mail) == update.router.onDevice(.nl))
        #expect(update.startsSeen == 1)
        let routed = try #require(harness.owner.routers.last)
        #expect(routed.typing(.nl, app: Self.mail) != .claude)
        let change = try #require(harness.owner.changes.last)
        #expect(change.previous.appOverrides.isEmpty)
        #expect(change.settings.appOverrides == [Self.mail: .thisMacOnly])
        #expect(harness.owner.events == [.settingsChanged, .routed])
    }

    @Test func turningClaudeTypingOffLeavesTheRoutedLanguagesEmpty() async throws {
        defer { try? testKeychain.delete() }
        let harness = try await makeHarness()
        harness.model.setClaudeTyping(false)
        harness.feed.stop()
        await harness.feed.drained()
        let update = try #require(await harness.recorder.updates.last)
        #expect(update.settings.claudeTyping == false)
        #expect(update.router.claudeTypingLanguages.isEmpty)
        #expect(await harness.liveRouter.current.claudeTypingLanguages.isEmpty)
    }

    @Test func aRerouteWritesTheConditionsItReadToTheModel() async throws {
        defer { try? testKeychain.delete() }
        let harness = try await makeHarness()
        harness.box.apple = .deviceNotEligible
        harness.box.thermalPaused = true
        harness.feed.reroute()
        harness.feed.stop()
        await harness.feed.drained()
        #expect(harness.model.appleUnavailable == .deviceNotEligible)
        #expect(harness.model.thermalPaused)
        let update = try #require(await harness.recorder.updates.last)
        #expect(update.router.onDevice(.nl) == .spellingOnly(.deviceNotEligible))
    }

    @Test func aChangedClaudeKeyResetsTheClaudeBackoffOnce() async throws {
        defer { try? testKeychain.delete() }
        let harness = try await makeHarness()
        harness.model.saveClaudeKey("\(placeholder)-again")
        harness.feed.stop()
        await harness.feed.drained()
        #expect(await harness.recorder.claudeResets == 1)
    }

    @Test func onlyThePipelineFeedBindsTheModelsChangeHooks() throws {
        let walk = try #require(FileManager.default.enumerator(at: appSources, includingPropertiesForKeys: nil))
        var binders: Set<String> = []
        var scanned = 0
        for case let url as URL in walk where url.pathExtension == "swift" {
            scanned += 1
            let source = try String(contentsOf: url, encoding: .utf8)
            if source.contains("onChange =") || source.contains("onClaudeKeyChange =") { binders.insert(url.lastPathComponent) }
        }
        #expect(scanned > 20)
        #expect(binders == ["PipelineFeed.swift"], "files assigning the model's change hooks: \(binders)")
    }
}
