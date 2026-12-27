// NeverSlow.swift: who the person's "Never pause" list means.
//
// They type an app as they see it. The work is often done by helper apps inside it and by
// programs it starts, which have names of their own. So an entry covers, ignoring case:
//   • a program of that name;
//   • every program inside an app bundle whose file name or shown name is the entry;
//   • everything such a program started.
import Foundation

public enum NeverSlow {
    private static func key(_ s: String) -> String {
        let t = s.trimmingCharacters(in: .whitespaces).lowercased()
        return t.hasSuffix(".app") ? String(t.dropLast(4)) : t
    }

    /// Every ".app" folder `path` lies in, outermost first.
    public static func bundles(of path: String) -> [String] {
        let parts = path.split(separator: "/", omittingEmptySubsequences: false)
        return parts.indices.dropLast().filter { parts[$0].lowercased().hasSuffix(".app") }.map { parts[...$0].joined(separator: "/") }
    }

    /// Is this program itself on the list (not counting who started it)?
    /// `shownNames` gives what a bundle calls itself, besides its file name.
    public static func lists(name: String, path: String, entries: Set<String>, shownNames: (String) -> [String]) -> Bool {
        if entries.isEmpty { return false }
        let file = { (p: String) in String(p.split(separator: "/").last ?? "") }
        if entries.contains(key(name)) || entries.contains(key(file(path))) { return true }
        return bundles(of: path).contains { b in entries.contains(key(file(b))) || shownNames(b).contains { entries.contains(key($0)) } }
    }

    public static func entries(_ typed: [String]) -> Set<String> { Set(typed.map(key).filter { !$0.isEmpty }) }

    /// Everything among `records` that the list covers.
    public static func covered(_ records: [ProcessRecord], typed: [String], shownNames: (String) -> [String]) -> Set<ProcessIdentity> {
        let want = entries(typed)
        if want.isEmpty { return [] }
        let byPID = Dictionary(records.map { ($0.id.pid, $0) }, uniquingKeysWith: { a, _ in a })
        var out = Set(records.filter { lists(name: $0.name, path: $0.path, entries: want, shownNames: shownNames) }.map(\.id))
        for r in records where !out.contains(r.id) {
            var at = r, chain = [r.id]
            while chain.count < 32, let up = byPID[at.parent], up.id != at.id, up.id.startedNoLaterThan(at.id) {
                if out.contains(up.id) { out.formUnion(chain); break }
                at = up; chain.append(up.id)
            }
        }
        return out
    }
}
