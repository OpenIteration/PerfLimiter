import Testing
import Foundation
@testable import PerfLimiterCore

@Suite struct PanelChoices {
    @Test func atMostThreeArePinned() {
        var p = PanelChoice()
        p.pin(.ane, true)
        #expect(p.pinned == [.cpu, .gpu, .ane] && !p.canPin(.memory))
        p.pin(.memory, true)
        #expect(p.pinned.count == 3)
        p.pin(.cpu, false); p.pin(.memory, true)
        #expect(p.pinned == [.gpu, .ane, .memory])
        p.moveUp(.memory); p.moveUp(.gpu)
        #expect(p.pinned == [.gpu, .memory, .ane])
    }
    @Test func whichComesFirst() {
        var p = PanelChoice()
        #expect(!p.gpuFirst)
        p.putFirst(gpu: true)
        #expect(p.pinned == [.gpu, .cpu] && p.gpuFirst)
        p.putFirst(gpu: false)
        #expect(p.pinned == [.cpu, .gpu])
        p.pin(.gpu, false); p.putFirst(gpu: true)
        #expect(p.gpuFirst && p.pinned == [.cpu], "choosing the order pins nothing")
        p.pin(.gpu, true); #expect(p.gpuFirst && p.pinned == [.gpu, .cpu])
    }
    @Test func pinningAndTheOrderLeaveEachOtherAlone() throws {
        var p = PanelChoice(); p.pin(.cpu, false)
        #expect(!p.gpuFirst && p.pinned == [.gpu], "the menu bar stays CPU, GPU")
        #expect(try JSONDecoder().decode(PanelChoice.self, from: JSONEncoder().encode(p)) == p)
        p.pin(.cpu, true); #expect(!p.gpuFirst && p.pinned == [.cpu, .gpu])
        p.moveDown(.cpu); #expect(p.gpuFirst)
        var three = PanelChoice(); three.pin(.gpu, false); three.pin(.ane, true); three.pin(.memory, true)
        three.putFirst(gpu: true); #expect(three.gpuFirst && three.pinned == [.cpu, .ane, .memory])
        // What 2.5.0 saved keeps its look.
        #expect(try JSONDecoder().decode(PanelChoice.self, from: Data(#"{"pinned":["gpu"]}"#.utf8)).gpuFirst)
    }
    @Test func aStepAlsoPassesReadingsThisMacDoesNotHave() {
        let air = Set(PanelSensor.allCases).subtracting([.fans]), desk = Set(PanelSensor.allCases).subtracting([.battery])
        var p = PanelChoice(); p.move(.memory, by: 1, having: air)
        #expect(p.rows(having: air) == [[.temperature, .chipPower, .macPower], [.battery, .memory]])
        #expect(!PanelChoice().canMove(.fans, by: 1, having: desk) && PanelChoice().canMove(.fans, by: 1))
    }
    @Test func savedChoicesComeBackAndRubbishIsDropped() throws {
        var p = PanelChoice(); p.hide(.fans, true); p.putFirst(gpu: true)
        #expect(try JSONDecoder().decode(PanelChoice.self, from: JSONEncoder().encode(p)) == p)
        let old = try JSONDecoder().decode(PanelChoice.self, from: Data(#"{"pinned":["gpu","gpu","x","cpu","ane","memory"],"hidden":["fans","y"]}"#.utf8))
        #expect(old.pinned == [.gpu, .cpu, .ane] && old.hidden == [.fans])
        #expect(try JSONDecoder().decode(PanelChoice.self, from: Data("{}".utf8)) == PanelChoice())
    }
    @Test func metersMoveBothWaysAndStopAtTheEnds() {
        var p = PanelChoice(); p.pin(.memory, true)
        p.moveDown(.cpu); #expect(p.pinned == [.gpu, .cpu, .memory])
        p.moveDown(.memory); p.moveDown(.ane); p.moveUp(.gpu); #expect(p.pinned == [.gpu, .cpu, .memory])
        p.moveDown(.cpu); p.moveUp(.memory); #expect(p.pinned == [.memory, .gpu, .cpu] || p.pinned == [.gpu, .memory, .cpu])
    }
    @Test func smallReadingsStandWhereTheyDidBefore() {
        #expect(PanelChoice().rows(having: Set(PanelSensor.allCases)) == [[.temperature, .chipPower, .macPower], [.memory, .fans, .battery]])
        #expect(PanelChoice().rows(having: []) == [] && PanelChoice().rows(having: [.battery]) == [[.battery]])
    }
    /// A step passes hidden ones, so that each press of the button can be seen.
    @Test func smallReadingsMovePastHiddenOnes() {
        var p = PanelChoice(); p.hide(.chipPower, true); p.hide(.battery, true)
        p.move(.macPower, by: -1); #expect(p.rows(having: Set(PanelSensor.allCases)) == [[.macPower, .temperature, .memory], [.fans]])
        #expect(!p.canMove(.macPower, by: -1) && !p.canMove(.fans, by: 1) && !p.canMove(.battery, by: -1) && p.canMove(.fans, by: -1))
        let before = p; p.move(.fans, by: 1); p.move(.battery, by: -1); p.move(.fans, by: 0); #expect(p == before)
        p.move(.temperature, by: 1); #expect(p.rows(having: Set(PanelSensor.allCases)).first == [.macPower, .memory, .temperature])
        p.hide(.chipPower, false); p.hide(.battery, false); #expect(Set(p.order) == Set(PanelSensor.allCases) && p.order.count == PanelSensor.allCases.count)
    }
    @Test func theOrderIsKeptAndFilledUp() throws {
        var p = PanelChoice(); p.move(.battery, by: -1); p.hide(.memory, true)
        #expect(try JSONDecoder().decode(PanelChoice.self, from: JSONEncoder().encode(p)) == p)
        let old = try JSONDecoder().decode(PanelChoice.self, from: Data(#"{"order":["fans","x","fans","memory"]}"#.utf8))
        #expect(old.order == [.fans, .memory, .temperature, .chipPower, .macPower, .battery] && old.pinned == [.cpu, .gpu])
    }
    @Test func everyReadingOpensAPlaceThatExists() {
        let all = PanelMetric.allCases.map(PanelReading.meter) + PanelSensor.allCases.map(PanelReading.small)
        for fan in [true, false] { for r in all {
            let p = r.place(hasFan: fan)
            #expect(["limits", "monitor", "optimize", "battery"].contains(p.page) && !r.opens(hasFan: fan, hasGPUCap: fan).isEmpty)
            if let s = p.spot { #expect((PaletteItems.controls.map(\.item) + PaletteItems.settings).contains { $0.page == p.page && $0.spot == s }, "\(r)") }
        } }
        #expect(PanelReading.small(.fans).place(hasFan: true).spot == .fans && PanelReading.meter(.gpu).place(hasFan: true).spot == .gpuLevel)
    }
}
