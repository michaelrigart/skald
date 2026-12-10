import Foundation
import Testing
@testable import SkaldCore
import SkaldCoreTestSupport
import struct SkaldCore.Issue
import struct SkaldCore.TextRange

private typealias Rig = PipelineRig
private let fieldA = PipelineRig.fieldA
private let fieldB = PipelineRig.fieldB

private let flew = "We flew to teh office in paris yesterday"
private let talos = "Talos is down again since this morning"

private func makeSettings(typing: Bool = true, model: Bool = true, neverTouch: [String] = []) -> Settings {
    PipelineRig.makeSettings(typing: typing, model: model, neverTouch: neverTouch)
}

private func engineRouter(_ settings: Settings, apple: UnavailableReason? = nil) -> EngineRouter {
    PipelineRig.engineRouter(settings, apple: apple)
}

/// About 1,000 UTF-16 units ending a sentence, so two of them never share a 1,200-unit chunk.
private func sentence(_ name: String) -> String {
    "The \(name) part has teh fix and " + String(repeating: "more plain words here and ", count: 38) + "done."
}

private func chunkTexts(_ text: String) -> [String] {
    Paragraphs.chunks(Paragraph(range: TextRange(location: 0, length: text.utf16.count), text: text)).map(\.text)
}

/// Lines of an earlier thread, at least `units` UTF-16 units long, ending with a line break.
private func thread(_ units: Int) -> String {
    let line = "Earlier message line in the thread.\n"
    return String(repeating: line, count: units / line.utf16.count + 1)
}

/// Holds the first route lookup for a language until released.
private actor RouteHold {
    private let language: Language
    private var gate = CallGate(closed: true)

    init(_ language: Language) {
        self.language = language
    }

    func arrive(_ asked: Language) async {
        guard asked == language else { return }
        let index = gate.arrive()
        if index == 0, gate.mustWait(0) {
            await withCheckedContinuation { gate.hold(0, $0) }
        }
    }

    func waitForLookup() async {
        let id = UUID()
        await withTaskCancellationHandler {
            await withCheckedContinuation { gate.wait(id, for: 1, $0) }
        } onCancel: {
            Task { await self.stopWaiting(id) }
        }
    }

    private func stopWaiting(_ id: UUID) {
        gate.stopWaiting(id)
    }

    func release() {
        gate.release(0)
    }
}

private func next(
    _ iterator: inout AsyncStream<IssueSnapshot>.Iterator,
    where matches: (IssueSnapshot) -> Bool
) async -> IssueSnapshot? {
    await PipelineRig.next(&iterator, where: matches)
}

@Suite(.timeLimit(.minutes(1)))
struct CheckPipelineTests {
    // MARK: Checking while typing

    @Test func aTypedParagraphShowsSpellingAfterThePauseThenModelIssues() async throws {
        let rig = Rig(makeSettings(), engine: .correcting(["teh": "the", "paris": "Paris"], gated: true))
        var published = rig.pipeline.issues.makeAsyncIterator()
        await rig.access.set(flew, caret: 3, in: fieldA)
        await rig.pipeline.start()

        rig.access.send(.focused(fieldA))
        await rig.clock.waitForSleepCalls(1)
        rig.access.send(.edited(fieldA))
        await rig.clock.waitForSleepCalls(2)
        rig.clock.advance(by: .milliseconds(699))
        await rig.pipeline.drain()
        #expect(await rig.access.reads == 0)

        rig.clock.advance(by: .milliseconds(1))
        await rig.engine.waitForRequests(1)
        let spelling = try #require(await published.next())
        #expect(spelling.field == fieldA)
        #expect(spelling.issues.map(\.word) == ["teh"])
        #expect(spelling.issues.map(\.source) == [.spelling])
        #expect(spelling.issues.map(\.edit.replacement) == ["the"])
        let request = try #require(await rig.engine.requests.first)
        #expect(request.action == .check)
        #expect(request.language == .en)
        #expect(request.text == flew)

        await rig.engine.open()
        await rig.pipeline.drain()
        let model = try #require(await published.next())
        #expect(model.issues.filter { $0.source == .spelling }.map(\.word) == ["teh"])
        #expect(model.issues.filter { $0.source == .model }.map(\.word) == ["teh", "paris"])
        #expect(model.issues.filter { $0.source == .model }.map(\.edit.replacement) == ["the", "Paris"])
        #expect(await rig.confirmer.asked == ["paris"])
        #expect(await rig.access.reads == 1)
    }

    @Test func tenEditsCostOneWindowedReadOfASixtyThousandUnitField() async {
        let paragraph = "We flew to teh office yesterday"
        let before = thread(30_000)
        let text = before + paragraph + "\n" + thread(30_000)
        #expect(text.utf16.count > 60_000)
        let rig = Rig(makeSettings())
        await rig.focus(text, caret: before.utf16.count + 3)

        for _ in 0..<10 {
            await rig.pipeline.receive(.edited(fieldA))
            rig.clock.advance(by: .milliseconds(50))
        }
        await rig.pipeline.drain()
        #expect(await rig.access.reads == 0)

        rig.clock.advance(by: .milliseconds(650))
        await rig.pipeline.drain()
        #expect(await rig.access.reads == 1)
        #expect(await rig.spelling.texts == [paragraph])
        #expect(await rig.engine.texts == [paragraph])
        #expect(await rig.visible().map(\.fieldRange.location) == [before.utf16.count + 11, before.utf16.count + 11])
    }

    // MARK: Stale reads

    private static let fixed = "We flew to the office in paris yesterday"

    /// Starts a read of `flew` and holds it, so the field can change before the read's answer arrives.
    private func holdARead(_ rig: Rig) async {
        await rig.access.holdSnapshots()
        await rig.focus(flew)
        rig.pass()
        await rig.access.waitForSnapshots(1)
    }

    /// Releases the held read with its old text, then lets the newer event's read run.
    private func releaseTheOldReadAndCheckAgain(_ rig: Rig) async {
        await rig.access.releaseSnapshot(0)
        await rig.pipeline.drain()
        await rig.access.stopHoldingSnapshots()
        await rig.check()
    }

    @Test func aReadAnsweredAfterAnEditIsDiscardedAndTheNextReadIsChecked() async {
        let rig = Rig(makeSettings())
        await holdARead(rig)
        await rig.access.set(Self.fixed, caret: 0, in: fieldA)
        await rig.pipeline.receive(.edited(fieldA))
        await releaseTheOldReadAndCheckAgain(rig)

        #expect(await rig.spelling.texts == [Self.fixed])
        #expect(await rig.engine.texts == [Self.fixed])
        #expect(await rig.visible().isEmpty)
    }

    @Test func aReadAnsweredAfterFocusWentAwayAndCameBackIsDiscarded() async {
        let rig = Rig(makeSettings())
        await holdARead(rig)
        await rig.pipeline.receive(.focused(fieldB))
        await rig.access.set(Self.fixed, caret: 0, in: fieldA)
        await rig.pipeline.receive(.focused(fieldA))
        await releaseTheOldReadAndCheckAgain(rig)

        #expect(await rig.spelling.texts == [Self.fixed])
        #expect(await rig.engine.texts == [Self.fixed])
    }

    /// An update that neither rechecks nor stops a check re-arms nothing of its own, so the read it made stale is
    /// taken again after the pause.
    @Test func aReadMadeStaleByAPlainUpdateIsTakenAgain() async {
        let settings = makeSettings()
        let rig = Rig(settings)
        await holdARead(rig)
        var neverTouch = settings
        neverTouch.addNeverTouch("Talos")
        await rig.update(neverTouch)
        await releaseTheOldReadAndCheckAgain(rig)

        #expect(await rig.access.reads == 2)
        #expect(await rig.spelling.texts == [flew])
        #expect(await Set(rig.visible().map(\.word)) == ["teh"])
    }

    @Test func textChangedDuringTheModelCheckDropsItsResult() async {
        let first = "We flew to teh office yesterday"
        let second = "We drove to teh depot today"
        let rig = Rig(makeSettings(), engine: .correcting(["teh": "the"], gated: true))
        await rig.focus(first)
        rig.pass()
        await rig.engine.waitForRequests(1)

        await rig.access.set(second, caret: 3, in: fieldA)
        await rig.pipeline.receive(.edited(fieldA))
        rig.pass()
        await rig.engine.waitForRequests(2)
        await rig.engine.release(0)
        await rig.engine.release(1)
        await rig.pipeline.drain()

        #expect(await rig.engine.texts == [first, second])
        #expect(await rig.engine.cancelled == [0])
        #expect(await rig.modelIssues().map(\.parent.text) == [second])
        #expect(await rig.visible().allSatisfy { $0.parent.text == second })
    }

    @Test func typingChecksOffForDutchSkipsSpellingAndTheModel() async {
        var settings = makeSettings()
        settings.typingChecks[.nl] = false
        let rig = Rig(settings, misspellings: ["gedownloaded": "gedownload"])
        await rig.focus("Ik heb de nieuwe versie gedownloaded")
        await rig.check()

        #expect(await rig.spelling.calls.isEmpty)
        #expect(await rig.engine.requests.isEmpty)
        #expect(await rig.visible().isEmpty)
    }

    @Test func aFieldKeepsItsLastConfidentLanguageAcrossFocusChanges() async {
        let rig = Rig(makeSettings(), misspellings: ["gedownloaded": "gedownload"])
        await rig.focus("Ik heb de nieuwe versie gedownloaded")
        #expect(await rig.pipeline.lastConfidentLanguage(for: fieldA) == nil)
        await rig.check()
        #expect(await rig.pipeline.lastConfidentLanguage(for: fieldA) == .nl)
        #expect(await rig.pipeline.lastConfidentLanguage(for: fieldB) == nil)
        await rig.pipeline.receive(.focused(nil))
        await rig.pipeline.receive(.focused(fieldB))
        #expect(await rig.pipeline.lastConfidentLanguage(for: fieldA) == .nl)
        #expect(await rig.pipeline.lastConfidentLanguage(for: fieldB) == nil)
    }

    @Test func aShortParagraphInheritsItsOwnFieldsLanguageAfterAnAppSwitch() async {
        let rig = Rig(makeSettings(), misspellings: ["gedownloaded": "gedownload", "morgn": "morgen"])
        await rig.focus("Ik heb de nieuwe versie gedownloaded")
        await rig.check()
        await rig.pipeline.receive(.focused(nil))
        await rig.access.set("Thanks for the review of the doc", caret: 0, in: fieldB)
        await rig.pipeline.receive(.focused(fieldB))
        await rig.check()
        #expect(await rig.pipeline.lastConfidentLanguage(for: fieldB) == .en)

        await rig.focus("tot morgn")
        await rig.check()
        #expect(await rig.spelling.calls.last?.language == .nl)
    }

    /// After a relaunch no field has a language yet: a short paragraph typed beside longer text took none and went unchecked.
    @Test func aShortParagraphInAFreshFieldTakesTheLanguageOfTheParagraphAboveIt() async {
        let rig = Rig(makeSettings(), misspellings: ["morgn": "morgen"])
        let text = "Ik heb de nieuwe versie gedownloaded.\n\ntot morgn"
        await rig.focus(text, caret: text.utf16.count)
        await rig.check()

        #expect(await rig.spelling.calls.count == 2)
        #expect(await rig.spelling.calls(of: "tot morgn").map(\.language) == [.nl])
        #expect(await rig.pipeline.lastConfidentLanguage(for: fieldA) == .nl)
    }

