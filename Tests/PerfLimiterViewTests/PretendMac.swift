@testable import PerfLimiter

extension AppModel {
    /// The Mac that belongs to a pretend helper: with a GPU limit and two fans, as that helper has them.
    /// A build machine is a virtual Mac without either, and what the app offers must not depend on where the tests run.
    @discardableResult func onPretendMac() -> AppModel { chip.hasGPUPowerCap = true; chip.fanCount = 2; return self }
}
