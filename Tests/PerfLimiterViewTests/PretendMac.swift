@testable import PerfLimiter

extension AppModel {
    /// The Mac that belongs to a pretend helper: with a GPU limit and two fans, as that helper has them.
    /// A build machine is a virtual Mac without either, and what the app offers must not depend on where the tests run.
    @discardableResult func onPretendMac() -> AppModel { chip.hasGPUPowerCap = true; chip.fanCount = 2; return self }
    /// The app waits 0.35 s before it sends a change. A fixed pause outlasts that only on a quick Mac, so this goes on until the change
    /// has gone out, for five seconds at most. `answered`: and until the helper has answered, for a helper that is not silent on purpose.
    func hasSent(answered: Bool = true) async {
        for _ in 0..<500 where applyWork != nil || (answered && applying) { try? await Task.sleep(nanoseconds: 10_000_000) }
    }
}