    /// Mixed text can detect as one language throughout: Notes scored a mostly English note Dutch, so every short
    /// English line in a fresh field was checked as Dutch.
    @Test func aShortParagraphInAFreshFieldTakesTheLanguageOfTheParagraphAboveItBeforeTheWholeText() async {
        let rig = Rig(makeSettings())
        let text = "Thanks for the review of the doc.\n\nteh end\n\nIk heb de nieuwe versie gedownloaded."
        await rig.focus(text, caret: 42)
        await rig.check()

        #expect(await rig.spelling.calls.count == 3)
        #expect(await rig.spelling.calls(of: "teh end").map(\.language) == [.en])
        #expect(await rig.pipeline.lastConfidentLanguage(for: fieldA) == .en)
    }

    @Test func theNearestParagraphAboveWinsOverAFartherOne() async {
        let rig = Rig(makeSettings())
        let text = "Ik heb de nieuwe versie gedownloaded.\n\nThanks for the review of the doc.\n\nteh end"
        await rig.focus(text, caret: text.utf16.count)
        await rig.check()

        #expect(await rig.spelling.calls.count == 3)
        #expect(await rig.spelling.calls(of: "teh end").map(\.language) == [.en])
    }

    /// No single paragraph detects, but the whole read does: the last resort before a paragraph goes unchecked.
    @Test func aParagraphNoNeighbourCanPlaceTakesTheLanguageOfTheWholeRead() async {
        let rig = Rig(makeSettings(), misspellings: ["morgn": "morgen"])
        let text = "Hi Jan,\n\nIk heb\n\ntot morgn"
        await rig.focus(text, caret: text.utf16.count)
        await rig.check()

        #expect(await rig.spelling.calls.count == 3)
        #expect(await rig.spelling.calls(of: "tot morgn").map(\.language) == [.nl])
        #expect(await rig.pipeline.lastConfidentLanguage(for: fieldA) == .nl)
    }

    @Test func aShortFirstParagraphInAFreshFieldTakesTheLanguageOfTheParagraphBelowIt() async {
        let rig = Rig(makeSettings())
        let text = "teh title\n\nThanks for the review of the doc.\n\nIk heb de nieuwe versie gedownloaded."
        await rig.focus(text, caret: 9)
        await rig.check()

        #expect(await rig.spelling.calls.count == 3)
        #expect(await rig.spelling.calls(of: "teh title").map(\.language) == [.en])
    }

    @Test func aShortParagraphAloneInAFreshFieldStaysUnchecked() async {
        let rig = Rig(makeSettings(), misspellings: ["morgn": "morgen"])
        await rig.focus("tot morgn", caret: 9)
        await rig.check()

        #expect(await rig.spelling.calls.isEmpty)
        #expect(await rig.pipeline.lastConfidentLanguage(for: fieldA) == nil)
    }

    @Test func onlyTheNewestTwentyFieldsKeepTheirLanguage() {
        var languages = FieldLanguages()
        let fields = (0...20).map { FieldID(app: "com.example.mail", token: "\($0)") }
        for field in fields { languages[field] = .fr }
        #expect(languages[fields[0]] == nil)
        #expect(languages[fields[1]] == .fr)
        languages[fields[1]] = .nl
        languages[FieldID(app: "com.example.mail", token: "new")] = .en
        #expect(languages[fields[1]] == .nl)
        #expect(languages[fields[2]] == nil)
    }

    @Test func anUnavailableAppleRouterCancelsTheSuspendedModelCheck() async {
        let settings = makeSettings()
        let rig = Rig(settings, engine: .correcting(["teh": "the", "paris": "Paris"], gated: true))
        await rig.focus(flew)
        rig.pass()
        await rig.engine.waitForRequests(1)

        await rig.update(settings, apple: .appleIntelligenceOff)
        await rig.engine.open()
        await rig.pipeline.drain()

        #expect(await rig.engine.cancelled == [0])
        #expect(await rig.visible().map(\.source) == [.spelling])
        #expect(await rig.visible().map(\.word) == ["teh"])
        #expect(await rig.confirmer.asked.isEmpty)
    }

    @Test func noConfirmationIsAskedOnceTheRouteLeavesTheModel() async {
        let settings = makeSettings()
        let rig = Rig(settings, engine: .correcting(["teh": "the", "paris": "Paris"]), oracleGated: true)
        await rig.focus(flew)
        rig.pass()
        await rig.oracle.waitForCalls(1)
        await rig.oracle.release(0)
        await rig.oracle.waitForCalls(2)

        await rig.router.set(engineRouter(settings, apple: .appleIntelligenceOff))
        await rig.oracle.open()
        await rig.pipeline.drain()

        #expect(await rig.confirmer.asked.isEmpty)
        #expect(await rig.engine.requests.count == 1)
        #expect(await rig.visible().map(\.source) == [.spelling])
    }

    @Test func aThreeChunkParagraphChecksItsChunksOneAfterAnother() async {
        let text = ["alpha", "beta", "gamma"].map(sentence).joined(separator: " ")
        let chunks = chunkTexts(text)
        #expect(chunks.count == 3)
        let rig = Rig(makeSettings(), engine: .correcting(["teh": "the"], gated: true), oracleGated: true)
        var published = rig.pipeline.issues.makeAsyncIterator()
        await rig.focus(text)
        rig.pass()
        await rig.oracle.waitForCalls(3)
        await rig.oracle.open()
        _ = await next(&published) { $0.issues.filter { $0.source == .spelling }.count == 3 }

        await rig.engine.waitForRequests(1)
        #expect(await rig.engine.texts == [chunks[0]])
        await rig.engine.release(0)
        _ = await next(&published) { $0.issues.contains { $0.source == .model } }
        await rig.engine.waitForRequests(2)
        #expect(await rig.engine.texts == [chunks[0], chunks[1]])
        await rig.engine.release(1)
        await rig.engine.waitForRequests(3)
        #expect(await rig.engine.texts == chunks)
        await rig.engine.release(2)
        await rig.pipeline.drain()

        #expect(await rig.modelIssues().map(\.key.chunk) == [0, 1, 2])
        #expect(await rig.modelIssues().map(\.chunk.text) == chunks)
    }

    @Test func aResultInAnotherLanguageIsDiscardedWholeAndCountsAsChecked() async {
        let rig = Rig(makeSettings(), engine: FakeEngine { request, _ in
            .success(replacingWords(in: request.text, ["teh": "the"]) + " J'ai")
        })
        await rig.focus(flew)
        await rig.check()
        #expect(await rig.modelIssues().isEmpty)
        #expect(await rig.visible().map(\.source) == [.spelling])

        await rig.recheckAtCaret()
        #expect(await rig.engine.texts == [flew])
    }

    @Test func aDistantParagraphKeepsItsIssuesAndIsNotCheckedAgainWhenUnchanged() async {
        let a = "We flew to teh office yesterday\n"
        let b = "They drove to teh depot today\n"
        let middle = thread(60_000)
        let rig = Rig(makeSettings())
        await rig.focus(a + middle + b, caret: 3)
        await rig.check()

        await rig.access.moveCaret(to: (a + middle).utf16.count + 3, in: fieldA)
        await rig.recheckAtCaret()
        await rig.access.moveCaret(to: 3, in: fieldA)
        await rig.recheckAtCaret()

        let paragraphA = String(a.dropLast())
        let paragraphB = String(b.dropLast())
        #expect(await rig.access.reads == 3)
        #expect(await rig.spelling.texts == [paragraphA, paragraphB])
        #expect(await rig.engine.texts == [paragraphA, paragraphB])
        #expect(await rig.visible().filter { $0.parent.text == paragraphA }.map(\.source) == [.spelling, .model])
        #expect(await rig.visible().filter { $0.parent.text == paragraphB }.count == 2)
    }

    @Test func aDistantParagraphThatChangedMeanwhileIsCheckedAgain() async {
        let a = "We flew to teh office yesterday\n"
        let changed = "We flew to teh office today\n"
        let b = "They drove to teh depot today\n"
        let middle = thread(60_000)
        let rig = Rig(makeSettings())
        await rig.focus(a + middle + b, caret: 3)
        await rig.check()

        await rig.access.set(changed + middle + b, caret: (changed + middle).utf16.count + 3, in: fieldA)
        await rig.recheckAtCaret()
        await rig.access.moveCaret(to: 3, in: fieldA)
        await rig.recheckAtCaret()

        let paragraphA = String(a.dropLast())
        let paragraphChanged = String(changed.dropLast())
        #expect(await rig.spelling.texts.filter { $0 == paragraphChanged }.count == 1)
        #expect(await rig.engine.texts.filter { $0 == paragraphChanged }.count == 1)
        #expect(await rig.visible().filter { $0.parent.text == paragraphA }.isEmpty)
        #expect(await rig.visible().filter { $0.parent.text == paragraphChanged }.map(\.source) == [.spelling, .model])
    }

    // MARK: Spelling the rest of the field in the background

    private static let dutchLine = "Ik heb de nieuwe versie gisteren gedownload."
    private static let englishLine = "Thanks for the review of the doc."
    private static let tehLines = [
        "We flew to teh office yesterday morning",
        "They drove to teh depot today evening",
        "She sent teh report to everyone",
    ]

    @Test func everyParagraphOfAWholeFieldIsSpelledAndOnlyTheCaretsParagraphReachesTheModel() async {
        let text = Self.tehLines.joined(separator: "\n")
        let rig = Rig(makeSettings())
        await rig.focus(text, caret: text.utf16.count)
        await rig.check()

        let spelled = await rig.visible().filter { $0.source == .spelling }
        #expect(spelled.map(\.parent.text) == Self.tehLines)
        #expect(spelled.map(\.word) == ["teh", "teh", "teh"])
        #expect(await rig.engine.texts == [Self.tehLines[2]])
    }

    /// A pass that set the field's language would leave the line typed next in Dutch.
    @Test func aShortLineTypedAtTheCaretAfterTheBackgroundPassIsCheckedInEnglish() async {
        let rig = Rig(makeSettings())
        let text = Self.dutchLine + "\n" + Self.englishLine
        await rig.focus(text, caret: text.utf16.count)
        await rig.check()
        #expect(await rig.spelling.calls(of: Self.dutchLine).map(\.language) == [.nl])

        let typed = text + "\nteh end"
        await rig.access.set(typed, caret: typed.utf16.count, in: fieldA)
        await rig.pipeline.receive(.edited(fieldA))
        await rig.check()
        #expect(await rig.spelling.calls(of: "teh end").map(\.language) == [.en])
    }

    /// The field's language is English here; a line among the Dutch paragraphs is Dutch.
    @Test func aShortLineAmongDutchParagraphsIsSpelledInDutchWhateverTheFieldsLanguage() async {
        let rig = Rig(makeSettings(), misspellings: ["morgn": "morgen"])
        let text = [Self.englishLine, Self.dutchLine, "tot morgn"].joined(separator: "\n")
        await rig.focus(text, caret: 3)
        await rig.check()

        #expect(await rig.spelling.calls(of: "tot morgn").map(\.language) == [.nl])
        #expect(await rig.pipeline.lastConfidentLanguage(for: fieldA) == .en)
    }

