import Foundation
import GameController

/// 将蓝牙/有线实体手柄（Xbox / DualSense / Switch Pro / MFi）统一映射为 Web 引擎标准键盘事件，
/// 解决 RPG Maker / Tyrano / EasyRPG / Ren'Py / Godot / Flash 作品在 iPad/iPhone 上的手柄兼容问题。
@MainActor
final class GameControllerBridge {
    private weak var webViewBox: WebViewControllerBox?
    private var observers: [NSObjectProtocol] = []
    private var pressedDirections: Set<String> = []
    private let deadzone: Float = 0.35

    var onConnectionChanged: ((Bool) -> Void)?

    var isConnected: Bool {
        !GCController.controllers().isEmpty
    }

    init(webViewBox: WebViewControllerBox) {
        self.webViewBox = webViewBox
    }

    func start() {
        stop()
        for controller in GCController.controllers() {
            attach(controller)
        }
        onConnectionChanged?(isConnected)

        let center = NotificationCenter.default
        observers.append(
            center.addObserver(forName: .GCControllerDidConnect, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    for controller in GCController.controllers() {
                        self.attach(controller)
                    }
                    self.onConnectionChanged?(self.isConnected)
                }
            }
        )
        observers.append(
            center.addObserver(forName: .GCControllerDidDisconnect, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.releaseAllDirections()
                    self.onConnectionChanged?(self.isConnected)
                }
            }
        )
    }

    func stop() {
        for observer in observers {
            NotificationCenter.default.removeObserver(observer)
        }
        observers.removeAll()
        for controller in GCController.controllers() {
            detach(controller)
        }
        releaseAllDirections()
    }

    private func attach(_ controller: GCController) {
        guard let gamepad = controller.extendedGamepad else { return }

        gamepad.dpad.valueChangedHandler = { [weak self] _, x, y in
            Task { @MainActor [weak self] in
                self?.updateDirections(x: x, y: y)
            }
        }
        gamepad.leftThumbstick.valueChangedHandler = { [weak self] _, x, y in
            Task { @MainActor [weak self] in
                self?.updateDirections(x: x, y: y)
            }
        }

        bindButton(gamepad.buttonA, key: "Enter", code: "Enter", keyCode: 13)
        bindButton(gamepad.buttonB, key: "Escape", code: "Escape", keyCode: 27)
        bindButton(gamepad.buttonX, key: "Shift", code: "ShiftLeft", keyCode: 16)
        bindButton(gamepad.buttonY, key: "Control", code: "ControlLeft", keyCode: 17)
        bindButton(gamepad.leftShoulder, key: "PageUp", code: "PageUp", keyCode: 33)
        bindButton(gamepad.rightShoulder, key: "PageDown", code: "PageDown", keyCode: 34)
        bindButton(gamepad.buttonMenu, key: "Escape", code: "Escape", keyCode: 27)
    }

    private func detach(_ controller: GCController) {
        guard let gamepad = controller.extendedGamepad else { return }
        gamepad.dpad.valueChangedHandler = nil
        gamepad.leftThumbstick.valueChangedHandler = nil
        gamepad.buttonA.pressedChangedHandler = nil
        gamepad.buttonB.pressedChangedHandler = nil
        gamepad.buttonX.pressedChangedHandler = nil
        gamepad.buttonY.pressedChangedHandler = nil
        gamepad.leftShoulder.pressedChangedHandler = nil
        gamepad.rightShoulder.pressedChangedHandler = nil
        gamepad.buttonMenu.pressedChangedHandler = nil
    }

    private func bindButton(_ button: GCControllerButtonInput, key: String, code: String, keyCode: Int) {
        button.pressedChangedHandler = { [weak self] _, _, pressed in
            Task { @MainActor [weak self] in
                guard let box = self?.webViewBox else { return }
                if pressed {
                    box.sendKeyDown(key, code: code, keyCode: keyCode)
                } else {
                    box.sendKeyUp(key, code: code, keyCode: keyCode)
                }
            }
        }
    }

    private func updateDirections(x: Float, y: Float) {
        syncDirection("ArrowLeft", code: "ArrowLeft", keyCode: 37, active: x < -deadzone)
        syncDirection("ArrowRight", code: "ArrowRight", keyCode: 39, active: x > deadzone)
        syncDirection("ArrowUp", code: "ArrowUp", keyCode: 38, active: y > deadzone)
        syncDirection("ArrowDown", code: "ArrowDown", keyCode: 40, active: y < -deadzone)
    }

    private func syncDirection(_ key: String, code: String, keyCode: Int, active: Bool) {
        guard let box = webViewBox else { return }
        let wasActive = pressedDirections.contains(key)
        if active && !wasActive {
            pressedDirections.insert(key)
            box.sendKeyDown(key, code: code, keyCode: keyCode)
        } else if !active && wasActive {
            pressedDirections.remove(key)
            box.sendKeyUp(key, code: code, keyCode: keyCode)
        }
    }

    private func releaseAllDirections() {
        let map: [(String, Int)] = [
            ("ArrowLeft", 37), ("ArrowUp", 38), ("ArrowRight", 39), ("ArrowDown", 40)
        ]
        for (key, keyCode) in map where pressedDirections.contains(key) {
            webViewBox?.sendKeyUp(key, code: key, keyCode: keyCode)
        }
        pressedDirections.removeAll()
    }
}
