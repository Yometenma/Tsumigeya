import SwiftUI
import TsumigeyaCore
import UniformTypeIdentifiers

struct SaveManagementSheet: View {
    @Bindable var store: IOSAppStore
    let game: GameRecord
    @Environment(\.dismiss) private var dismiss

    @State private var listing: SaveListing?
    @State private var exportedArchiveURL: URL?
    @State private var showImportPicker = false
    @State private var isBusy = false
    @State private var message: String?
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            List {
                Section(L("存档操作")) {
                    Button {
                        Task { await runExport() }
                    } label: {
                        Label(L("打包并导出存档（含 SHA-256 清单）"), systemImage: "square.and.arrow.up")
                    }
                    .disabled(isBusy || !(listing?.hasSaves ?? false))

                    if let exportedArchiveURL {
                        ShareLink(item: exportedArchiveURL) {
                            Label(L("分享 / 存储刚导出的存档包"), systemImage: "paperplane.fill")
                        }
                    }

                    Button {
                        showImportPicker = true
                    } label: {
                        Label(L("导入 Tsumigeya 存档包 (.zip)"), systemImage: "square.and.arrow.down")
                    }
                    .disabled(isBusy)
                }

                if let errorMessage {
                    Section {
                        Text(errorMessage).font(.footnote).foregroundStyle(.red)
                    }
                } else if let message {
                    Section {
                        Text(message).font(.footnote).foregroundStyle(.secondary)
                    }
                }

                Section(L("存档目录与条目")) {
                    if let dir = listing?.dir {
                        Text(dir)
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                    } else {
                        Text(L("尚未探测到存档目录（请先进入游戏存一次档）。"))
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }

                    if let items = listing?.items, !items.isEmpty {
                        ForEach(items) { item in
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.displayTitle).font(.subheadline)
                                    Text(item.name).font(.caption2.monospaced()).foregroundStyle(.secondary)
                                }
                                Spacer()
                                if let size = item.size {
                                    Text(ByteCountFormatter.string(fromByteCount: size, countStyle: .file))
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle(L("存档管理"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L("关闭")) { dismiss() }
                }
            }
            .fileImporter(
                isPresented: $showImportPicker,
                allowedContentTypes: [.zip],
                allowsMultipleSelection: false
            ) { result in
                if case .success(let urls) = result, let url = urls.first {
                    Task { await runImport(from: url) }
                }
            }
            .onAppear { refresh() }
        }
    }

    private func refresh() {
        listing = store.listSaves(for: game)
    }

    private func runExport() async {
        isBusy = true
        errorMessage = nil
        message = nil
        defer { isBusy = false }
        do {
            let url = try await store.exportSaveArchive(for: game)
            exportedArchiveURL = url
            message = L("存档包已生成：%@", url.lastPathComponent)
        } catch let err as SaveArchiveError {
            errorMessage = err.message
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func runImport(from url: URL) async {
        isBusy = true
        errorMessage = nil
        message = nil
        defer { isBusy = false }
        do {
            let imported = try await store.importSaveArchive(from: url, for: game)
            message = L("导入完成，已写入 %lld 个文件（旧档已备份）。", imported.files.count)
            refresh()
        } catch let err as SaveArchiveError {
            errorMessage = err.message
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