    @Test func aBackgroundJobSupersededByTheCaretsVisitEndsWithoutPublishing() async {
        let line = "teh end"
        let text = [Self.dutchLine, line, Self.englishLine].joined(separator: "\n")
        let rig = Rig(makeSettings())
        await rig.spelling.hold(line)
        await rig.focus(text, caret: text.utf16.count)
        rig.pass()
        await rig.spelling.waitForCalls(of: line, 1)
        await rig.engine.waitForRequests(1)

        await rig.access.moveCaret(to: Self.dutchLine.utf16.count + 3, in: fieldA)
        await rig.pipeline.receive(.caretMoved(fieldA))
        rig.pass()
        await rig.engine.waitForRequests(2)
        await rig.spelling.release(line)
        await rig.pipeline.drain()

        let flags = await rig.visible().filter { $0.parent.text == line && $0.source == .spelling }
        #expect(flags.map(\.word) == ["teh"])
        #expect(flags.map(\.language) == [.en])

        let spellingCalls = await rig.spelling.calls.count
        let requests = await rig.engine.requests.count
        await rig.recheckAtCaret()
        #expect(await rig.spelling.calls.count == spellingCalls)
        #expect(await rig.engine.requests.count == requests)
    }

    @Test func aFocusChangeDuringABackgroundLookupDropsTheRestOfThePass() async {
        let text = Self.tehLines.joined(separator: "\n")
        let rig = Rig(makeSettings(model: false), oracleGated: true)
        await rig.focus(text, caret: 3)
        rig.pass()
        await rig.oracle.waitForCalls(2)
        #expect(await rig.spelling.calls.count == 2)

        await rig.pipeline.receive(.focused(fieldB))
        await rig.oracle.open()
        await rig.pipeline.drain()

        #expect(await rig.visible(in: fieldA).isEmpty)
        #expect(await rig.spelling.calls.count == 2)
    }

    @Test func aNeverTouchUpdateMidPassSpellsTheHeldParagraphAgainAndEachOtherOnce() async {
        let settings = makeSettings(model: false)
        let rig = Rig(settings)
        var published = rig.pipeline.issues.makeAsyncIterator()
        let text = Self.tehLines.joined(separator: "\n")
        await rig.spelling.hold(Self.tehLines[1])
        await rig.focus(text, caret: 3)
        rig.pass()
        await rig.spelling.waitForCalls(of: Self.tehLines[1], 1)
        await rig.pipeline.drain(ignoringBackground: true)

        var updated = settings
        updated.addNeverTouch("Pieter")
        await rig.update(updated)
        await rig.access.set("\n" + text, caret: 4, in: fieldA)
        rig.pass()
        _ = await next(&published) { $0.issues.contains { $0.parent.text == Self.tehLines[0] && $0.parent.range.location == 1 } }
        await rig.spelling.release(Self.tehLines[1])
        await rig.pipeline.drain()

        #expect(await rig.spelling.calls(of: Self.tehLines[0]).count == 1)
        #expect(await rig.spelling.calls(of: Self.tehLines[1]).count == 2)
        #expect(await rig.spelling.calls(of: Self.tehLines[2]).count == 1)
    }

    /// A background job of the field left behind is not a caret job: the new field's pass is not started over.
    @Test func anUpdateWhileAnOlderFieldsBackgroundJobIsStillRunningDoesNotRestartTheNewFieldsPass() async {
        let settings = makeSettings(model: false)
        let rig = Rig(settings)
        var published = rig.pipeline.issues.makeAsyncIterator()
        let held = Self.tehLines[1]
        let inB = [Self.englishLine, Self.tehLines[2]]
        await rig.spelling.hold(held)
        await rig.access.set(inB.joined(separator: "\n"), caret: 3, in: fieldB)
        await rig.focus([Self.tehLines[0], held].joined(separator: "\n"), caret: 3)
        rig.pass()
        await rig.spelling.waitForCalls(of: held, 1)

        await rig.pipeline.receive(.focused(fieldB))
        rig.pass()
        _ = await next(&published) { $0.field == fieldB && $0.issues.contains { $0.parent.text == inB[1] } }
        await rig.pipeline.drain(ignoringBackground: true)

        var updated = settings
        updated.addNeverTouch("Pieter")
        await rig.update(updated)
        rig.pass()
        await rig.spelling.release(held)
        await rig.pipeline.drain()

        #expect(await rig.spelling.calls(of: inB[0]).count == 1)
        #expect(await rig.spelling.calls(of: inB[1]).count == 1)
    }

    /// A background job superseded by the caret's visit finds its language routed off: it must not clear the key
    /// the caret's job has since filled.
    @Test func aSupersededBackgroundJobRoutedOffLeavesTheCaretsResultsAlone() async {
        var settings = makeSettings()
        settings.typingChecks[.fr] = false
        let rig = Rig(settings)
        var published = rig.pipeline.issues.makeAsyncIterator()
        let french = "J'ai mergé le correctif hier soir."
        let line = "teh end"
        let text = [french, line, Self.englishLine, french + " Bis."].joined(separator: "\n")
        let hold = RouteHold(.fr)
        await rig.pipeline.setRouteHook { language, _ in await hold.arrive(language) }
        await rig.focus(text, caret: (french + "\n" + line + "\n").utf16.count + 3)
        rig.pass()
        await hold.waitForLookup()

        await rig.access.moveCaret(to: french.utf16.count + 3, in: fieldA)
        await rig.pipeline.receive(.caretMoved(fieldA))
        rig.pass()
        _ = await next(&published) { $0.issues.contains { $0.parent.text == line && $0.source == .model } }
        await hold.release()
        await rig.pipeline.drain()

        let kept = await rig.visible().filter { $0.parent.text == line }
        #expect(kept.map(\.source) == [.spelling, .model])
    }

    @Test func aParagraphRoutedOffStaysSpellChecked() async {
        var settings = makeSettings()
        settings.typingChecks[.fr] = false
        let rig = Rig(settings)
        let french = "J'ai mergé le correctif hier soir."
        let text = french + "\n" + Self.tehLines[0]
        await rig.focus(text, caret: text.utf16.count)
        await rig.check()
        #expect(await rig.spelling.texts == [Self.tehLines[0]])

        await rig.router.set(engineRouter(makeSettings()))
        let edited = french + "\n" + Self.tehLines[1]
        await rig.access.set(edited, caret: edited.utf16.count, in: fieldA)
        await rig.pipeline.receive(.edited(fieldA))
        await rig.check()
        #expect(await rig.spelling.texts.filter { $0 == french }.isEmpty)
    }

    @Test func aPassCallsTheDetectorAtMostTwiceForEachParagraph() async {
        let detector = CountingLanguageDetector()
        let lines = (0..<40).map { "line \($0)" } + [Self.tehLines[0]]
        let text = lines.joined(separator: "\n")
        let rig = Rig(makeSettings(model: false), detector: detector)
        await rig.focus(text, caret: 3)
        await rig.check()

        #expect(await rig.spelling.calls.count == lines.count)
        #expect(detector.count <= 2 * lines.count + 2)
    }

    @Test func publishedRoutedOffAndDroppedEndingsEachAdvanceThePass() async {
        var settings = makeSettings(model: false)
        settings.typingChecks[.fr] = false
        let rig = Rig(settings)
        var published = rig.pipeline.issues.makeAsyncIterator()
        let french = "J'ai mergé le correctif hier soir."
        let dropped = Self.tehLines[2]
        let replacement = "She sent teh report to nobody"
        await rig.spelling.hold(dropped)
        let text = [Self.tehLines[0], Self.tehLines[1], french, dropped].joined(separator: "\n")
        await rig.focus(text, caret: 3)
        rig.pass()
        await rig.spelling.waitForCalls(of: dropped, 1)

        await rig.access.set("\n" + [Self.tehLines[0], Self.tehLines[1], french, replacement].joined(separator: "\n"), caret: 4, in: fieldA)
        await rig.pipeline.receive(.edited(fieldA))
        rig.pass()
        _ = await next(&published) { $0.issues.contains { $0.parent.text == Self.tehLines[0] && $0.parent.range.location == 1 } }
        await rig.spelling.release(dropped)
        await rig.pipeline.drain()

        let spelled = await rig.visible().filter { $0.source == .spelling }
        #expect(spelled.map(\.parent.text) == [Self.tehLines[0], Self.tehLines[1], replacement])
    }

    @Test func aFieldWhereNothingDetectsFinishesItsPassAndAsksTheDetectorOnlyAboutWhatChanged() async {
        let detector = CountingLanguageDetector()
        let rig = Rig(makeSettings(), detector: detector)
        let lines = ["aa", "bb", "cc", "dd"]
        func edit(line: String) async {
            let edited = [lines[0], line, lines[2], lines[3]].joined(separator: "\n")
            await rig.access.set(edited, caret: 4, in: fieldA)
            await rig.pipeline.receive(.edited(fieldA))
            await rig.check()
        }
        await rig.focus(lines.joined(separator: "\n"), caret: 4)
        await rig.check()
        #expect(await rig.spelling.calls.isEmpty)

        let before = detector.count
        await edit(line: "bx")
        #expect(detector.count - before == 2)
        #expect(await rig.spelling.calls.isEmpty)

        let beforeUndo = detector.count
        await edit(line: "bb")
        #expect(detector.count - beforeUndo == 2)

        await edit(line: Self.tehLines[0])
        #expect(await rig.spelling.texts.sorted() == [lines[0], lines[2], lines[3], Self.tehLines[0]].sorted())
    }

    // MARK: Lifecycle

    @Test func pausingDuringASpellingLookupPublishesNothing() async {
        let rig = Rig(makeSettings(), oracleGated: true)
        await rig.focus(flew)
        rig.pass()
        await rig.oracle.waitForCalls(1)

        await rig.pipeline.setPaused(true)
        await rig.oracle.open()
        await rig.pipeline.drain()

        #expect(await rig.visible().isEmpty)
        #expect(await rig.pipeline.lastPublished == IssueSnapshot(field: fieldA, issues: [], checked: false))
        #expect(await rig.engine.requests.isEmpty)
    }

    @Test func aFocusChangeDuringASpellingLookupPublishesNothing() async {
        let rig = Rig(makeSettings(), oracleGated: true)
        await rig.focus(flew)
        rig.pass()
        await rig.oracle.waitForCalls(1)

        await rig.pipeline.receive(.focused(fieldB))
        await rig.oracle.open()
        await rig.pipeline.drain()

        #expect(await rig.visible(in: fieldA).isEmpty)
        #expect(await rig.pipeline.lastPublished == IssueSnapshot(field: fieldB, issues: [], checked: false))
        #expect(await rig.engine.requests.isEmpty)
    }

    @Test func aRecheckToSpellingOnlyShowsTheSpellingFlagTheModelHadWithdrawn() async {
        let settings = makeSettings()
        let rig = Rig(settings, engine: FakeEngine { request, _ in .success(request.text) })
        await rig.focus(flew)
        await rig.check()
        #expect(await rig.visible().isEmpty)

        var spellingOnly = settings
        spellingOnly.modelChecks[.en] = false
        await rig.update(spellingOnly)
        await rig.check()

        #expect(await rig.visible().map(\.word) == ["teh"])
        #expect(await rig.visible().map(\.source) == [.spelling])
        #expect(await rig.engine.requests.count == 1)
    }

