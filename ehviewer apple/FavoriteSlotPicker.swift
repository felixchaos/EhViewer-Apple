import SwiftUI
import EhModels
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

extension View {
    /// CommonOperations.addToFavorites for a gallery without a default folder: the 添加收藏
    /// dialog for `pending`, then the chosen folder through GalleryActionService.addToFavorites.
    func ehAddToFavorites(_ pending: Binding<GalleryInfo?>) -> some View {
        ehWindowOverlay(isPresented: pending.wrappedValue != nil) {
            if let gallery = pending.wrappedValue {
                FavoriteSlotPicker(
                    onSelect: { slot in
                        pending.wrappedValue = nil
                        Task { await GalleryActionService.shared.addToFavorites(gallery, slot: slot) }
                    },
                    onCancel: { pending.wrappedValue = nil })
            }
        }
    }
}

/// CommonOperations.addToFavorites: ListCheckBoxDialogBuilder titled 添加收藏 with 本地收藏 and
/// the ten cloud folders, and 记住收藏夹 under them. Checked, the folder becomes the default and
/// later favourites skip the dialog; unchecked, the default is cleared. A tap outside cancels.
/// Moving favourites (FavoritesScene) lists the cloud folders only, under 移动收藏.
/// Shown in the window layer (`ehWindowOverlay`).
struct FavoriteSlotPicker: View {
    let onSelect: (Int) -> Void
    let onCancel: () -> Void
    var purpose: FavoriteSlotPickerPurpose = .addFavorite

    @State private var remember = false

    /// Row index → slot: 本地收藏 is FAV_CAT_LOCAL (-1), then folders 0-9.
    private var slots: [Int] { (purpose.allowsLocalFolder ? [-1] : []) + Array(0..<10) }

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
        EhListDialog(
            title: purpose.allowsRemember ? "添加收藏" : "移动收藏",
            items: slots.map { $0 < 0 ? "本地收藏" : AppSettings.shared.favCatName($0) },
            identifier: "favorite-slot-dialog",
            checkBox: purpose.allowsRemember
                ? EhListDialogCheckBox(title: "记住收藏夹", isOn: $remember, identifier: "favorite-slot-remember")
                : nil,
            onSelect: { finish(slots[$0]) },
            onCancel: { finish(nil) })
    }
}
