import CoreGraphics
import Foundation
import Testing
@testable import SkaldPlatform27

private let a = CGRect(x: 10, y: 100, width: 30, height: 14), b = a.offsetBy(dx: 0, dy: -40)

@Test func theLagRunsFromTheLastScrollToTheLastChange() {
    var trace = ScrollLagTrace()
    trace.scrolled(.trackpad, at: .milliseconds(0))
    trace.sampled(a, at: .milliseconds(10))
    trace.scrolled(.momentum, at: .milliseconds(100))
    trace.sampled(a, at: .milliseconds(110))
    trace.sampled(b, at: .milliseconds(180))
    trace.sampled(b, at: .milliseconds(190))
    #expect(trace.kind == .momentum)
    #expect(trace.lag == .milliseconds(80))
    #expect(!trace.isSettled(at: .milliseconds(1179)))
    #expect(trace.isSettled(at: .milliseconds(1180)))
}

@Test func boundsThatNeverChangeAfterTheLastScrollLagZero() {
    var trace = ScrollLagTrace()
    trace.sampled(a, at: .milliseconds(0))
    trace.scrolled(.wheel, at: .milliseconds(50))
    trace.sampled(a, at: .milliseconds(60))
    #expect(trace.lag == .zero)
}

@Test func aTraceStillChangingFiveSecondsAfterTheLastScrollGivesUp() {
    var trace = ScrollLagTrace()
    trace.scrolled(.wheel, at: .zero)
    #expect(!trace.gaveUp(at: .milliseconds(4999)))
    #expect(trace.gaveUp(at: .seconds(5)))
    #expect(ScrollLagTrace().lag == nil)
}

@Test func aGestureWithoutBoundsHasNoLagAndALateCatchUpIsUnsettled() {
    var blind = ScrollLagTrace()
    blind.scrolled(.wheel, at: .zero)
    blind.sampled(nil, at: .milliseconds(10))
    #expect(blind.lag == nil)
    var late = ScrollLagTrace()
    late.scrolled(.wheel, at: .zero)
    late.sampled(a, at: .milliseconds(10))
    #expect(!late.isUnsettled)
    late.checkedFinally(b)
    #expect(late.isUnsettled)
    var lost = ScrollLagTrace()
    lost.scrolled(.wheel, at: .zero)
    lost.sampled(a, at: .milliseconds(10))
    lost.checkedFinally(nil)
    #expect(lost.isUnsettled)
    var steady = ScrollLagTrace()
    steady.scrolled(.wheel, at: .zero)
    steady.sampled(a, at: .milliseconds(10))
    steady.checkedFinally(a)
    #expect(!steady.isUnsettled)
}

@Test func theCeilingIsTheLargestLagRoundedUpAndNeedsTwentySettledGestures() {
    let twenty: [Duration?] = Array(repeating: .milliseconds(40), count: 19) + [.milliseconds(101)]
    #expect(ScrollLagSummary.ceiling(twenty) == .milliseconds(150))
    #expect(ScrollLagSummary.ceiling(Array(repeating: .zero, count: 20)) == .milliseconds(50))
    #expect(ScrollLagSummary.ceiling(Array(twenty.dropLast())) == nil)
    #expect(ScrollLagSummary.ceiling(Array(twenty.dropLast()) + [nil]) == nil)
    #expect(ScrollLagSummary.ceiling(byKind: [.wheel: twenty, .trackpad: twenty, .momentum: Array(repeating: .milliseconds(200), count: 20)]) == .milliseconds(200))
    #expect(ScrollLagSummary.ceiling(byKind: [.wheel: twenty, .trackpad: twenty]) == nil)
}

@Test func theReportHoldsLagsPerAppAndKindAndTheAppsCeiling() throws {
    let twenty: [Duration?] = Array(repeating: .milliseconds(40), count: 19) + [.milliseconds(101)]
    let report = ScrollLagSummary.json(byApp: [
        "com.example.full": [.wheel: twenty, .trackpad: twenty, .momentum: twenty],
        "com.example.partial": [.wheel: [.milliseconds(30), nil]],
    ])
    let root = try #require(JSONSerialization.jsonObject(with: report) as? [String: Any])
    let full = try #require(root["com.example.full"] as? [String: Any])
    #expect(full["ceilingMs"] as? Int == 150)
    let wheel = try #require((full["lagsMs"] as? [String: [Any]])?["wheel"])
    #expect(wheel.count == 20)
    let partial = try #require(root["com.example.partial"] as? [String: Any])
    #expect(partial["ceilingMs"] is NSNull)
    let lags = try #require((partial["lagsMs"] as? [String: [Any]])?["wheel"])
    #expect(lags.count == 2)
    #expect(lags[0] as? Int == 30)
    #expect(lags[1] is NSNull)
}