    @Test func aWithdrawnSpellingFlagStaysWithdrawnAfterAnEditAnUndoAndARefocus() async {
        let rig = Rig(makeSettings(), engine: FakeEngine { request, _ in .success(request.text) })
        await rig.focus(flew)
        await rig.check()
        #expect(await rig.visible().isEmpty)

        await rig.access.set("", caret: 0, in: fieldA)
        await rig.recheckAtCaret()
        await rig.access.set(flew, caret: 0, in: fieldA)
        await rig.recheckAtCaret()
        await rig.focus(flew)
        await rig.check()

        #expect(await rig.visible().isEmpty)
        #expect(await rig.engine.texts == [flew, flew])
    }

    // MARK: Never-touch words

    @Test func afterNeverFlagAndUpdateTheNextCheckOffersNoEditOnTheWord() async throws {
        let settings = makeSettings()
        let rig = Rig(settings, engine: .correcting(["Talos": "Thalos"]), misspellings: ["Talos": "Thalos"])
        await rig.focus(talos)
        await rig.check()
        #expect(await rig.visible().map(\.word) == ["Talos", "Talos"])

        let issue = try #require(await rig.visible().first)
        #expect(await rig.pipeline.neverFlag(issue.id) == "Talos")
        #expect(await rig.visible().isEmpty)
        var updated = settings
        updated.addNeverTouch("Talos")
        await rig.update(updated)
        await rig.recheckAtCaret()

        #expect(await rig.spelling.calls.map(\.neverTouch) == [[], ["Talos"]])
        #expect(await rig.engine.requests.count == 2)
        #expect(await rig.visible().isEmpty)
    }

    @Test func aNeverTouchWordAddedDuringTheOracleLookupIsNotPublished() async {
        let settings = makeSettings(model: false)
        let rig = Rig(settings, misspellings: ["Talos": "Thalos"], oracleGated: true)
        await rig.focus(talos)
        rig.pass()
        await rig.oracle.waitForCalls(1)

        var updated = settings
        updated.addNeverTouch("Talos")
        await rig.update(updated)
        await rig.oracle.open()
        await rig.pipeline.drain()

        #expect(await rig.spelling.calls.count == 1)
        #expect(await rig.visible().filter { $0.word == "Talos" }.isEmpty)
    }

    // MARK: Accept

    @Test func acceptSendsTheShiftedSpliceAndExpectedParagraphAndDropsTheIssue() async throws {
        let rig = Rig(makeSettings(model: false))
        await rig.focus("Hello there.\nWe flew to teh office", caret: 16)
        await rig.check()
        let issue = try #require(await rig.visible().first)

        #expect(await rig.pipeline.accept(issue.id) == .replaced)
        #expect(await rig.access.replacements == [FakeTextAccess.Replacement(
            range: TextRange(location: 23, length: 5),
            expected: ExpectedText(range: TextRange(location: 13, length: 21), text: "We flew to teh office"),
            text: " the ",
            field: fieldA
        )])
        #expect(await rig.visible().isEmpty)
    }

    @Test("Accepting a deletion at the end of the paragraph writes the neighbouring token, never an empty text",
          arguments: [("Thanks for the update, see you you", "you you", "you"), ("Thanks for the quick update!!", "!!", "!")])
    func acceptingADeletionAtTheEndNeverSendsAnEmptyText(_ text: String, _ replaced: String, _ written: String) async throws {
        let engine = FakeEngine { request, _ in
            .success(request.text.hasSuffix("you you") ? String(request.text.dropLast(4)) : String(request.text.dropLast()))
        }
        let rig = Rig(makeSettings(), engine: engine, misspellings: [:])
        await rig.focus(text)
        await rig.check()
        let issue = try #require(await rig.modelIssues().first)
        #expect(issue.edit.replacement.isEmpty)

        #expect(await rig.pipeline.accept(issue.id) == .replaced)
        let replacement = try #require(await rig.access.replacements.first)
        let at = (text as NSString).range(of: replaced, options: .backwards)
        #expect(replacement.range == TextRange(location: at.location, length: at.length))
        #expect(replacement.text == written)
        let result = (text as NSString).replacingCharacters(in: at, with: replacement.text)
        #expect(result == String(text.dropLast(replaced == "!!" ? 1 : 4)))
    }

    @Test func acceptingAFinalPunctuationFixAtAChunkBoundaryKeepsTheSpaceBeforeTheNextChunk() async throws {
        let first = "The first part needs an " + String(repeating: "more plain words here and ", count: 38) + "update!!"
        let second = sentence("beta")
        let text = first + " " + second
        #expect(chunkTexts(text) == [first + " ", second])
        let rig = Rig(makeSettings(), engine: .trimmingAndFixingDoubleBang, misspellings: [:])
        await rig.focus(text)
        await rig.check()
        let issue = try #require(await rig.modelIssues().first)

        #expect(await rig.pipeline.accept(issue.id) == .replaced)
        let replacement = try #require(await rig.access.replacements.first)
        let written = (text as NSString).replacingCharacters(
            in: NSRange(location: replacement.range.location, length: replacement.range.length), with: replacement.text
        )
        #expect(written == String(first.dropLast()) + " " + second)
    }

    @Test func aRefusedAcceptAlsoDropsTheIssue() async throws {
        let rig = Rig(makeSettings(model: false))
        await rig.access.answerReplacements(with: .refusedChanged)
        await rig.focus(flew)
        await rig.check()
        let issue = try #require(await rig.visible().first)

        #expect(await rig.pipeline.accept(issue.id) == .refusedChanged)
        #expect(await rig.access.replacements.count == 1)
        #expect(await rig.visible().isEmpty)
    }

    @Test func aRefusedAcceptOnAWordBothChecksFixedTheSameWayLeavesNoTwinBehind() async throws {
        let rig = Rig(makeSettings())
        await rig.access.answerReplacements(with: .refusedChanged)
        await rig.focus(flew)
        await rig.check()
        let issue = try #require(await rig.visible().first)

        #expect(await rig.pipeline.accept(issue.id) == .refusedChanged)
        #expect(await rig.visible().isEmpty)
    }

    // MARK: Every dropped model check is reported as failed, so the next pause runs it again

    @Test func aRouteChangeDuringTheModelCheckDropsItAndTheNextPauseRetriesIt() async {
        let settings = makeSettings()
        let text = [sentence("alpha"), sentence("beta")].joined(separator: " ")
        let chunks = chunkTexts(text)
        let rig = Rig(settings, engine: .correcting(["teh": "the"], gated: true))
        await rig.focus(text)
        rig.pass()
        await rig.engine.waitForRequests(1)

        await rig.router.set(engineRouter(settings, apple: .modelNotReady))
        await rig.engine.release(0)
        await rig.pipeline.drain()
        #expect(await rig.engine.texts == [chunks[0]])
        #expect(await rig.modelIssues().isEmpty)

        await rig.router.set(engineRouter(settings))
        await rig.pipeline.receive(.caretMoved(fieldA))
        rig.pass()
        await rig.engine.waitForRequests(2)
        await rig.engine.open()
        await rig.pipeline.drain()
        #expect(await rig.engine.texts == [chunks[0], chunks[0], chunks[1]])
        #expect(await rig.modelIssues().map(\.key.chunk) == [0, 1])
    }

    @Test func aModelCheckCancelledByUpdateIsRetriedOnTheNextPause() async {
        let settings = makeSettings()
        let rig = Rig(settings, engine: .correcting(["teh": "the"], gated: true))
        await rig.focus(flew)
        rig.pass()
        await rig.engine.waitForRequests(1)

        await rig.update(settings, apple: .appleIntelligenceOff)
        await rig.engine.open()
        await rig.pipeline.drain()
        await rig.update(settings)
        await rig.recheckAtCaret()

        #expect(await rig.engine.texts == [flew, flew])
        #expect(await rig.modelIssues().map(\.word) == ["teh"])
    }

    @Test func anEngineFailureIsRetriedOnTheNextPause() async {
        let rig = Rig(makeSettings(), engine: FakeEngine { request, index in
            index == 0 ? .failure(.timedOut) : .success(replacingWords(in: request.text, ["teh": "the"]))
        })
        await rig.focus(flew)
        await rig.check()
        #expect(await rig.modelIssues().isEmpty)
        #expect(await rig.visible().map(\.source) == [.spelling])

        await rig.recheckAtCaret()
        #expect(await rig.engine.texts == [flew, flew])
        #expect(await rig.modelIssues().map(\.word) == ["teh"])
    }

    @Test func anUnavailableEngineMeansSpellingOnlyUntilTheNextUpdate() async {
        let settings = makeSettings()
        let rig = Rig(settings, engine: FakeEngine { request, index in
            index == 0 ? .failure(.unavailable(.modelNotReady)) : .success(replacingWords(in: request.text, ["teh": "the"]))
        })
        await rig.focus(flew)
        await rig.check()
        await rig.recheckAtCaret()
        #expect(await rig.engine.texts == [flew])
        #expect(await rig.visible().map(\.source) == [.spelling])

        await rig.update(settings)
        await rig.recheckAtCaret()
        #expect(await rig.engine.texts == [flew, flew])
        #expect(await rig.modelIssues().map(\.word) == ["teh"])
    }

    @Test func textThatOnlyChangedItsUnicodeEncodingNeverKeepsTheOldOffsets() async {
        let composed = "Caf\u{E9} we flew to teh office"
        let decomposed = "Cafe\u{301} we flew to teh office"
        let rig = Rig(makeSettings(), engine: .correcting(["teh": "the"], gated: true))
        await rig.focus(composed)
        rig.pass()
        await rig.engine.waitForRequests(1)

        await rig.access.set(decomposed, caret: 3, in: fieldA)
        await rig.pipeline.receive(.edited(fieldA))
        rig.pass()
        await rig.engine.open()
        await rig.pipeline.drain()

        let issues = await rig.visible()
        #expect(Set(issues.map(\.source)) == [.spelling, .model])
        for issue in issues {
            #expect(issue.parent.text.utf16.elementsEqual(decomposed.utf16))
            #expect((decomposed as NSString).substring(with: NSRange(location: issue.fieldRange.location, length: issue.fieldRange.length)) == issue.word)
        }
    }

    @Test func aModelResultForAVanishedParagraphIsDroppedAndRetried() async {
        let rig = Rig(makeSettings(), engine: .correcting(["teh": "the"], gated: true))
        var published = rig.pipeline.issues.makeAsyncIterator()
        await rig.focus(flew)
        rig.pass()
        await rig.engine.waitForRequests(1)

        await rig.access.set("", caret: 0, in: fieldA)
        await rig.pipeline.receive(.caretMoved(fieldA))
        rig.pass()
        _ = await next(&published) { $0.field == fieldA && $0.issues.isEmpty }
        await rig.engine.release(0)
        await rig.pipeline.drain()
        #expect(await rig.pipeline.tracker.visible(in: fieldA).isEmpty)

        await rig.access.set(flew, caret: 0, in: fieldA)
        await rig.pipeline.receive(.caretMoved(fieldA))
        rig.pass()
        await rig.engine.waitForRequests(2)
        await rig.engine.open()
        await rig.pipeline.drain()
        #expect(await rig.engine.texts == [flew, flew])
        #expect(await rig.modelIssues().map(\.word) == ["teh"])
    }

    @Test func aDiscardedAnswerForAVanishedParagraphIsNotRememberedAsChecked() async {
        let engine = FakeEngine(gated: true) { _, _ in .success("Something else entirely with none of the original words left") }
        let rig = Rig(makeSettings(), engine: engine)
        var published = rig.pipeline.issues.makeAsyncIterator()
        await rig.focus(flew)
        rig.pass()
        await rig.engine.waitForRequests(1)

        await rig.access.set("", caret: 0, in: fieldA)
        await rig.pipeline.receive(.caretMoved(fieldA))
        rig.pass()
        _ = await next(&published) { $0.field == fieldA && $0.issues.isEmpty }
        await rig.engine.release(0)
        await rig.pipeline.drain()

        await rig.engine.open()
        await rig.access.set(flew, caret: 0, in: fieldA)
        await rig.recheckAtCaret()
        #expect(await rig.engine.texts == [flew, flew])
        #expect(await rig.visible().map(\.word) == ["teh"])
    }

    @Test func anUpdateDuringAModelCheckCancelsItAndChecksTheFieldAgainAfterThePause() async {
        let settings = makeSettings()
        let rig = Rig(settings, engine: FakeEngine(gated: true) { request, index in
            .success(replacingWords(in: request.text, index == 0 ? ["paris": "Paris"] : ["teh": "the"]))
        })
        await rig.focus(flew)
        rig.pass()
        await rig.engine.waitForRequests(1)

        var updated = settings
        updated.addNeverTouch("Pieter")
        await rig.update(updated)
        await rig.engine.release(0)
        await rig.pipeline.drain()
        #expect(await rig.engine.cancelled == [0])
        #expect(await rig.modelIssues().isEmpty)
        #expect(await rig.access.reads == 1)

        rig.pass()
        await rig.engine.waitForRequests(2)
        await rig.engine.open()
        await rig.pipeline.drain()
        #expect(await rig.access.reads == 2)
        #expect(await rig.engine.texts == [flew, flew])
        #expect(await rig.modelIssues().map(\.word) == ["teh"])
        #expect(await rig.confirmer.asked.isEmpty)
    }

    @Test func anUnavailableAnswerFromAnEarlierEpochLeavesTheModelOn() async {
        let settings = makeSettings()
        let rig = Rig(settings, engine: FakeEngine(gated: true) { request, index in
            index == 0 ? .failure(.unavailable(.modelNotReady)) : .success(replacingWords(in: request.text, ["teh": "the"]))
        })
        await rig.focus(flew)
        rig.pass()
        await rig.engine.waitForRequests(1)

        await rig.update(settings)
        await rig.engine.open()
        await rig.pipeline.drain()
        await rig.check()

        #expect(await rig.engine.texts == [flew, flew])
        #expect(await rig.modelIssues().map(\.word) == ["teh"])
    }

    @Test func anUpdateDropsTheRunningChunkWithoutStartingTheNextOneEarly() async {
        let settings = makeSettings()
        let text = [sentence("alpha"), sentence("beta")].joined(separator: " ")
        let chunks = chunkTexts(text)
        let rig = Rig(settings, engine: .correcting(["teh": "the"], gated: true))
        await rig.focus(text)
        rig.pass()
        await rig.engine.waitForRequests(1)

        var updated = settings
        updated.addNeverTouch("Pieter")
        await rig.update(updated)
        await rig.engine.open()
        await rig.pipeline.drain()
        #expect(await rig.engine.texts == [chunks[0]])
        #expect(await rig.modelIssues().isEmpty)

        await rig.check()
        #expect(await rig.engine.texts == [chunks[0], chunks[0], chunks[1]])
        #expect(await rig.modelIssues().map(\.key.chunk) == [0, 1])
    }

    @Test func spellingDiscardedByAnUpdateRunsAgainAfterThePause() async {
        let settings = makeSettings(model: false)
        let rig = Rig(settings, oracleGated: true)
        await rig.focus(flew)
        rig.pass()
        await rig.oracle.waitForCalls(1)

        var updated = settings
        updated.addNeverTouch("Pieter")
        await rig.update(updated)
        rig.pass()
        await rig.oracle.waitForCalls(2)
        await rig.oracle.open()
        await rig.pipeline.drain()

        #expect(await rig.access.reads == 2)
        #expect(await rig.spelling.calls.count == 2)
        #expect(await rig.visible().map(\.word) == ["teh"])
        #expect(await rig.visible().map(\.source) == [.spelling])
    }

    // MARK: Lifetime and test support

    @Test func theIssuesStreamFinishesWhenThePipelineGoesAway() async {
        var published: AsyncStream<IssueSnapshot>.Iterator
        do {
            let rig = Rig(makeSettings())
            published = rig.pipeline.issues.makeAsyncIterator()
            await rig.pipeline.start()
            await rig.focus(flew)
        }
        #expect(await next(&published) { _ in false } == nil)
    }

    @Test func theTestClockWakesDueSleepersInDeadlineOrder() async throws {
        let clock = TestClock()
        let late = Task { try await clock.sleep(until: clock.now.advanced(by: .milliseconds(200))) }
        await clock.waitForSleepCalls(1)
        let early = Task { try await clock.sleep(until: clock.now.advanced(by: .milliseconds(100))) }
        await clock.waitForSleepCalls(2)
        clock.advance(by: .milliseconds(300))
        try await late.value
        try await early.value
        #expect(clock.wokenDeadlines.map(\.offset) == [.milliseconds(100), .milliseconds(200)])
    }
}

