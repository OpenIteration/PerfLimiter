// The records in shared/<name>/v1 that the Mac and the Windows app describe the same way. The types
// live here, not in the app: nothing in the app writes these records yet. See shared/README.md.
import Testing
import Foundation

private let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    .appendingPathComponent("shared")

/// What makes a record wrong although every field can be read. nil = fine.
private protocol SharedRecord: Codable { var problem: String? { get } }

private enum Evidence: String, Codable { case unit, simulated, vm, physical, untested }

private struct ReadingRecord: SharedRecord {
    enum Status: String, Codable { case measured, estimated, missing }
    var quantity, scope: String, partOf: String?, status: Status, value: Double?, unit, source: String, missingReason: String?
    var time: Date, monotonicSeconds, ageSeconds: Double, segment: Int
    var problem: String? {
        if status == .missing { return value != nil ? "missing with a value" : (missingReason ?? "").isEmpty ? "missing without a reason" : nil }
        return value == nil ? "\(status.rawValue) without a value" : nil
    }
}

private struct CapabilityRecord: SharedRecord {
    enum Answer: String, Codable { case yes, no, unknown }
    struct Finding: Codable { var answer: Answer, evidence: Evidence }
    var control, device, os: String, driver: String?
    var found, readable, mayChange, effectMeasured, restoreVerified: Finding
    var problem: String? {
        [found, readable, mayChange, effectMeasured, restoreVerified].contains { $0.answer == .yes && $0.evidence == .untested }
            ? "a yes that nobody tested" : nil
    }
    /// A write to a pretend device proves nothing about this one.
    var provenHere: Bool { [found, readable, effectMeasured, restoreVerified].allSatisfy { $0.answer == .yes && $0.evidence == .physical } }
}

private struct GoalRecord: SharedRecord {
    struct Requirement: Codable { var quantity: String, atLeast, atMost: Double?, unit: String }
    var id, task: String, requirements: [Requirement], preferences, allowed, excluded, consented: [String], expires: Date
    var problem: String? {
        if !Set(consented).isSubset(of: allowed) { return "consent for a control that is not allowed" }
        return requirements.contains { $0.atLeast == nil && $0.atMost == nil } ? "a requirement without a bound" : nil
    }
    var conflicts: [String] {
        let both = allowed.filter(excluded.contains).map { "\($0) is both allowed and excluded" }
        let apart = Set(requirements.map(\.quantity)).sorted().compactMap { q -> String? in
            let mine = requirements.filter { $0.quantity == q }
            guard let low = mine.compactMap(\.atLeast).max(), let high = mine.compactMap(\.atMost).min(), low > high else { return nil }
            return "\(q) has no room between \(Int(low)) and \(Int(high))"
        }
        return both + apart
    }
}

private struct PlanRecord: SharedRecord {
    struct Circumstances: Codable { var device, owner, powerSource, basedOn: String }
    struct Change: Codable { var control, from, to, unit: String, reversible: Bool }
    struct Range: Codable { var quantity: String, low, high: Double, unit: String }
    var id, goal: String, madeAt, expires: Date, madeFor: Circumstances, changes: [Change], predicted: Range?
    var uncertainty: String, durationSeconds: Double, stopWhen, alternatives: [String]
    var problem: String? {
        if let p = predicted, p.low > p.high { return "a range that runs backwards" }
        return stopWhen.isEmpty ? "nothing that would stop it" : nil
    }
    func expiredBy(_ now: Circumstances, at: Date) -> [String] {
        [(at >= expires, "time"), (now.device != madeFor.device, "device"), (now.owner != madeFor.owner, "owner"),
         (now.powerSource != madeFor.powerSource, "powerSource"), (now.basedOn != madeFor.basedOn, "basedOn")].filter(\.0).map(\.1)
    }
}

private struct SessionRecord: SharedRecord {
    enum Step: String, Codable, CaseIterable { case preview, validate, apply, readBack, observe, release, verify, report }
    enum Result: String, Codable { case done, failed }
    enum Effect: String, Codable { case measured, notSeen, unknown }
    enum Restoration: String, Codable { case verified, pending, notNeeded }
    struct Done: Codable { var step: Step, result: Result }
    struct Control: Codable { var control, requested: String, readBack: String?, effect: Effect, restoration: Restoration }
    var id, plan: String, approved: [String], steps: [Done], controls: [Control]
    var problem: String? {
        if !Set(controls.map(\.control)).isSubset(of: approved) { return "a control nobody approved" }
        let order = steps.map { Step.allCases.firstIndex(of: $0.step)! }
        if zip(order, order.dropFirst()).contains(where: { $0 >= $1 }) { return "steps out of order" }
        // One may be left out only after another failed. A record that stops early is still under way.
        let failed = steps.first { $0.result == .failed }.map { Step.allCases.firstIndex(of: $0.step)! } ?? Step.allCases.count
        if order.enumerated().contains(where: { $0 != $1 && $1 <= failed }) { return "a step left out although none had failed" }
        // Also a failed write may have changed something, so from here on every control has to be accounted for.
        if let apply = steps.first(where: { $0.step == .apply }).map({ Step.allCases.firstIndex(of: $0.step)! }) {
            if failed < apply { return "applied although a check before it failed" }
            if Set(controls.map(\.control)) != Set(approved) { return "written, but an approved control is not listed" }
            if controls.contains(where: { $0.restoration == .notNeeded }) { return "written, yet giving back is called not needed" }
        }
        let verified = steps.contains { $0.step == .verify && $0.result == .done }
        return !verified && controls.contains { $0.restoration == .verified } ? "verified without the verify step" : nil
    }
    var restorePending: [String] { controls.filter { $0.restoration == .pending }.map(\.control) }
}

