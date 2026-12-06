import Foundation
import SkaldCore
import Testing
@testable import Skald

/// An account no real Skald item uses, written before each case and emptied after it.
private let testKeychain = KeychainStore(service: "com.michaelrigart.skald.tests", account: "pipeline-feed-tests")
private let placeholder = "pipeline-feed-test-value"
private let appSources = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appending(path: "Skald")

/// What the feed told the pipeline, with the router the `LiveRouter` held at the moment of each update.
private actor RecordingPipeline: PipelineControl {
    private let liveRouter: LiveRouter
    private(set) var starts = 0
    private(set) var updates: [(settings: Settings, router: EngineRouter)] = []
    private(set) var pauses: [Bool] = []
    private(set) var claudeResets = 0

    init(liveRouter: LiveRouter) {
        self.liveRouter = liveRouter
    }

    func start() {
        starts += 1
    }

    func update(settings: Settings) async {
        updates.append((settings, await liveRouter.current))
    }

    func setPaused(_ paused: Bool) {
        pauses.append(paused)
    }

    func resetClaude() {
        claudeResets += 1
    }
}

private final class RoutedLog {
    private(set) var routers: [EngineRouter] = []

    func record(_ router: EngineRouter) {
        routers.append(router)
    }
}

@Suite(.serialized, .timeLimit(.minutes(1))) struct PipelineFeedTests {
    private static let mail = "com.apple.mail"

    init() throws {
        try testKeychain.write(placeholder)
    }

    private struct Harness {
        let model: SettingsModel
        let liveRouter: LiveRouter
        let recorder: RecordingPipeline
        let feed: PipelineFeed
        let routed = RoutedLog()
    }

    /// A model with Claude typing on, so Mail's Dutch starts out going to Claude.
    private func makeHarness() async throws -> Harness {
        var settings = Settings()
        settings.claudeTyping = true
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("skald-tests-\(UUID().uuidString)", isDirectory: true)
        let model = SettingsModel(settings: settings, store: SettingsStore(directory: directory), keychain: testKeychain, readOnly: false)
        let conditions = { PipelineFeed.Conditions(apple: nil, thermalPaused: false, claudeKeyPresent: model.claudeKeyStored) }
        let liveRouter = LiveRouter(PipelineFeed.router(model.settings, conditions()))
        let recorder = RecordingPipeline(liveRouter: liveRouter)
        let feed = PipelineFeed(model: model, liveRouter: liveRouter, pipeline: recorder, conditions: conditions)
        let harness = Harness(model: model, liveRouter: liveRouter, recorder: recorder, feed: feed)
        feed.onRouted = { [routed = harness.routed] _, router in routed.record(router) }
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
        #expect(await harness.recorder.starts == 1)
        let routed = try #require(harness.routed.routers.last)
        #expect(routed.typing(.nl, app: Self.mail) != .claude)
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