// MARK: Review mode after a write

private let sawThe = "I saw the logs again today."
private let dutchDownload = "Ik heb de nieuwe versie gedownloaded"
private let dutchGuesses = ["gedownloaded": ["gedownload"]]
private let firstLine = "I saw teh logs again today."
private let secondLine = "We found teh logs and teh file."
private let twoLines = firstLine + "\n" + secondLine

private final class PublishLog: @unchecked Sendable { // reason: the list is only touched under the lock
    private let lock = NSLock()
    private var seen: [IssueSnapshot] = []

    var snapshots: [IssueSnapshot] { lock.withLock { seen } }

    func record(_ snapshot: IssueSnapshot) {
        lock.withLock { seen.append(snapshot) }
    }
}

private func rewritten(_ text: String, by replacement: FakeTextAccess.Replacement) -> String {
    (text as NSString).replacingCharacters(
        in: NSRange(location: replacement.range.location, length: replacement.range.length), with: replacement.text
    )
}

private func recheck(_ issue: Issue, _ state: WriteRecheck.State) -> WriteRecheck {
    WriteRecheck(issue: issue.id, state: state)
}

/// A paragraph of exactly `units` UTF-16 units that opens with `head`.
private func paragraph(of units: Int, opening head: String) -> String {
    String((head + " " + String(repeating: "more plain words here and ", count: units / 26 + 1)).prefix(units))
}

extension CheckPipelineTests {
    private func acceptFirstIssue(of paragraph: String, in text: String, _ rig: Rig) async throws -> (issue: Issue, after: String) {
        let issue = try #require(await rig.visible().first { $0.parent.text == paragraph })
        #expect(await rig.pipeline.accept(issue.id) == .replaced)
        let replacement = try #require(await rig.access.replacements.last)
        return (issue, rewritten(text, by: replacement))
    }

    private func rigWithSpelling() -> Rig {
        Rig(makeSettings(model: false), guesses: tehGuesses)
    }

    @Test func aFixInALaterChunkIsRecheckedByItsExactText() async throws {
        let text = sentence("alpha").replacingOccurrences(of: "teh", with: "the") + " " + sentence("beta")
        #expect(chunkTexts(text).count == 2)
        let rig = rigWithSpelling()
        await rig.focus(text, caret: 3)
        await rig.check()
        let (issue, after) = try await acceptFirstIssue(of: text, in: text, rig)
        #expect(issue.key.chunk == 1)
        #expect(await rig.pipeline.lastPublished.write == recheck(issue, .pending))
        #expect(await rig.pipeline.lastPublished.checked == false)

        await rig.access.set(after, caret: 3, in: fieldA)
        await rig.check()
        #expect(await rig.pipeline.lastPublished.write == recheck(issue, .rechecked))
        #expect(await rig.pipeline.lastPublished.checked == true)
    }

    @Test func anUndoIsCheckedAgain() async throws {
        let rig = rigWithSpelling()
        await rig.focus(sawTeh, caret: 3)
        await rig.check()
        let issue = try #require(await rig.visible().first)
        #expect(await rig.pipeline.accept(issue.id) == .replaced)
        #expect(await rig.visible().isEmpty)

        await rig.pipeline.receive(.edited(fieldA))
        await rig.check()
        #expect(await rig.spelling.calls(of: sawTeh).count == 2)
        #expect(await rig.visible().map(\.word) == ["teh"])
        #expect(await rig.pipeline.lastPublished.write == recheck(issue, .notRechecked))
    }

    @Test func anUndoIsModelCheckedAgain() async throws {
        let rig = Rig(makeSettings(), engine: .correcting(["teh": "the"], gated: true), guesses: tehGuesses)
        await rig.focus(sawTeh, caret: 3)
        rig.pass()
        await rig.engine.waitForRequests(1)
        let issue = try #require(await rig.visible().first { $0.source == .spelling })
        #expect(await rig.pipeline.accept(issue.id) == .replaced)

        await rig.engine.release(0)
        await rig.pipeline.drain()
        await rig.engine.open()
        await rig.pipeline.receive(.edited(fieldA))
        await rig.check()
        #expect(await rig.engine.texts == [sawTeh, sawTeh])
    }

    @Test func anUndoAfterAReadInAnotherWindowIsCheckedAgain() async throws {
        let text = firstLine + "\n" + thread(21_000)
        let rig = rigWithSpelling()
        await rig.focus(text, caret: 3)
        await rig.check()
        let issue = try #require(await rig.visible().first { $0.parent.text == firstLine })
        #expect(await rig.pipeline.accept(issue.id) == .replaced)

        await rig.access.moveCaret(to: text.utf16.count - 3, in: fieldA)
        await rig.recheckAtCaret()
        #expect(await rig.pipeline.lastPublished.write == recheck(issue, .notRechecked))
        #expect(await rig.spelling.calls(of: firstLine).count == 1)

        await rig.access.moveCaret(to: 3, in: fieldA)
        await rig.pipeline.receive(.edited(fieldA))
        await rig.check()
        #expect(await rig.spelling.calls(of: firstLine).count == 2)
        #expect(await rig.visible().filter { $0.parent.text == firstLine }.map(\.word) == ["teh"])
    }

    @Test func anUnreadableFieldAfterTheWriteIsNotRechecked() async throws {
        let rig = rigWithSpelling()
        await rig.focus(sawTeh, caret: 3)
        await rig.check()
        let issue = try #require(await rig.visible().first)
        #expect(await rig.pipeline.accept(issue.id) == .replaced)

        await rig.access.removeField(fieldA)
        await rig.check()
        #expect(await rig.pipeline.lastPublished.write == recheck(issue, .notRechecked))
    }

    @Test func anUnreadableAnswerToAReadMadeStaleLeavesTheWritePending() async throws {
        let rig = rigWithSpelling()
        await rig.focus(sawTeh, caret: 3)
        await rig.check()
        let issue = try #require(await rig.visible().first)
        #expect(await rig.pipeline.accept(issue.id) == .replaced)

        await rig.access.removeField(fieldA)
        await rig.access.holdSnapshots()
        rig.pass()
        await rig.access.waitForSnapshots(1)
        await rig.pipeline.receive(.edited(fieldA))
        await rig.access.releaseSnapshot(0)
        await rig.pipeline.drain()
        #expect(await rig.pipeline.lastPublished.write == recheck(issue, .pending))
    }