/// One file: its good records with what is expected of each, and the ones every reader refuses.
private struct Examples<R: SharedRecord> {
    var good: [(about: String, record: R, expected: [String: Any])] = []
    var refused: [(why: String, record: R)] = []

    init(_ name: String) throws {
        let data = try Data(contentsOf: folder.appendingPathComponent("\(name)/v1/examples.json"))
        let root = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(root["schema"] as? String == "perflimiter.\(name).v1")
        func record(_ entry: [String: Any]) throws -> R {
            let raw = try #require(entry["record"] as? [String: Any])
            let r: R = try decoded(raw)
            // Written again it must be the same: a key the type does not know would be lost here.
            let encoder = JSONEncoder(); encoder.dateEncodingStrategy = .iso8601
            #expect(try JSONSerialization.jsonObject(with: encoder.encode(r)) as? NSDictionary == raw as NSDictionary, "\(name): \(entry["about"] ?? entry["why"] ?? "")")
            return r
        }
        for e in try #require(root["records"] as? [[String: Any]]) { good.append((try #require(e["about"] as? String), try record(e), e)) }
        for e in try #require(root["refused"] as? [[String: Any]]) { refused.append((try #require(e["why"] as? String), try record(e))) }
        #expect(!good.isEmpty && !refused.isEmpty)
        for g in good { #expect(g.record.problem == nil, "\(name): \(g.about)") }
        for r in refused { #expect(r.record.problem == r.why) }
    }
}
private func decoded<T: Decodable>(_ json: Any) throws -> T {
    let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .iso8601
    return try decoder.decode(T.self, from: JSONSerialization.data(withJSONObject: json))
}

/// Every name and value in a record, however deep.
private func pairs(_ json: Any) -> [(name: String, value: Any)] {
    if let o = json as? [String: Any] { return o.flatMap { [($0.key, $0.value)] + pairs($0.value) } }
    return (json as? [Any] ?? []).flatMap(pairs)
}

@Suite struct SharedRecords {
    /// A second reader is written from the README: it has to name every field, and what it says of all five has to hold in all five.
    @Test(arguments: ["reading", "capability", "goal", "plan", "session"]) func theReadmeDescribes(_ name: String) throws {
        let readme = try String(contentsOf: folder.appendingPathComponent("README.md"), encoding: .utf8)
        let start = try #require(readme.range(of: "\n**\(name.capitalized).** "))
        let part = readme[start.upperBound...].components(separatedBy: "\n\n**").first!.components(separatedBy: "\n## ").first!
        let root = try JSONSerialization.jsonObject(with: Data(contentsOf: folder.appendingPathComponent("\(name)/v1/examples.json"))) as? [String: Any]
        let entries = (root?["records"] as? [[String: Any]] ?? []) + (root?["refused"] as? [[String: Any]] ?? [])
        let fields = entries.flatMap { pairs($0["record"] ?? [:]) }
        #expect(Set(fields.map(\.name)).filter { !part.contains("`\($0)`") }.sorted() == [])
        #expect(fields.filter { $0.name == "evidence" }.allSatisfy { Evidence(rawValue: $0.value as? String ?? "") != nil })
    }
    @Test func readings() throws {
        let all = try Examples<ReadingRecord>("reading").good.map(\.record)
        #expect(Set(all.map(\.status)).count == 3)
        // The clock on the wall ran 90 minutes through the sleep, the elapsed one a few seconds.
        let gpu = all.filter { $0.quantity == "gpu.power" }
        #expect(gpu.map(\.segment) == [1, 2] && gpu.allSatisfy { $0.partOf == "chip.power" })
    }
    @Test func capabilities() throws {
        for g in try Examples<CapabilityRecord>("capability").good { #expect(g.expected["provenHere"] as? Bool == g.record.provenHere, "\(g.about)") }
    }
    @Test func goals() throws {
        for g in try Examples<GoalRecord>("goal").good { #expect(g.expected["conflicts"] as? [String] == g.record.conflicts, "\(g.about)") }
    }
    @Test func plansExpireWhenTheirCircumstancesChange() throws {
        struct Check: Decodable { var at: Date, now: PlanRecord.Circumstances, expiredBy: [String] }
        let plans = try Examples<PlanRecord>("plan").good
        for g in plans {
            for c: Check in try decoded(try #require(g.expected["checks"])) as [Check] { #expect(g.record.expiredBy(c.now, at: c.at) == c.expiredBy) }
        }
        #expect(plans.contains { $0.record.predicted == nil })
    }
    @Test func sessions() throws {
        for g in try Examples<SessionRecord>("session").good { #expect(g.expected["restorePending"] as? [String] == g.record.restorePending, "\(g.about)") }
    }
}
