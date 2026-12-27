import Testing
@testable import PerfLimiterCore

@Suite struct TheBusyAnswer {
    private func app(_ name: String, _ cores: Double?, bytes: UInt64 = 1, limitable: Bool = true) -> WhatIsBusy.App {
        .init(name: name, cores: cores, bytes: bytes, limitable: limitable)
    }
    private func ask(_ apps: [WhatIsBusy.App], gpu: Double = 0, pressure: Int = 1) -> WhatIsBusy.Answer {
        WhatIsBusy.answer(apps: apps, logicalCPUs: 16, gpuUsage: gpu, memoryPressure: pressure)
    }
    @Test func theBusiestAppIsNamedWithHalfItsUseToTry() {
        let a = ask([app("Mail", 0.1), app("Exporter", 5.4)])
        #expect(a.lines == ["Exporter is using the most CPU time: 5.4 of 16 cores."])
        #expect(a.tryOn == "Exporter" && a.cores == 2.5)
    }
    @Test func nothingToTryWhenNothingIsBusy() {
        let a = ask([app("Mail", 0.1)])
        #expect(a.lines == ["No app is using much CPU time right now."] && a.tryOn == nil)
        #expect(ask([app("Mail", nil)]).lines == ["Still measuring."])
    }
    @Test func aProtectedAppIsNamedButNotOffered() {
        let a = ask([app("WindowServer", 3, limitable: false), app("Editor", 1.6)])
        #expect(a.lines[0].hasPrefix("WindowServer") && a.tryOn == "Editor" && a.cores == 0.5)
    }
    @Test func theGPUAndMemoryAreSaidPlainly() {
        let a = ask([app("A", 1, bytes: 5), app("B", 0.2, bytes: 9)], gpu: 0.9, pressure: 2)
        #expect(a.lines.count == 3 && a.lines[1].contains("whole Mac") && a.lines[2].contains("B holds the most"))
    }
}