    @Test func aNilReadBeforeTheAcceptDecidesNothing() async throws {
        let rig = rigWithSpelling()
        await rig.focus(sawTeh, caret: 3)
        await rig.check()
        let issue = try #require(await rig.visible().first)
        await rig.access.removeField(fieldA)
        await rig.pipeline.receive(.caretMoved(fieldA))
        await rig.check()
        #expect(await rig.pipeline.lastPublished.write == .none)

        await rig.access.set(sawTeh, caret: 3, in: fieldA)
        #expect(await rig.pipeline.accept(issue.id) == .replaced)
        #expect(await rig.pipeline.lastPublished.write == recheck(issue, .pending))
        let replacement = try #require(await rig.access.replacements.last)
        await rig.access.set(rewritten(sawTeh, by: replacement), caret: 3, in: fieldA)
        await rig.check()
        #expect(await rig.pipeline.lastPublished.write == recheck(issue, .rechecked))
        #expect(await rig.pipeline.lastPublished.checked == true)
    }

    @Test func aSuccessfulReadAfterANilOneDecides() async throws {
        let rig = rigWithSpelling()
        await rig.focus(sawTeh, caret: 3)
        await rig.check()
        let (issue, after) = try await acceptFirstIssue(of: sawTeh, in: sawTeh, rig)
        await rig.access.removeField(fieldA)
        await rig.check()
        #expect(await rig.pipeline.lastPublished.write == recheck(issue, .notRechecked))

        await rig.access.set(after, caret: 3, in: fieldA)
        await rig.pipeline.receive(.caretMoved(fieldA))
        await rig.check()
        #expect(await rig.pipeline.lastPublished.write == recheck(issue, .rechecked))
        #expect(await rig.pipeline.lastPublished.checked == true)
    }

    @Test func aReadIsPublishedOnlyWithItsChecksStarted() async throws {
        let discarding = FakeEngine { _, _ in .success("Completely different words appear in this answer instead.") }
        let rig = Rig(makeSettings(), engine: discarding, guesses: tehGuesses)
        let corrected = "I saw the logs and teh file today."
        let before = "I saw teh logs and teh file today."
        await rig.focus(corrected, caret: 3)
        await rig.check()
        let remaining = try #require(await rig.visible().first)
        await rig.pipeline.ignore(remaining.id)
        await rig.access.set(before, caret: 3, in: fieldA)
        await rig.pipeline.receive(.edited(fieldA))
        await rig.check()

        let log = PublishLog()
        await rig.pipeline.observePublishes { log.record($0) }
        let (issue, after) = try await acceptFirstIssue(of: before, in: before, rig)
        #expect(after == corrected)
        await rig.access.set(after, caret: 3, in: fieldA)
        await rig.check()
        let named = log.snapshots.filter { $0.write.issue == issue.id }
        #expect(!named.isEmpty)
        #expect(!named.contains { $0.write.state == .notRechecked })
        #expect(await rig.pipeline.lastPublished.write == recheck(issue, .rechecked))
    }

    @Test func aWrittenParagraphInALanguageSkaldDoesNotSpellIsNotRechecked() async throws {
        let settings = makeSettings(model: false)
        let rig = Rig(settings, guesses: tehGuesses.merging(dutchGuesses) { first, _ in first })
        let text = sawThe + "\n" + dutchDownload
        await rig.focus(text, caret: 3)
        await rig.check()
        let (issue, after) = try await acceptFirstIssue(of: dutchDownload, in: text, rig)
        var dutchOff = settings
        dutchOff.typingChecks[.nl] = false
        await rig.update(dutchOff)

        await rig.access.set(after, caret: 3, in: fieldA)
        await rig.check()
        #expect(await rig.pipeline.lastPublished.write == recheck(issue, .notRechecked))
        #expect(await rig.pipeline.lastPublished.checked == true)
    }

    @Test func aWrittenCaretParagraphNoCheckReachesIsNotRechecked() async throws {
        let settings = makeSettings(model: false)
        let rig = Rig(settings, guesses: dutchGuesses)
        await rig.focus(dutchDownload, caret: 3)
        await rig.check()
        let (issue, after) = try await acceptFirstIssue(of: dutchDownload, in: dutchDownload, rig)
        var dutchOff = settings
        dutchOff.typingChecks[.nl] = false
        await rig.update(dutchOff)

        await rig.access.set(after, caret: 3, in: fieldA)
        await rig.check()
        #expect(await rig.pipeline.lastPublished.write == recheck(issue, .notRechecked))
    }

    @Test func aWrittenCaretParagraphWaitsForItsModelCheck() async throws {
        let rig = Rig(makeSettings(), engine: .correcting(["teh": "the"], gated: true), guesses: tehGuesses)
        await rig.focus(sawTeh, caret: 3)
        rig.pass()
        await rig.engine.waitForRequests(1)
        let issue = try #require(await rig.visible().first { $0.source == .spelling })
        #expect(await rig.pipeline.accept(issue.id) == .replaced)
        await rig.engine.release(0)
        await rig.pipeline.drain()

        await rig.access.set(sawThe, caret: 3, in: fieldA)
        rig.pass()
        await rig.engine.waitForRequests(2)
        #expect(await rig.pipeline.lastPublished.write == recheck(issue, .pending))
        #expect(await rig.pipeline.lastPublished.checked == false)

        await rig.engine.release(1)
        await rig.pipeline.drain()
        #expect(await rig.pipeline.lastPublished.write == recheck(issue, .rechecked))
        #expect(await rig.pipeline.lastPublished.checked == true)
    }

    @Test func aWrittenParagraphQueuedBehindAnotherWaits() async throws {
        let middle = "A middle line that stays the same."
        let below = "Nothing else needs a fix here."
        let edited = "Nothing else needs a fix there."
        let text = [firstLine, middle, "Everything here is spelled right.", below].joined(separator: "\n")
        let rig = rigWithSpelling()
        await rig.focus(text, caret: firstLine.utf16.count + middle.utf16.count + 5)
        await rig.check()
        let (issue, after) = try await acceptFirstIssue(of: firstLine, in: text, rig)

        await rig.spelling.hold(edited)
        await rig.access.set(after.replacingOccurrences(of: below, with: edited), caret: firstLine.utf16.count + middle.utf16.count + 5, in: fieldA)
        rig.pass()
        await rig.spelling.waitForCalls(of: edited, 1)
        #expect(await rig.pipeline.lastPublished.write == recheck(issue, .pending))
        #expect(await rig.pipeline.lastPublished.checked == false)

        await rig.spelling.release(edited)
        await rig.pipeline.drain()
        #expect(await rig.pipeline.lastPublished.write == recheck(issue, .rechecked))
        #expect(await rig.pipeline.lastPublished.checked == true)
    }

    @Test func aWriteAwayFromTheCaretIsCheckedOnlyOnceItsParagraphIs() async throws {
        let rig = rigWithSpelling()
        await rig.focus(twoLines, caret: 3)
        await rig.check()
        let (issue, after) = try await acceptFirstIssue(of: secondLine, in: twoLines, rig)
        let written = try #require(after.components(separatedBy: "\n").last)
        await rig.access.set(after, caret: 3, in: fieldA)
        await rig.spelling.hold(written)
        rig.pass()
        await rig.spelling.waitForCalls(of: written, 1)
        #expect(await rig.pipeline.lastPublished.checked == false)
        #expect(await rig.pipeline.lastPublished.write == recheck(issue, .pending))

        await rig.spelling.release(written)
        await rig.pipeline.drain()
        #expect(await rig.pipeline.lastPublished.checked == true)
        #expect(await rig.pipeline.lastPublished.write == recheck(issue, .rechecked))
        #expect(await rig.pipeline.lastPublished.issues.filter { $0.parent.text == written }.map(\.word) == ["teh"])
    }

    @Test func aWriteInTheCaretsParagraphCompletesWithNoLaterEvent() async throws {
        let rig = rigWithSpelling()
        await rig.focus(sawTeh, caret: 3)
        await rig.check()
        let (issue, after) = try await acceptFirstIssue(of: sawTeh, in: sawTeh, rig)
        await rig.access.set(after, caret: 3, in: fieldA)
        rig.pass()
        await rig.pipeline.drain()
        #expect(await rig.pipeline.lastPublished.write == recheck(issue, .rechecked))
        #expect(await rig.pipeline.lastPublished.checked == true)
    }

    /// The model has already judged the written text, so the spelling job is the last thing to end.
    @Test func aWriteWhoseParagraphNeedsNoModelCheckCompletesWithNoLaterEvent() async throws {
        let discarding = FakeEngine { _, _ in .success("Completely different words appear in this answer instead.") }
        let rig = Rig(makeSettings(), engine: discarding, guesses: tehGuesses)
        let fixed = "I saw the logs again today."
        await rig.focus(fixed, caret: 3)
        await rig.check()
        await rig.access.set(sawTeh, caret: 3, in: fieldA)
        await rig.pipeline.receive(.edited(fieldA))
        await rig.check()
        let (issue, after) = try await acceptFirstIssue(of: sawTeh, in: sawTeh, rig)
        #expect(after == fixed)
        let requests = await rig.engine.requests.count

        await rig.access.set(after, caret: 3, in: fieldA)
        rig.pass()
        await rig.pipeline.drain()
        #expect(await rig.engine.requests.count == requests)
        #expect(await rig.pipeline.lastPublished.write == recheck(issue, .rechecked))
        #expect(await rig.pipeline.lastPublished.checked == true)
    }

    // MARK: A recheck cut short

    private static let rerouted = makeSettings(model: false)
    private static let frenchOff: Settings = {
        var settings = makeSettings(model: false)
        settings.typingChecks[.fr] = false
        return settings
    }()

    @Test(arguments: [rerouted, frenchOff])
    func aRerouteWhileTheWrittenParagraphIsSpelledKeepsItPending(_ settings: Settings) async throws {
        let rig = rigWithSpelling()
        let issue = try await holdTheRecheckOfAWrite(rig)
        await rig.update(settings)
        await rig.spelling.release(sawThe)
        await rig.pipeline.drain()
        #expect(await rig.pipeline.lastPublished.write == recheck(issue, .pending))
        #expect(await rig.pipeline.lastPublished.checked == false)

        await rig.check()
        #expect(await rig.pipeline.lastPublished.write == recheck(issue, .rechecked))
        #expect(await rig.pipeline.lastPublished.checked == true)
    }

    @Test func aRerouteWhileAWrittenParagraphAwayFromTheCaretIsSpelledKeepsItPending() async throws {
        let rig = rigWithSpelling()
        await rig.focus(twoLines, caret: 3)
        await rig.check()
        let (issue, after) = try await acceptFirstIssue(of: secondLine, in: twoLines, rig)
        let written = try #require(after.components(separatedBy: "\n").last)
        await rig.access.set(after, caret: 3, in: fieldA)
        await rig.spelling.hold(written)
        rig.pass()
        await rig.spelling.waitForCalls(of: written, 1)

        await rig.update(Self.rerouted)
        await rig.spelling.release(written)
        await rig.pipeline.drain()
        #expect(await rig.pipeline.lastPublished.write == recheck(issue, .pending))
        #expect(await rig.pipeline.lastPublished.checked == false)

        await rig.check()
        #expect(await rig.pipeline.lastPublished.write == recheck(issue, .rechecked))
        #expect(await rig.pipeline.lastPublished.checked == true)
    }

