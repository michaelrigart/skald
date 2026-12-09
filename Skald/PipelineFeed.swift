import SkaldCore

/// What the feed asks of the check pipeline.
nonisolated protocol PipelineControl: Sendable {
    func start() async
    func update(settings: Settings) async
    func setPaused(_ paused: Bool) async
    func resetClaude() async
}

extension CheckPipeline: PipelineControl {}

/// Keeps the pipeline in step with the settings: every change, and every `reroute()` for a changed condition,
/// sets a fresh router on `liveRouter`, then hands the settings to the pipeline, in that order. The feed alone
/// binds the model's change hooks, since each is a single slot.
final class PipelineFeed {
    struct Conditions {
        let apple: UnavailableReason?
        let thermalPaused: Bool
        let claudeKeyPresent: Bool
    }

    private enum Command: Sendable {
        case route(EngineRouter, Settings)
        case pause(Bool)
        case claudeKeyChanged
    }

    /// What else a settings change affects, called with the new settings and the ones before, ahead of the reroute.
    var onSettingsChange: ((_ settings: Settings, _ previous: Settings) -> Void)?
    /// Called after each reroute with the conditions read and the router built.
    var onRouted: ((Conditions, EngineRouter) -> Void)?

    private let model: SettingsModel
    private let conditions: () -> Conditions
    private let commands: AsyncStream<Command>.Continuation
    private let consumer: Task<Void, Never>
    private var applied: Settings

    static func router(_ settings: Settings, _ conditions: Conditions) -> EngineRouter {
        EngineRouter(
            settings: settings, appleAvailability: conditions.apple,
            thermalPaused: conditions.thermalPaused, claudeKeyPresent: conditions.claudeKeyPresent
        )
    }

    init(model: SettingsModel, liveRouter: LiveRouter, pipeline: some PipelineControl, conditions: @escaping () -> Conditions) {
        self.model = model
        self.conditions = conditions
        applied = model.settings
        let (stream, continuation) = AsyncStream.makeStream(of: Command.self)
        commands = continuation
        consumer = Task {
            await pipeline.start()
            for await command in stream {
                switch command {
                case let .route(router, settings):
                    await liveRouter.set(router)
                    await pipeline.update(settings: settings)
                case let .pause(paused):
                    await pipeline.setPaused(paused)
                case .claudeKeyChanged:
                    await pipeline.resetClaude()
                }
            }
        }
        model.onChange = { [weak self] in self?.settingsChanged($0) }
        model.onClaudeKeyChange = { [weak self] in self?.commands.yield(.claudeKeyChanged) }
    }

    func reroute() {
        let conditions = conditions()
        model.appleUnavailable = conditions.apple
        model.thermalPaused = conditions.thermalPaused
        let router = Self.router(model.settings, conditions)
        commands.yield(.route(router, model.settings))
        onRouted?(conditions, router)
    }

    func pause(_ paused: Bool) {
        commands.yield(.pause(paused))
    }

    /// Finishes the command stream; what is already queued still runs.
    func stop() {
        commands.finish()
    }

    /// Returns once the consumer has run every queued command, which needs `stop()` first.
    func drained() async {
        await consumer.value
    }

    private func settingsChanged(_ settings: Settings) {
        let previous = applied
        applied = settings
        onSettingsChange?(settings, previous)
        reroute()
    }
}
