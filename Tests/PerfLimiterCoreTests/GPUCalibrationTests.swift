import Testing
import Foundation
@testable import PerfLimiterCore

@Suite struct GPUCalibrationRecord {
    private let record = GPUCalibration(watts: 68, date: Date(timeIntervalSince1970: 0), source: .measured, system: "Version 27.3 (Build A)")
    private func note(_ r: GPUCalibration?, _ figure: Double, _ system: String) -> String {
        GPUCalibration.note(r, figure: figure, system: system, date: { _ in "1 January" })
    }
    @Test func saysWhenAndWhereItWasMeasured() {
        #expect(note(record, 68, "Version 27.3 (Build A)") == "Measured on 1 January, Version 27.3 (Build A).")
        var typed = record; typed.source = .typed
        #expect(note(typed, 68, record.system).hasPrefix("Typed in"))
    }
    @Test func aDifferentMacOSMakesItStale() {
        #expect(record.isStale(system: "Version 27.4 (Build B)") && !record.isStale(system: record.system))
        #expect(note(record, 68, "Version 27.4 (Build B)").hasSuffix("calibrate again."))
    }
    @Test func anotherFigureIsNotCredited() {
        #expect(note(record, 40, record.system).contains("not measured"))
        #expect(note(nil, 68, record.system).contains("not measured"))
    }
    @Test func theResultNeverClaimsARefusedFigure() {
        #expect(GPUCalibration.result(measured: 66.4, kept: 66) == "Full GPU load drew 66 W. That is now 100 %.")
        let hot = GPUCalibration.result(measured: 40, kept: 68)
        #expect(hot.contains("stays at 68 W") && !hot.contains("That is now"))
        #expect(GPUCalibration.result(measured: nil, kept: 68).contains("Could not measure"))
    }
    @Test func theRecordSurvivesSaving() throws {
        let back = try JSONDecoder().decode(GPUCalibration.self, from: JSONEncoder().encode(record))
        #expect(back == record)
    }
}