    @Test func aRerouteDuringTheWrittenParagraphsModelCheckKeepsItPending() async throws {
        let settings = makeSettings()
        let rig = Rig(settings, engine: .correcting(["teh": "the"], gated: true), guesses: tehGuesses)
        await rig.focus(sawTeh, caret: 3)
        rig.pass()
        await rig.engine.waitForRequests(1)
        let issue = try #require(await rig.visible().first { $0.source == .spelling })
        #expect(await rig.pipeline.accept(issue.id) == .replaced)
        await rig.engine.release(0)
        await rig.pipeline.drain()
        await rig.access.set(sawThe, caret: 3, in: fieldA)
        rig.pass()
        await rig.engine.waitForRequests(2)

        await rig.update(settings)
        await rig.engine.release(1)
        await rig.pipeline.drain()
        #expect(await rig.pipeline.lastPublished.write == recheck(issue, .pending))
        #expect(await rig.pipeline.lastPublished.checked == false)

        rig.pass()
        await rig.engine.waitForRequests(3)
        await rig.engine.release(2)
        await rig.pipeline.drain()
        #expect(await rig.pipeline.lastPublished.write == recheck(issue, .rechecked))
        #expect(await rig.pipeline.lastPublished.checked == true)
    }

    @Test func aLateEditNoticeKeepsTheWritePending() async throws {
        let rig = rigWithSpelling()
        let issue = try await holdTheRecheckOfAWrite(rig)
        await rig.pipeline.receive(.edited(fieldA))
        await rig.spelling.release(sawThe)
        await rig.pipeline.drain()
        #expect(await rig.pipeline.lastPublished.write == recheck(issue, .pending))
        #expect(await rig.pipeline.lastPublished.checked == false)

        await rig.check()
        #expect(await rig.pipeline.lastPublished.write == recheck(issue, .rechecked))
        #expect(await rig.pipeline.lastPublished.checked == true)
    }

    @Test func aWriteStaysRecheckedWhenNoReadIsOwed() async throws {
        let settings = makeSettings(model: false)
        let rig = Rig(settings, guesses: tehGuesses)
        await rig.focus(sawTeh, caret: 3)
        await rig.check()
        let (issue, after) = try await acceptFirstIssue(of: sawTeh, in: sawTeh, rig)
        await rig.access.set(after, caret: 3, in: fieldA)
        await rig.check()

        await rig.update(settings)
        await rig.pipeline.drain()
        #expect(await rig.pipeline.lastPublished.write == recheck(issue, .rechecked))
        #expect(await rig.pipeline.lastPublished.checked == true)

        await rig.pipeline.receive(.caretMoved(fieldA))
        #expect(await rig.pipeline.lastPublished.write == recheck(issue, .rechecked))
        #expect(await rig.pipeline.lastPublished.checked == true)
    }

    /// Accepts `sawTeh`'s issue and holds the spelling of the corrected paragraph that the read after the write starts.
    private func holdTheRecheckOfAWrite(_ rig: Rig) async throws -> Issue {
        await rig.focus(sawTeh, caret: 3)
        await rig.check()
        let (issue, after) = try await acceptFirstIssue(of: sawTeh, in: sawTeh, rig)
        #expect(after == sawThe)
        await rig.access.set(after, caret: 3, in: fieldA)
        await rig.spelling.hold(after)
        rig.pass()
        await rig.spelling.waitForCalls(of: after, 1)
        return issue
    }

    // MARK: A write no read can show

    @Test func aWriteFarAfterTheCaretsWindowIsNotRechecked() async throws {
        let text = firstLine + "\n" + thread(21_000) + secondLine
        let rig = rigWithSpelling()
        await rig.focus(text, caret: text.utf16.count - 3)
        await rig.check()
        await rig.access.moveCaret(to: 3, in: fieldA)
        await rig.recheckAtCaret()
        let (issue, after) = try await acceptFirstIssue(of: secondLine, in: text, rig)

        await rig.access.set(after, caret: 3, in: fieldA)
        await rig.check()
        #expect(await rig.pipeline.lastPublished.write == recheck(issue, .notRechecked))
    }

    @Test func aWriteInsideTheWindowAwayFromTheCaretIsNotRechecked() async throws {
        let text = twoLines + "\n" + thread(21_000)
        let rig = rigWithSpelling()
        await rig.focus(text, caret: firstLine.utf16.count + 4)
        await rig.check()
        await rig.access.moveCaret(to: 3, in: fieldA)
        await rig.recheckAtCaret()
        let (issue, after) = try await acceptFirstIssue(of: secondLine, in: text, rig)

        await rig.access.set(after, caret: 3, in: fieldA)
        await rig.check()
        #expect(await rig.pipeline.lastPublished.write == recheck(issue, .notRechecked))
    }

    @Test func aCaretParagraphTheWindowCutsAtItsEndIsNotRechecked() async throws {
        let long = paragraph(of: 10_000, opening: secondLine)
        let text = long + "\n" + thread(12_000)
        let rig = rigWithSpelling()
        await rig.focus(text, caret: 3)
        await rig.check()
        let (issue, after) = try await acceptFirstIssue(of: long, in: text, rig)

        await rig.access.set(after, caret: 3, in: fieldA)
        await rig.check()
        #expect(await rig.pipeline.lastPublished.write == recheck(issue, .notRechecked))
    }

    @Test func aCaretParagraphTheWindowCutsAtItsStartIsNotRechecked() async throws {
        let long = paragraph(of: 10_000, opening: secondLine)
        let text = thread(12_000) + long
        let caret = text.utf16.count - 3
        let rig = rigWithSpelling()
        await rig.focus(text, caret: caret)
        await rig.check()
        let (issue, after) = try await acceptFirstIssue(of: long, in: text, rig)

        await rig.access.set(after, caret: caret, in: fieldA)
        await rig.check()
        #expect(await rig.pipeline.lastPublished.write == recheck(issue, .notRechecked))
    }

    @Test func aWindowEndingAtTheWrittenOffsetIsNotRechecked() async throws {
        let before = thread(21_000)
        let text = before + secondLine
        let offset = before.utf16.count
        let rig = rigWithSpelling()
        await rig.focus(text, caret: offset + 3)
        await rig.check()
        let (issue, after) = try await acceptFirstIssue(of: secondLine, in: text, rig)

        await rig.access.set(after, caret: offset - 5_000, in: fieldA)
        await rig.check()
        #expect(await rig.pipeline.lastPublished.write == recheck(issue, .notRechecked))
    }

    @Test func aWrittenParagraphThatNoLongerStartsAtItsOffsetIsNotRechecked() async throws {
        let rig = rigWithSpelling()
        await rig.focus(twoLines, caret: 3)
        await rig.check()
        let (issue, after) = try await acceptFirstIssue(of: secondLine, in: twoLines, rig)

        await rig.access.set("Hi, " + after, caret: 7, in: fieldA)
        await rig.check()
        #expect(await rig.pipeline.lastPublished.write == recheck(issue, .notRechecked))
    }

    @Test func aLineInsertedBeforeTheWrittenParagraphIsNotTakenForIt() async throws {
        let rig = rigWithSpelling()
        await rig.focus(twoLines, caret: 3)
        await rig.check()
        let (issue, after) = try await acceptFirstIssue(of: secondLine, in: twoLines, rig)
        let written = try #require(after.components(separatedBy: "\n").last)
        let inserted = "A line that was added here."

        await rig.access.set(firstLine + "\n" + inserted + "\n" + written, caret: 3, in: fieldA)
        await rig.spelling.hold(written)
        rig.pass()
        await rig.spelling.waitForCalls(of: written, 1)
        #expect(await rig.spelling.calls(of: inserted).count == 1)
        #expect(await rig.pipeline.lastPublished.write == recheck(issue, .notRechecked))

        await rig.spelling.release(written)
        await rig.pipeline.drain()
        #expect(await rig.pipeline.lastPublished.write == recheck(issue, .notRechecked))
    }

    @Test func anEditOfTheWrittenParagraphAfterTheWriteIsNotRechecked() async throws {
        let rig = rigWithSpelling()
        await rig.focus(twoLines, caret: 3)
        await rig.check()
        let (issue, after) = try await acceptFirstIssue(of: secondLine, in: twoLines, rig)

        await rig.access.set(after + " now", caret: 3, in: fieldA)
        await rig.check()
        #expect(await rig.pipeline.lastPublished.write == recheck(issue, .notRechecked))
    }

    @Test func aLaterReadThatDropsTheParagraphMakesItNotRechecked() async throws {
        let text = thread(21_000) + secondLine
        let end = text.utf16.count - 3
        let rig = rigWithSpelling()
        await rig.focus(text, caret: end)
        await rig.check()
        let (issue, after) = try await acceptFirstIssue(of: secondLine, in: text, rig)

        await rig.access.set(after, caret: end, in: fieldA)
        await rig.check()
        #expect(await rig.pipeline.lastPublished.write == recheck(issue, .rechecked))

        await rig.access.set(after, caret: 3, in: fieldA)
        await rig.recheckAtCaret()
        #expect(await rig.pipeline.lastPublished.write == recheck(issue, .notRechecked))
    }

    @Test func aReadFromBeforeTheWriteDecidesNothing() async throws {
        let rig = rigWithSpelling()
        await rig.spelling.hold(secondLine)
        await rig.focus(twoLines, caret: 3)
        rig.pass()
        await rig.spelling.waitForCalls(of: secondLine, 1)
        await rig.pipeline.drain(ignoringBackground: true)
        let issue = try #require(await rig.visible().first { $0.parent.text == firstLine })
        #expect(await rig.pipeline.accept(issue.id) == .replaced)

        await rig.spelling.release(secondLine)
        await rig.pipeline.drain()
        #expect(await rig.pipeline.lastPublished.write == recheck(issue, .pending))
        #expect(await rig.pipeline.lastPublished.checked == false)
    }

    // MARK: A write that returns after the focus moved

    @Test func aWriteThatReturnsAfterTheFocusLeftRecordsNothing() async throws {
        let rig = rigWithSpelling()
        await rig.access.set("Everything here is spelled right.", caret: 0, in: fieldB)
        await rig.focus(sawTeh, caret: 3)
        await rig.check()
        let issue = try #require(await rig.visible().first)
        let pipeline = rig.pipeline
        await rig.access.holdReplacements()
        let accepting = Task { await pipeline.accept(issue.id) }
        await rig.access.waitForReplacements(1)

        await rig.pipeline.receive(.focused(fieldB))
        await rig.access.releaseReplacement(0)
        #expect(await accepting.value == .replaced)
        await rig.check()
        #expect(await rig.pipeline.lastPublished.field == fieldB)
        #expect(await rig.pipeline.lastPublished.checked == true)
        #expect(await rig.pipeline.lastPublished.write == .none)
    }

