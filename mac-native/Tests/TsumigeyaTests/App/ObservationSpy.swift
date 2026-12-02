// 观察通知的判据：`AppStore` 迁移到 `@Observable` 后没有 `objectWillChange`，界面只在读过的属性变化时重算。
// 测试追踪某个派生读法，对应源头变化必须让它重新求值。
//
// 不在 `onChange` 里自动重挂：`onChange` 在被观察属性的写操作进行中同步回调，此时再读同一属性（`arm()` 会先读一遍）
// 属于重叠访问，运行时会直接 trap。需要多次计数就显式再调一次 `watch`，每次都从 0 开始。
import Foundation
import Observation

/// 记录某个读法被观察机制重新求值的次数。
@MainActor
final class ObservationSpy {
    private final class Box: @unchecked Sendable {
        var count = 0
    }

    private let box = Box()

    /// 到目前为止观察到的重新求值次数。
    var count: Int { box.count }

    /// 挂上对 `read` 的观察，并把计数清零。
    func watch(_ read: @MainActor @escaping () -> Void) {
        box.count = 0
        withObservationTracking {
            read()
        } onChange: { [box] in
            // 只记账，不在这里重新读被观察对象（见文件头）。
            MainActor.assumeIsolated { box.count += 1 }
        }
    }
}
