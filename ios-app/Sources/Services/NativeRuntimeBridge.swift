import Foundation
import UIKit

#if canImport(MkxpzIOS)
import MkxpzIOS
#endif

#if canImport(ONScripterIOS)
import ONScripterIOS
#endif

#if canImport(Krkrsdl2IOS)
import Krkrsdl2IOS
#endif

/// 原生 C++ 引擎（mkxp-z / ONScripter / krkrsdl2）的统一宿主桥接层。
/// 当对应的 `.xcframework` 通过 `ios-app/scripts/build-native-runtimes.sh` 编译并链接进工程后，
/// `isLinked` 自动返回 true 并由宿主视图直接拉起原生渲染器。
enum NativeRuntimeBridge {

    static func isLinked(_ kind: NativeEngineKind) -> Bool {
        switch kind {
        case .mkxpz:
            #if canImport(MkxpzIOS)
            return true
            #else
            return false
            #endif
        case .onscripter:
            #if canImport(ONScripterIOS)
            return true
            #else
            return false
            #endif
        case .krkrsdl2:
            #if canImport(Krkrsdl2IOS)
            return true
            #else
            return false
            #endif
        }
    }

    @MainActor
    static func makeViewController(
        kind: NativeEngineKind,
        gameDir: URL,
        onExit: @escaping () -> Void
    ) -> UIViewController {
        switch kind {
        case .mkxpz:
            #if canImport(MkxpzIOS)
            return MkxpzHostViewController(gameDirectory: gameDir, onExit: onExit)
            #else
            return NativeRuntimeUnavailableViewController(kind: kind, onExit: onExit)
            #endif
        case .onscripter:
            #if canImport(ONScripterIOS)
            return ONScripterHostViewController(gameDirectory: gameDir, onExit: onExit)
            #else
            return NativeRuntimeUnavailableViewController(kind: kind, onExit: onExit)
            #endif
        case .krkrsdl2:
            #if canImport(Krkrsdl2IOS)
            return Krkrsdl2HostViewController(gameDirectory: gameDir, onExit: onExit)
            #else
            return NativeRuntimeUnavailableViewController(kind: kind, onExit: onExit)
            #endif
        }
    }
}

@MainActor
private final class NativeRuntimeUnavailableViewController: UIViewController {
    private let kind: NativeEngineKind
    private let onExit: () -> Void

    init(kind: NativeEngineKind, onExit: @escaping () -> Void) {
        self.kind = kind
        self.onExit = onExit
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        let label = UILabel()
        label.numberOfLines = 0
        label.textAlignment = .center
        label.text = L("当前安装包暂未内置 %@ 运行时。", kind.frameworkName)
        label.translatesAutoresizingMaskIntoConstraints = false

        var config = UIButton.Configuration.filled()
        config.title = L("返回游戏库")
        let button = UIButton(configuration: config, primaryAction: UIAction { [weak self] _ in
            self?.onExit()
        })
        button.translatesAutoresizingMaskIntoConstraints = false

        view.addSubview(label)
        view.addSubview(button)
        NSLayoutConstraint.activate([
            label.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            label.centerYAnchor.constraint(equalTo: view.centerYAnchor, constant: -24),
            label.leadingAnchor.constraint(greaterThanOrEqualTo: view.leadingAnchor, constant: 24),
            label.trailingAnchor.constraint(lessThanOrEqualTo: view.trailingAnchor, constant: -24),
            button.topAnchor.constraint(equalTo: label.bottomAnchor, constant: 20),
            button.centerXAnchor.constraint(equalTo: view.centerXAnchor),
        ])
    }
}