    @Test func aWriteThatReturnsAfterTheFocusCameBackRecordsNothing() async throws {
        let rig = rigWithSpelling()
        await rig.access.set("Everything here is spelled right.", caret: 0, in: fieldB)
        await rig.focus(sawTeh, caret: 3)
        await rig.check()
        let issue = try #require(await rig.visible().first)
        let pipeline = rig.pipeline
        await rig.access.holdReplacements()
        let accepting = Task { await pipeline.accept(issue.id) }
        await rig.access.waitForReplacements(1)

        await rig.pipeline.receive(.focused(fieldB))
        await rig.pipeline.receive(.focused(fieldA))
        await rig.access.releaseReplacement(0)
        #expect(await accepting.value == .replaced)
        await rig.check()
        #expect(await rig.pipeline.lastPublished.field == fieldA)
        #expect(await rig.pipeline.lastPublished.checked == true)
        #expect(await rig.pipeline.lastPublished.write == .none)
    }

    @Test func aSettingsUpdateWhileTheWriteIsHeldStillRecordsIt() async throws {
        let settings = makeSettings(model: false)
        let rig = Rig(settings, guesses: tehGuesses)
        await rig.focus(sawTeh, caret: 3)
        await rig.check()
        let issue = try #require(await rig.visible().first)
        let pipeline = rig.pipeline
        await rig.access.holdReplacements()
        let accepting = Task { await pipeline.accept(issue.id) }
        await rig.access.waitForReplacements(1)

        var updated = settings
        updated.addNeverTouch("Talos")
        await rig.update(updated)
        await rig.access.releaseReplacement(0)
        #expect(await accepting.value == .replaced)
        let replacement = try #require(await rig.access.replacements.last)
        await rig.access.set(rewritten(sawTeh, by: replacement), caret: 3, in: fieldA)
        await rig.check()
        #expect(await rig.pipeline.lastPublished.write == recheck(issue, .rechecked))
        #expect(await rig.pipeline.lastPublished.checked == true)
    }

    @Test func aFocusRoundTripAfterTheWriteIsNotRechecked() async throws {
        let rig = rigWithSpelling()
        await rig.access.set("Everything here is spelled right.", caret: 0, in: fieldB)
        await rig.focus(sawTeh, caret: 3)
        await rig.check()
        let (issue, after) = try await acceptFirstIssue(of: sawTeh, in: sawTeh, rig)
        await rig.access.set(after, caret: 3, in: fieldA)

        await rig.pipeline.receive(.focused(fieldB))
        await rig.pipeline.receive(.focused(fieldA))
        await rig.check()
        #expect(await rig.pipeline.lastPublished.checked == true)
        #expect(await rig.pipeline.lastPublished.write == recheck(issue, .notRechecked))
    }
}

private let sawTeh = "I saw teh logs again today."
private let tehGuesses = ["teh": ["the", "ten", "tea", "tech"]]
private let unchanged = FakeEngine { request, _ in .success(request.text) }

@Suite(.timeLimit(.minutes(1)))
struct IssueDetailTests {
    private func spellingIssue(_ rig: Rig, in text: String = sawTeh) async throws -> Issue {
        await rig.focus(text)
        await rig.check()
        return try #require(await rig.visible().first { $0.source == .spelling })
    }

    @Test func aSpellingIssueCarriesItsKindAndTheFirstTwoOtherGuesses() async throws {
        let rig = Rig(makeSettings(model: false), guesses: tehGuesses)
        let issue = try await spellingIssue(rig)
        #expect(issue.kind == .spelling)
        #expect(issue.edit.replacement == "the")
        #expect(issue.alternatives.map(\.replacement) == ["ten", "tea"])
    }

    @Test func aModelIssueIsClassified() async {
        let rig = Rig(makeSettings(), engine: .correcting(["word": "wordt"]), misspellings: [:])
        await rig.focus("Ik heb gezien dat het word uitgerold.")
        await rig.check()
        #expect(await rig.pipeline.lastPublished.issues.map(\.kind) == [.verbForm])
        #expect(await rig.pipeline.lastPublished.issues.map(\.alternatives) == [[]])
    }

    @Test func aNeverTouchGuessIsNotOfferedAndTheNextOneIs() async throws {
        let rig = Rig(makeSettings(model: false, neverTouch: ["ten"]), guesses: tehGuesses)
        let issue = try await spellingIssue(rig)
        #expect(issue.alternatives.map(\.replacement) == ["tea", "tech"])
    }

    @Test func acceptingAnAlternativeWritesItsText() async throws {
        let rig = Rig(makeSettings(model: false), guesses: tehGuesses)
        let issue = try await spellingIssue(rig)
        #expect(await rig.pipeline.accept(issue.id, alternative: "tea") == .replaced)
        let written = try #require(await rig.access.replacements.last)
        #expect(await rig.access.replacements.count == 1)
        let result = (sawTeh as NSString).replacingCharacters(in: NSRange(location: written.range.location, length: written.range.length), with: written.text)
        #expect(result == "I saw tea logs again today.")
        #expect(written.expected == issue.expected)
        #expect(written.field == fieldA)
        #expect(await rig.pipeline.lastPublished.issues.isEmpty)
    }

    @Test func anUnknownAlternativeIsRefused() async throws {
        let rig = Rig(makeSettings(model: false), guesses: tehGuesses)
        let issue = try await spellingIssue(rig)
        #expect(await rig.pipeline.accept(issue.id, alternative: "tech") == .failed)
        #expect(await rig.pipeline.accept(issue.id, alternative: "") == .failed)
        #expect(await rig.access.replacements.isEmpty)
        #expect(await rig.pipeline.lastPublished.issues.map(\.id) == [issue.id])
    }

    @Test func aWordBannedAfterwardsLeavesTheAlternativesAndCannotBeAccepted() async throws {
        let settings = makeSettings(model: false)
        let rig = Rig(settings, guesses: tehGuesses)
        let issue = try await spellingIssue(rig)
        #expect(issue.alternatives.map(\.replacement) == ["ten", "tea"])

        var banned = settings
        banned.addNeverTouch("tea")
        await rig.update(banned)
        let shown = try #require(await rig.pipeline.lastPublished.issues.first)
        #expect(shown.id == issue.id)
        #expect(shown.alternatives.map(\.replacement) == ["ten"])
        #expect(await rig.pipeline.accept(issue.id, alternative: "tea") == .failed)
        #expect(await rig.access.replacements.isEmpty)
        #expect(await rig.pipeline.accept(issue.id, alternative: "ten") == .replaced)
        #expect(await rig.access.replacements.count == 1)
    }

    @Test func aStrippedGuessIsRefusedAndTheOneThatMovedUpIsAcceptedByItsText() async throws {
        let settings = makeSettings(model: false)
        let rig = Rig(settings, guesses: tehGuesses)
        let issue = try await spellingIssue(rig)
        #expect(issue.alternatives.map(\.replacement) == ["ten", "tea"])

        var banned = settings
        banned.addNeverTouch("ten")
        await rig.update(banned)
        #expect(await rig.pipeline.lastPublished.issues.first?.alternatives.map(\.replacement) == ["tea"])
        #expect(await rig.pipeline.accept(issue.id, alternative: "ten") == .failed)
        #expect(await rig.access.replacements.isEmpty)

        #expect(await rig.pipeline.accept(issue.id, alternative: "tea") == .replaced)
        let written = try #require(await rig.access.replacements.last)
        let result = (sawTeh as NSString).replacingCharacters(in: NSRange(location: written.range.location, length: written.range.length), with: written.text)
        #expect(result == "I saw tea logs again today.")
    }

    @Test func aModelIssueIsClassifiedWithTheOraclesFacts() async {
        let rig = Rig(makeSettings(), engine: .correcting(["wrod": "word"]), guesses: ["wrod": ["word"]])
        await rig.focus("Ik heb gezien dat het wrod uitgerold.")
        await rig.check()
        let model = await rig.modelIssues()
        #expect(model.map(\.word) == ["wrod"])
        #expect(model.map(\.kind) == [.spelling])
    }

    @Test func hidingAKindRepublishesWithoutIt() async {
        let text = "Ik heb gezien dat het word uitgerold.\nWe saw teh logs again today."
        let settings = makeSettings()
        let rig = Rig(settings, engine: .correcting(["word": "wordt", "teh": "the"]))
        await rig.focus(text)
        await rig.check()
        #expect(await rig.pipeline.lastPublished.issues.map(\.kind) == [.verbForm, .spelling])
        #expect(await rig.pipeline.lastPublished.checked)
        let requestsBefore = await rig.engine.requests.count
        let spellingBefore = await rig.spelling.calls.count

        var hiding = settings
        hiding.hide(.verbForm)
        await rig.update(hiding)
        #expect(await rig.pipeline.lastPublished.issues.map(\.kind) == [.spelling])
        #expect(await rig.pipeline.lastPublished.checked)
        rig.pass()
        await rig.pipeline.drain()
        #expect(await rig.engine.requests.count == requestsBefore)
        #expect(await rig.spelling.calls.count == spellingBefore)

        await rig.update(settings)
        #expect(await rig.pipeline.lastPublished.issues.map(\.kind) == [.verbForm, .spelling])
    }

    @Test func theSnapshotIsNotCheckedUntilTheCaretsParagraphIsEvenWhenOthersAre() async {
        let first = "I saw teh logs again today."
        let second = "We found teh other file too."
        let edited = "We found teh other file now."
        let rig = Rig(makeSettings(model: false), guesses: tehGuesses)
        await rig.focus(first + "\n" + second, caret: first.utf16.count + 3)
        await rig.check()
        #expect(await rig.pipeline.lastPublished.checked == true)

        await rig.spelling.hold(edited)
        await rig.access.set(first + "\n" + edited, caret: first.utf16.count + 3, in: fieldA)
        await rig.pipeline.receive(.edited(fieldA))
        rig.pass()
        await rig.spelling.waitForCalls(of: edited, 1)
        #expect(await rig.pipeline.lastPublished.checked == false)

        await rig.spelling.release(edited)
        await rig.pipeline.drain()
        #expect(await rig.pipeline.lastPublished.checked == true)
    }

    @Test func theSnapshotSaysCheckedOnceAResultIsIn() async {
        let clean = "Everything here is spelled right."
        let rig = Rig(makeSettings(), engine: unchanged)
        await rig.spelling.hold(clean)
        await rig.focus(clean)
        rig.pass()
        await rig.spelling.waitForCalls(of: clean, 1)
        #expect(await rig.pipeline.lastPublished.checked == false)
        #expect(await rig.pipeline.lastPublished.issues.isEmpty)

        await rig.spelling.release(clean)
        await rig.pipeline.drain()
        #expect(await rig.pipeline.lastPublished.checked == true)
        #expect(await rig.pipeline.lastPublished.issues.isEmpty)

        await rig.pipeline.setPaused(true)
        #expect(await rig.pipeline.lastPublished.checked == false)
    }

    @Test func theSnapshotIsNotCheckedWhileTheCaretsModelCheckRuns() async {
        let rig = Rig(makeSettings(), engine: .correcting(["teh": "the", "paris": "Paris"], gated: true))
        await rig.focus(flew, caret: 3)
        rig.pass()
        await rig.engine.waitForRequests(1)
        #expect(await rig.visible().map(\.source) == [.spelling])
        #expect(await rig.pipeline.lastPublished.checked == false)

        await rig.engine.release(0)
        await rig.pipeline.drain()
        #expect(await rig.pipeline.lastPublished.checked == true)
        #expect(await rig.modelIssues().map(\.word) == ["teh", "paris"])
        #expect(await rig.pipeline.lastPublished.issues.contains { $0.source == .model })
    }
}
