// The release and variant fields of the bundled model table.
import Testing
@testable import PerfLimiterCore

@Suite struct ModelReleaseAndVariant {
    let models = ModelReferenceTable.bundled.models

    @Test func everyEntryHasBoth() {
        for m in models {
            #expect(m.release?.isEmpty == false, "\(m.label)")
            #expect(m.variant?.isEmpty == false, "\(m.label)")
        }
    }
    /// A year written in Apple's name for the model is the release; the size is in the variant.
    @Test func theyAgreeWithTheLabel() {
        for m in models {
            let variant = m.variant ?? ""
            for part in variant.components(separatedBy: ", ") { #expect(m.label.contains(part), "\(m.label): \(part)") }
            #expect(!variant.contains("202"), "\(m.label): the year belongs in release")
            if m.label.contains(", 202") || m.label.contains("Nov 202") { #expect(m.label.hasSuffix((m.release ?? "?") + ")"), "\(m.label)") }
        }
    }
    @Test func examples() {
        let t = ModelReferenceTable.bundled
        #expect(t.lookup("Mac16,5")?.release == "2024" && t.lookup("Mac16,5")?.variant == "16-inch")
        #expect(t.lookup("Mac15,6")?.release == "Nov 2023" && t.lookup("Mac15,6")?.variant == "14-inch")
        #expect(t.lookup("Mac14,2")?.release == "2022" && t.lookup("Mac14,2")?.variant == "M2")
        #expect(t.lookup("Mac18,1")?.release == "2026" && t.lookup("Mac18,1")?.variant == "14-inch, M6")
    }
}
