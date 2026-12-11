import SwiftUI
import EhSettings

// MARK: - FavoriteSlotPicker (对齐 Android FavoritesActivity 收藏夹选择器)

nonisolated enum FavoriteSlotPickerPurpose: Equatable {
    case addFavorite
    case moveToCloud

    var allowsLocalFolder: Bool { self == .addFavorite }
    var allowsRemember: Bool { self == .addFavorite }

    /// Nil is an intentional no-op (one-off moves and cancellation). The
    /// standard picker still clears an old default when Remember is off.
    func defaultSlotUpdate(selectedSlot: Int?, remember: Bool) -> Int? {
        guard allowsRemember, let selectedSlot else { return nil }
        return remember ? selectedSlot : -2
    }
}

struct FavoriteSlotPicker: View {
    let onSelect: (Int) -> Void
    let onCancel: () -> Void
    var purpose: FavoriteSlotPickerPurpose = .addFavorite

    /// 「记住这个收藏夹，下次不再询问」。
    ///
    /// 对齐 Android CommonOperations.addToFavorites：它用的是
    /// ListCheckBoxDialogBuilder，勾选后把所选 slot 存进 defaultFavSlot，
    /// 之后收藏直接落到那个夹子不再弹窗；不勾则把默认清成 INVALID。
    /// 我们此前完全没有这个开关，用户每次收藏都要选一遍。
    @State private var remember = false

    private func finish(_ slot: Int?) {
        if let update = purpose.defaultSlotUpdate(selectedSlot: slot, remember: remember) {
            AppSettings.shared.defaultFavSlot = update
        }
        if let slot {
            onSelect(slot)
        } else {
            onCancel()
        }
    }

    var body: some View {
        NavigationStack {
            List {
                // 本地收藏 (对齐 Android FAV_CAT_LOCAL = -1)
                if purpose.allowsLocalFolder {
                    Button {
                        finish(-1)
                    } label: {
                        HStack {
                            Image(systemName: "internaldrive")
                                .foregroundStyle(.secondary)
                            Text("本地收藏")
                                .foregroundStyle(.primary)
                            Spacer()
                        }
                    }
                }

                // 云端收藏 0-9 (对齐 Android favCatArray)
                ForEach(0..<10) { slot in
                    Button {
                        finish(slot)
                    } label: {
                        HStack {
                            Image(systemName: "heart.fill")
                                .foregroundStyle(favSlotColor(slot))
                            Text(AppSettings.shared.favCatName(slot))
                                .foregroundStyle(.primary)
                            Spacer()
                            let count = AppSettings.shared.favCount(slot)
                            if count > 0 {
                                Text("\(count)")
                                    .foregroundStyle(.secondary)
                                    .font(.subheadline)
                            }
                        }
                    }
                }

                if purpose.allowsRemember {
                    Section {
                        Toggle("记住这个收藏夹，下次不再询问", isOn: $remember)
                    } footer: {
                        Text("后续收藏将加入所选收藏夹。可在「我的 → 设置 → 收藏」恢复「每次询问」。")
                    }
                }
            }
            .navigationTitle("选择收藏夹")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { finish(nil) }
                }
            }
        }
    }

    static func favSlotColor(_ slot: Int) -> Color {
        let colors: [Color] = [.red, .orange, .yellow, .green, .cyan, .blue, .purple, .pink, .brown, .gray]
        return slot >= 0 && slot < colors.count ? colors[slot] : .secondary
    }

    private func favSlotColor(_ slot: Int) -> Color {
        Self.favSlotColor(slot)
    }
}