#if DEBUG
@Test func theDriveStaysOnItsField() {
    let others = (1...11).map { "other \($0)" }
    let point = CGPoint(x: 100, y: 200)
    #expect(!ScrollDriveCheck.onTarget(frontmostPID: 2, drivePID: 1, hitChain: ["field"], field: "field", cursor: point, point: point))
    #expect(ScrollDriveCheck.onTarget(frontmostPID: 1, drivePID: 1, hitChain: ["field"], field: "field", cursor: point, point: point))
    #expect(ScrollDriveCheck.onTarget(frontmostPID: 1, drivePID: 1, hitChain: ["text", "field"], field: "field", cursor: point, point: point))
    #expect(ScrollDriveCheck.onTarget(frontmostPID: 1, drivePID: 1, hitChain: Array(others.dropLast()) + ["field"], field: "field", cursor: point, point: point))
    #expect(!ScrollDriveCheck.onTarget(frontmostPID: 1, drivePID: 1, hitChain: others + ["field"], field: "field", cursor: point, point: point))
    #expect(!ScrollDriveCheck.onTarget(frontmostPID: 1, drivePID: 1, hitChain: ["other window", "app"], field: "field", cursor: point, point: point))
    #expect(!ScrollDriveCheck.onTarget(frontmostPID: 1, drivePID: 1, hitChain: [], field: "field", cursor: point, point: point))
    #expect(!ScrollDriveCheck.onTarget(frontmostPID: nil, drivePID: 1, hitChain: ["field"], field: "field", cursor: point, point: point))
    #expect(!ScrollDriveCheck.onTarget(frontmostPID: 1, drivePID: 1, hitChain: ["field"], field: "field", cursor: nil, point: point))
    #expect(!ScrollDriveCheck.onTarget(frontmostPID: 1, drivePID: 1, hitChain: ["field"], field: "field", cursor: CGPoint(x: 102, y: 200), point: point))
    #expect(!ScrollDriveCheck.onTarget(frontmostPID: 1, drivePID: 1, hitChain: ["field"], field: "field", cursor: CGPoint(x: 98, y: 200), point: point))
    #expect(!ScrollDriveCheck.onTarget(frontmostPID: 1, drivePID: 1, hitChain: ["field"], field: "field", cursor: CGPoint(x: 100, y: 202), point: point))
    #expect(!ScrollDriveCheck.onTarget(frontmostPID: 1, drivePID: 1, hitChain: ["field"], field: "field", cursor: CGPoint(x: 100, y: 198), point: point))
    #expect(ScrollDriveCheck.onTarget(frontmostPID: 1, drivePID: 1, hitChain: ["field"], field: "field", cursor: CGPoint(x: 101, y: 199), point: point))
    #expect(ScrollDriveCheck.onTarget(frontmostPID: 1, drivePID: 1, hitChain: ["field"], field: "field", cursor: CGPoint(x: 99, y: 201), point: point))
}

@Test(arguments: ScrollKind.allCases)
func aGestureStopsAtTheFirstEventOffItsField(kind: ScrollKind) async {
    var asked = 0
    var steps: [ScrollStep] = []
    let finished = await ScrollDriveCheck.post(
        kind, down: true,
        onTarget: {
            asked += 1
            return asked == 1
        },
        emit: { steps.append($0) },
        pause: { _ in }
    )
    #expect(!finished)
    #expect(steps.count == 1)
    #expect(asked == 2)
}

@Test func aMomentumGestureStopsAtItsFirstMomentumEventOffItsField() async {
    var asked = 0
    var steps: [ScrollStep] = []
    let finished = await ScrollDriveCheck.post(
        .momentum, down: true,
        onTarget: {
            asked += 1
            return asked <= 8
        },
        emit: { steps.append($0) },
        pause: { _ in }
    )
    #expect(!finished)
    #expect(steps.count == 8)
    #expect(steps.allSatisfy { $0.momentum == 0 })
    #expect(asked == 9)
}
#endif
