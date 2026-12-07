import SwiftUI
import TsumigeyaCore

struct RootTabView: View {
    @Bindable var store: IOSAppStore

    var body: some View {
        TabView {
            LibraryView(store: store)
                .tabItem {
                    Label(L("游戏库"), systemImage: "books.vertical")
                }

            EngineRuntimesView(store: store)
                .tabItem {
                    Label(L("运行库"), systemImage: "cpu")
                }

            SettingsView(store: store)
                .tabItem {
                    Label(L("设置"), systemImage: "gearshape")
                }
        }
        .overlay(alignment: .top) {
            VStack(spacing: 8) {
                if let warning = store.dataDirWarning {
                    bannerView(
                        text: L("数据目录已降级到：%@", warning.switchedTo),
                        color: .orange,
                        dismiss: nil)
                }
                if let error = store.errorBanner {
                    bannerView(text: error, color: .red) {
                        store.errorBanner = nil
                    }
                } else if let status = store.statusBanner {
                    bannerView(text: status, color: .accentColor) {
                        store.statusBanner = nil
                    }
                }
            }
            .padding(.horizontal)
            .padding(.top, 8)
        }
    }

    private func bannerView(text: String, color: Color, dismiss: (() -> Void)?) -> some View {
        HStack(spacing: 10) {
            Text(text)
                .font(.footnote)
                .foregroundStyle(.white)
                .lineLimit(3)
            Spacer(minLength: 4)
            if let dismiss {
                Button(action: dismiss) {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.white.opacity(0.85))
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(color.gradient, in: RoundedRectangle(cornerRadius: 12))
        .shadow(radius: 4, y: 2)
    }
}
