// The order of Disable and Uninstall, with every step pretended.
import Testing
import Foundation
@testable import PerfLimiter

private final class Fake {
    var done: [String] = []
    var restore = RestoreResult.restored
    var installed = true
    var helperGoes = true
    var loginFails = false

    var steps: RemovalSteps {
        RemovalSteps(
            restore: { self.done.append("restore"); $0(self.restore) },
            helperInstalled: { self.installed },
            removeHelper: { reply in
                self.done.append("helper")
                if self.helperGoes { self.installed = false }
                reply(self.helperGoes, self.helperGoes ? "" : "-128")
            },
            removeLogin: {
                self.done.append("login")
                if self.loginFails { throw CocoaError(.featureUnsupported) }
            },
            deleteHistory: { self.done.append("history") },
            removeSettings: { self.done.append("settings") })
    }
    func run(_ choices: RemovalChoices) -> RemovalResult? {
        var result: RemovalResult?
        steps.run(choices) { result = $0 }
        return result
    }
}

@Suite struct RemovalOrder {
    @Test func settingsAreKeptUnlessTicked() {
        #expect(!RemovalChoices().removeSettings)
        #expect(!RemovalChoices(uninstall: true).removeSettings)
        let fake = Fake()
        #expect(fake.run(RemovalChoices(uninstall: true)) == .done)
        #expect(fake.done == ["restore", "helper", "login"])
    }
    @Test func settingsGoLast() {
        let fake = Fake()
        var choices = RemovalChoices(uninstall: true)
        choices.deleteHistory = true; choices.removeSettings = true
        #expect(fake.run(choices) == .done)
        #expect(fake.done == ["restore", "helper", "login", "history", "settings"])
    }
    @Test func nothingIsRemovedAfterAStepThatFailed() {
        var choices = RemovalChoices(uninstall: true)
        choices.removeSettings = true; choices.deleteHistory = true

        let pending = Fake(); pending.restore = .pending(["Fan"])
        #expect(pending.run(choices) == .restorePending(["Fan"]))
        #expect(pending.done == ["restore"])

        // The uninstall script checks the record itself and stops when it cannot read it.
        let unreadable = Fake(); unreadable.restore = .recordUnreadable; unreadable.helperGoes = false
        _ = unreadable.run(choices)
        #expect(unreadable.done == ["restore", "helper"])
        let keepHelper = Fake(); keepHelper.restore = .recordUnreadable
        #expect(keepHelper.run(RemovalChoices(removeHelper: false, deleteHistory: true)) == .recordUnreadable)
        #expect(keepHelper.done == ["restore"])

        let cancelled = Fake(); cancelled.helperGoes = false
        _ = cancelled.run(choices)
        #expect(cancelled.done == ["restore", "helper"])

        let login = Fake(); login.loginFails = true
        _ = login.run(choices)
        #expect(login.done == ["restore", "helper", "login"])
    }
}

@Suite struct SettingsRemovalFiles {
    private func folder(_ files: [String]) throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("pl-remove-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        for f in files { try Data("x".utf8).write(to: dir.appendingPathComponent(f)) }
        return dir
    }
    @Test func keptHistoryStaysAndSettingsGo() throws {
        let dir = try folder(["journal.json", "optimize.json", "history.csv"])
        defer { try? FileManager.default.removeItem(at: dir) }
        var preferences = 0
        SettingsRemoval(directory: dir, removePreferences: { preferences += 1 }).run()
        #expect(preferences == 1)
        #expect(try FileManager.default.contentsOfDirectory(atPath: dir.path) == ["history.csv"])
    }
    /// The next start would otherwise drop what is older than 7 days.
    @Test func aKeptHistoryKeepsItsLength() throws {
        let name = "removal-test-\(UUID().uuidString)", d = try #require(UserDefaults(suiteName: name))
        defer { d.removePersistentDomain(forName: name) }
        func after(_ days: Int?) -> (Any?, Any?) {
            d.set(30, forKey: "historyRetentionDays"); d.set("cpu", forKey: "menuBarStyle")
            SettingsRemoval.clear(d, domain: name, keepingHistoryFor: days)
            return (d.object(forKey: "historyRetentionDays"), d.object(forKey: "menuBarStyle"))
        }
        let kept = after(30); #expect(kept.0 as? Int == 30 && kept.1 == nil)
        let gone = after(nil); #expect(gone.0 == nil && gone.1 == nil)
        #expect(after(7).0 == nil)
    }
    @Test func anEmptiedFolderGoesToo() throws {
        let dir = try folder(["journal.json"])
        SettingsRemoval(directory: dir, removePreferences: {}).run()
        #expect(!FileManager.default.fileExists(atPath: dir.path))
    }
}
