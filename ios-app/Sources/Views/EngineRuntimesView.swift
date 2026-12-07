import SwiftUI
import TsumigeyaCore

struct EngineRuntimesView: View {
    @Bindable var store: IOSAppStore

    var body: some View {
        NavigationStack {
            List {
                Section(L("内置 Web 引擎（开箱即用）")) {
                    runtimeRow(
                        name: "RPG Maker MV / MZ",
                        detail: L("本地 127.0.0.1 服务 + WKWebView，支持 save/ 存档互通、实时翻译、修改器与触屏控制。"),
                        ready: true)
                    runtimeRow(
                        name: "TyranoScript",
                        detail: L("本地服务 + WKWebView，支持实时翻译、修改器面板与触屏控制。"),
                        ready: true)
                    runtimeRow(
                        name: "HTML5 / Web (Ren'Py Web / Godot Web)",
                        detail: L("包含 index.html 的 Web 导出作品可直接启动。"),
                        ready: true)
                }

                Section(L("按需下载 WebAssembly 引擎")) {
                    VStack(alignment: .leading, spacing: 8) {
                        runtimeRow(
                            name: "EasyRPG (RPG Maker 2000/2003)",
                            detail: L("官方 EasyRPG Player WebAssembly 运行时，用于运行 RPG Maker 2000/2003 作品。"),
                            ready: store.isEasyRPGInstalled)

                        if store.isDownloadingEasyRPG {
                            ProgressView(value: store.easyRPGDownloadProgress)
                        } else if store.isEasyRPGInstalled {
                            Button(role: .destructive) {
                                Task { await store.removeEasyRPGRuntime() }
                            } label: {
                                Label(L("清理 EasyRPG 缓存"), systemImage: "trash")
                            }
                            .font(.footnote)
                        } else {
                            Button {
                                Task { await store.downloadEasyRPGRuntime() }
                            } label: {
                                Label(L("下载 EasyRPG WebAssembly 运行时"), systemImage: "arrow.down.circle.fill")
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                        }
                    }
                    .padding(.vertical, 4)
                }

                Section(L("原生 C++ iOS 运行库（XCFramework）")) {
                    ForEach(NativeEngineKind.allCases) { kind in
                        let linked = NativeRuntimeBridge.isLinked(kind)
                        runtimeRow(
                            name: kind.displayName,
                            detail: linked
                                ? L("已链接 %@，可直接启动对应游戏。", kind.frameworkName)
                                : L("未链接 %@。在 Mac 执行 ios-app/scripts/build-native-runtimes.sh 编译并拖入 Xcode 后即自动激活。", kind.frameworkName),
                            ready: linked)
                    }
                }

                Section(L("iOS 暂不支持运行的引擎（支持入库与备份）")) {
                    runtimeRow(
                        name: "Wine (Windows .exe)",
                        detail: L("受 iOS 沙盒与 JIT 限制无法运行 Windows 可执行文件。"),
                        ready: false)
                    runtimeRow(
                        name: "KiriKiri / Siglus / 桌面版 Ren'Py & Godot",
                        detail: L("可正常入库管理元数据、封面与存档备份，但无法在 iOS 直接启动桌面原包。"),
                        ready: false)
                }
            }
            .navigationTitle(L("运行库"))
            .refreshable {
                await store.refreshRuntimeStatuses()
            }
        }
    }

    private func runtimeRow(name: String, detail: String, ready: Bool) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(name).font(.headline)
                Spacer()
                Label(ready ? L("就绪") : L("未激活"), systemImage: ready ? "checkmark.circle.fill" : "minus.circle")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(ready ? .green : .secondary)
            }
            Text(detail)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 2)
    }
}
