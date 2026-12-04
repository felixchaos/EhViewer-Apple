import SwiftUI
import EhModels
import EhAPI

/// Page-local composer. Editing starts from the original BBCode rather than
/// the rendered list, so a save cannot silently strip existing formatting.
struct CommentComposerView: View {
    let isEditing: Bool
    let loadOriginal: () async throws -> String
    let post: (String) async throws -> GalleryCommentList
    let onPosted: (GalleryCommentList) -> Void

    @FocusState private var editorFocused: Bool
    @State private var text = ""
    @State private var isLoadingOriginal = false
    @State private var hasOriginal = false
    @State private var originalRequest = UUID()
    @State private var submitRequest: UUID?
    @State private var errorMessage: String?

    private var canSubmit: Bool {
        (!isEditing || hasOriginal) && !isLoadingOriginal && submitRequest == nil
            && !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(isEditing ? "编辑评论" : "发表评论")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                if submitRequest != nil {
                    ProgressView().controlSize(.small)
                } else {
                    Button(isEditing ? "保存" : "发表") { submitRequest = UUID() }
                        .disabled(!canSubmit)
                        .accessibilityIdentifier("gallery-comment-submit")
                }
            }
            ZStack(alignment: .topLeading) {
                TextEditor(text: $text)
                    .scrollContentBackground(.hidden)
                    .frame(height: 76)
                    .focused($editorFocused)
                    .disabled((isEditing && !hasOriginal) || submitRequest != nil)
                    .accessibilityIdentifier("gallery-comment-input")
                if text.isEmpty {
                    Text(isLoadingOriginal ? "正在获取原文" : "评论内容")
                        .foregroundStyle(.secondary)
                        .padding(.top, 8)
                        .padding(.leading, 5)
                        .allowsHitTesting(false)
                }
            }
            if let errorMessage {
                Text(errorMessage).font(.footnote).foregroundStyle(.red)
                if isEditing && !hasOriginal && !isLoadingOriginal {
                    Button("重试") { originalRequest = UUID() }
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(.regularMaterial)
        .task(id: originalRequest) { await prepare() }
        .task(id: submitRequest) {
            guard submitRequest != nil else { return }
            await submit()
        }
    }

    private func prepare() async {
        guard isEditing else {
            editorFocused = true
            return
        }
        isLoadingOriginal = true
        errorMessage = nil
        defer { isLoadingOriginal = false }
        do {
            let original = try await loadOriginal()
            guard !Task.isCancelled else { return }
            text = original
            hasOriginal = true
            editorFocused = true
        } catch {
            guard !Task.isCancelled else { return }
            errorMessage = "无法获取评论原文。"
        }
    }

    private func submit() async {
        errorMessage = nil
        defer { submitRequest = nil }
        do {
            let list = try await post(text)
            guard !Task.isCancelled else { return }
            onPosted(list)
        } catch {
            guard !Task.isCancelled else { return }
            errorMessage = EhError.localizedMessage(for: error)
        }
    }
}

struct CommentComposeTarget {
    let comment: GalleryComment?
    var id: Int64 { comment?.id ?? -1 }
}
