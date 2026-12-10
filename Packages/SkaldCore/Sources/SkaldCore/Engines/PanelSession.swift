import Foundation

public enum PanelResult: Equatable, Sendable {
    case revised(text: String, edits: [Edit], engine: EngineKind)
    case unavailable(EngineKind, UnavailableReason, alternatives: [EngineKind])
    case failed(EngineFailure)
    /// No paragraph's language could be detected or inherited: the user picks one with `choose`, then runs again.
    case needsLanguage
}

/// One opening of the panel: the captured text, Fix and the rewrites on the routed engine, and Replace.
/// Fix checks each paragraph in its own language with the guard, as checking while typing does; the
/// rewrites skip the guard. A newer run cancels the older one, whose result is then discarded.
public actor PanelSession {
    private static let actions: Set<EngineAction> = [.fix, .clearer, .shorter, .moreFormal, .friendlier]

    private let capture: SelectionCapture?
    private let text: String
    private let detector: any LanguageDetecting
    private let editGuard: EditGuard
    private let oracle: any WordOracle
    private let confirmer: (any EditConfirming)?
    private let engines: [EngineKind: any Engine]
    private let router: LiveRouter
    private let access: (any TextAccess)?
    private let apps: PanelApps
    private let fieldLanguage: Language?

    private var chosenLanguage: Language?
    private var running: Task<PanelResult, Never>?
    private var generation = 0

    public init(
        capture: SelectionCapture?,
        text: String,
        detector: any LanguageDetecting,
        editGuard: EditGuard,
        oracle: any WordOracle,
        confirmer: (any EditConfirming)?,
        engines: [EngineKind: any Engine],
        router: LiveRouter,
        access: (any TextAccess)?,
        apps: PanelApps,
        fieldLanguage: Language? = nil
    ) {
        self.capture = capture
        self.text = text
        self.detector = detector
        self.editGuard = editGuard
        self.oracle = oracle
        self.confirmer = confirmer
        self.engines = engines
        self.router = router
        self.access = access
        self.apps = apps
        self.fieldLanguage = fieldLanguage
    }

    /// True until the user picks a language, when some paragraph's language can't be detected or inherited.
    public func needsLanguage() -> Bool {
        languages(of: PanelText.paragraphs(text)) == nil
    }

    /// The language the user picked for the paragraphs Skald can't detect.
    public func choose(_ language: Language) {
        chosenLanguage = language
    }

    public func run(_ a: EngineAction, on e: EngineKind?) async -> PanelResult {
        running?.cancel()
        generation += 1
        let mine = generation
        let task = Task { await self.perform(a, on: e) }
        running = task
        let result = await withTaskCancellationHandler { await task.value } onCancel: { task.cancel() }
        guard mine == generation, !Task.isCancelled else { return .failed(.cancelled) }
        running = nil
        return result
    }

    /// Writes `revised` over the captured selection, provided its paragraphs still read as captured. No replace
    /// request carries an empty text.
    public func replace(with revised: String) async -> ReplaceOutcome {
        guard let capture, let access else { return .unsupported }
        guard !revised.isEmpty else { return .failed }
        return await access.replace(capture.selection, expected: capture.context, with: revised, in: capture.field)
    }

    // MARK: Running

    private func perform(_ action: EngineAction, on requested: EngineKind?) async -> PanelResult {
        guard Self.actions.contains(action) else { return .failed(.failed) }
        let parts = PanelText.paragraphs(text)
        guard let languages = languages(of: parts) else { return .needsLanguage }
        let kind: EngineKind
        let current = await router.current
        switch current.panel(requested: requested, app: current.panelApp(apps)) {
        case .use(let engine): kind = engine
        case let .unavailable(engine, reason, alternatives): return .unavailable(engine, reason, alternatives: alternatives)
        }
        guard let engine = engines[kind] else { return .failed(.failed) }
        do {
            let revised = action == .fix
                ? try await fix(parts, languages, with: engine, kind: kind)
                : try await rewrite(parts, languages, action, with: engine, kind: kind)
            guard !Task.isCancelled else { return .failed(.cancelled) }
            return .revised(text: revised, edits: TextDiff.edits(from: text, to: revised), engine: kind)
        } catch .unavailable(let reason) {
            let current = await router.current
            return .unavailable(kind, reason, alternatives: current.alternatives(to: kind, app: current.panelApp(apps)))
        } catch {
            return .failed(error)
        }
    }

    private func fix(
        _ parts: [(text: String, separator: String)], _ languages: [Language?], with engine: any Engine, kind: EngineKind
    ) async throws(EngineFailure) -> String {
        var parts = parts
        for (index, language) in languages.enumerated() {
            guard let language else { continue }
            let paragraph = parts[index].text
            let whole = Paragraph(range: TextRange(location: 0, length: paragraph.utf16.count), text: paragraph)
            var fixed = ""
            for chunk in Paragraphs.chunks(whole) {
                fixed += try await fix(chunk.text, language: language, with: engine, kind: kind)
            }
            parts[index].text = fixed
        }
        return PanelText.reassemble(parts)
    }

    /// The chunk with the edits the guard keeps applied; the chunk as it was when the answer is discarded whole.
    private func fix(_ chunk: String, language: Language, with engine: any Engine, kind: EngineKind) async throws(EngineFailure) -> String {
        guard !Task.isCancelled else { throw .cancelled }
        try await stillAllowed(kind)
        let output = try await engine.run(EngineRequest(action: .fix, language: language, text: chunk))
        guard !Task.isCancelled else { throw .cancelled }
        let router = self.router
        let answer = await ModelAnswer.judge(
            output, for: chunk, language: language, editGuard: editGuard, detector: detector, oracle: oracle, confirmer: confirmer
        ) { language in
            guard !Task.isCancelled else { return false }
            return await router.modelAllowed(language)
        }
        guard case .kept(let kept) = answer else { return chunk }
        return Self.applying(kept, to: chunk)
    }

    /// One request for a selection in one language, else one per paragraph in its own language.
    private func rewrite(
        _ parts: [(text: String, separator: String)], _ languages: [Language?], _ action: EngineAction,
        with engine: any Engine, kind: EngineKind
    ) async throws(EngineFailure) -> String {
        var parts = parts
        let written = languages.enumerated().compactMap { index, language in language.map { (index, $0) } }
        guard let first = written.first else { return text }
        if written.allSatisfy({ $0.1 == first.1 }) {
            let (lead, body, trail) = OutputCleaner.edges(of: text)
            return lead + (try await rewrite(body, action, language: first.1, with: engine, kind: kind)) + trail
        }
        for (index, language) in written {
            let (lead, body, trail) = OutputCleaner.edges(of: parts[index].text)
            parts[index].text = lead + (try await rewrite(body, action, language: language, with: engine, kind: kind)) + trail
        }
        return PanelText.reassemble(parts)
    }

    private func rewrite(
        _ body: String, _ action: EngineAction, language: Language, with engine: any Engine, kind: EngineKind
    ) async throws(EngineFailure) -> String {
        guard !Task.isCancelled else { throw .cancelled }
        try await stillAllowed(kind)
        let output = try await engine.run(EngineRequest(action: action, language: language, text: body))
        guard !Task.isCancelled else { throw .cancelled }
        let revised = OutputCleaner.clean(output, input: body)
        guard !revised.isEmpty else { throw .failed }
        return revised
    }

    /// Read before every request, since the app's mode can change while a run is under way.
    private func stillAllowed(_ kind: EngineKind) async throws(EngineFailure) {
        let current = await router.current
        if case .unavailable(_, let reason, _) = current.panel(requested: kind, app: current.panelApp(apps)) { throw .unavailable(reason) }
    }

    // MARK: Languages

    /// Each paragraph's language as checking while typing resolves it (`LanguageDetecting.language(of:field:read:)`),
    /// read around in the selection and, for the last resort, the captured lines; then the user's pick. Nil when some
    /// paragraph has none: Skald never assumes one. Blank paragraphs, which are never sent, have none.
    private func languages(of parts: [(text: String, separator: String)]) -> [Language?]? {
        var offset = 0
        let located: [Paragraph?] = parts.map { part in
            defer { offset += part.text.utf16.count + part.separator.utf16.count }
            guard !Self.isBlank(part.text) else { return nil }
            return Paragraph(range: TextRange(location: offset, length: part.text.utf16.count), text: part.text)
        }
        let read = (paragraphs: located.compactMap { $0 }, text: capture?.context.text ?? text)
        var languages: [Language?] = []
        for paragraph in located {
            guard let paragraph else {
                languages.append(nil)
                continue
            }
            let resolved = detector.language(of: paragraph, field: fieldLanguage, read: read)
            guard let language = resolved ?? chosenLanguage else { return nil }
            languages.append(language)
        }
        return languages
    }

    // MARK: Text

    private static func applying(_ edits: [Edit], to text: String) -> String {
        let result = NSMutableString(string: text)
        for edit in edits.sorted(by: { $0.spliceRange.location > $1.spliceRange.location }) {
            result.replaceCharacters(in: NSRange(location: edit.spliceRange.location, length: edit.spliceRange.length), with: edit.spliceText)
        }
        return result as String
    }

    private static func isBlank(_ text: String) -> Bool {
        text.unicodeScalars.allSatisfy(\.properties.isWhitespace)
    }
}
