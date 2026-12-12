//
//  DownloadsSearchDialog.swift
//  ehviewer apple
//
//  Android download_search_dialog + DownloadSearchController.gotoSearch: an AlertDialog with
//  the message 搜索画廊 over a SearchBar card (big_download on the left, the magnifier on the
//  right), 取消 and 确定. Tapping the title edits it with the search history and tag
//  completions below; the magnifier, the keyboard's search key and 确定 apply the text.
//

#if os(iOS)
import SwiftUI

struct DownloadsSearchDialog: View {
    /// The SearchBar's text; the scene keeps it between openings, as Android keeps the dialog.
    @Binding var text: String
    /// The resting title: the applied key, else the hint.
    let appliedKey: String
    let onApply: (String) -> Void
    /// 取消: setSearchKey(null), then an empty search.
    let onClear: () -> Void
    let onCancel: () -> Void

    @State private var isEditing = false
    @State private var fieldFocus = false
    @State private var history: [String] = []
    @State private var suggestionHeight: CGFloat = 0

    var body: some View {
        EhAlertDialog(title: nil, identifier: "downloads-search-dialog", buttons: [
            EhDialogButton("取消", identifier: "downloads-search-cancel", action: onClear),
            EhDialogButton("确定", identifier: "downloads-search-apply") { apply() },
        ], onCancel: onCancel) {
            VStack(alignment: .leading, spacing: 0) {
                // setMessage(download_search_gallery)
                Text("搜索画廊")
                    .font(.system(size: EhDialogMetrics.messageSize))
                    .foregroundStyle(EhColor.textPrimary)
                    .padding(.horizontal, EhDialogMetrics.padding)
                    .padding(.top, EhDialogMetrics.padding)
                // gallery_search_bar_margin_h / _margin_v
                searchBar
                    .padding(.horizontal, 6)
                    .padding(.top, EhSearchBarMetrics.topMargin)
                    .padding(.bottom, 8)
            }
        }
        .onAppear { history = GallerySearchHistory.load() }
    }

    private var searchBar: some View {
        EhSearchBarCard(
            title: appliedKey.isEmpty ? "输入关键字" : appliedKey,
            isEditing: isEditing,
            restingAction: .init(symbol: "magnifyingglass", label: "搜索", identifier: "downloads-search-magnify"),
            leadingDrawable: "big_download",
            titleIdentifier: "downloads-search-title",
            onTitleTap: {
                isEditing = true
                fieldFocus = true
            },
            // onClickRightIcon: applySearch, in both states.
            onRestingAction: { apply() },
            onExitEditing: { isEditing = false },
            onClear: { text = "" },
            editingAction: .init(symbol: "magnifyingglass", label: "搜索", identifier: "downloads-search-magnify"),
            onEditingAction: { apply() },
            field: {
                EhTokenSearchField(
                    text: $text, tokens: .constant([]), placeholder: "输入关键字",
                    accessibilityID: "downloads-search-field",
                    isFocused: $fieldFocus,
                    allowsProgrammaticFocus: true,
                    onSubmit: { apply() }
                )
                .frame(height: 24)
            },
            below: { suggestions }
        )
    }

    /// SearchBar.updateSuggestions: the shared search history, then tag completions written
    /// `namespace:tag` (setIsComeFromDownload).
    @ViewBuilder
    private var suggestions: some View {
        if isEditing {
            EhHairline()
            ScrollView {
                GalleryQuerySuggestionRows(
                    query: text, completionText: text, history: history,
                    identifierPrefix: "downloads-query",
                    onRemoveHistory: { history = GallerySearchHistory.remove($0) },
                    onPickHistory: { text = $0 },
                    onPickTag: { text = GallerySearchQuery.insertingSuggestion($0, into: text, localDownload: true) },
                    onOpenLink: nil
                )
                .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { suggestionHeight = $0 }
            }
            .scrollDismissesKeyboard(.never)
            .frame(height: min(suggestionHeight, 240))
        }
    }

    /// SearchBar.applySearch: the trimmed text goes into the search history, then applies
    /// and closes the dialog (startSearching dismisses it).
    private func apply() {
        let query = text.trimmingCharacters(in: .whitespacesAndNewlines)
        history = GallerySearchHistory.record(query)
        fieldFocus = false
        onApply(query)
    }
}
#endif
