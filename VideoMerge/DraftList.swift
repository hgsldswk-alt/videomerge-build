import SwiftUI

@MainActor
struct DraftList: View {
    @ObservedObject var model: VideoModel
    let close: () -> Void
    @State private var edit: Edit?
    @State private var name = ""
    @FocusState private var editingName: Bool

    private enum Edit: Equatable {
        case rename(UUID), delete(UUID)
    }

    var body: some View {
        VStack(spacing: 10) {
            if model.drafts.isEmpty {
                VStack(spacing: 10) {
                    Image("FilmJoin").resizable().scaledToFit().frame(maxWidth: 112).accessibilityHidden(true)
                    Text(L.text("draft.empty")).font(.footnote).foregroundStyle(Theme.muted)
                }.padding(16).frame(maxWidth: .infinity).card()
            }
            ForEach(Array(model.drafts.enumerated()), id: \.element.id) { index, draft in
                VStack(spacing: 0) {
                    row(draft, index: index)
                    if edit == .rename(draft.id) { renameForm(draft) }
                    if edit == .delete(draft.id) { deleteForm(draft) }
                }.card()
            }
            if let issue = model.issue {
                InlineIssue(key: issue) { model.issue = nil }
            }
        }
    }

    private func row(_ draft: ProjectDraft, index: Int) -> some View {
        HStack(spacing: 4) {
            Button {
                model.openDraft(draft)
                if model.screen == .editor { close() }
            } label: {
                IconRow(icon: "film.stack", color: index.isMultiple(of: 2) ? Theme.peach : Theme.cream,
                        title: draft.title, detail: draft.updated.formatted(date: .abbreviated, time: .shortened),
                        status: L.format("editor.count", draft.slots.count))
            }
            .buttonStyle(.plain).accessibilityIdentifier("draft.open.\(index)")
            Button {
                name = draft.title
                edit = .rename(draft.id)
            } label: {
                Image(systemName: "pencil").frame(width: 44, height: 44).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityLabel(L.text("draft.rename")).accessibilityIdentifier("draft.rename.\(index)")
            Button {
                editingName = false
                edit = .delete(draft.id)
            } label: {
                Image(systemName: "trash").frame(width: 44, height: 44).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityLabel(L.text("draft.delete")).accessibilityIdentifier("draft.delete.\(index)")
        }.padding(.horizontal, 10)
    }

    private func renameForm(_ draft: ProjectDraft) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            TextField(L.text("draft.name"), text: $name).textFieldStyle(.roundedBorder).focused($editingName)
                .task { editingName = true }
            HStack {
                Button(L.text("common.cancel")) { edit = nil }.frame(minHeight: 44)
                Spacer()
                Button(L.text("draft.save")) {
                    model.renameDraft(draft.id, to: name)
                    edit = nil
                }.frame(minHeight: 44)
            }
        }.padding(.horizontal, 12)
    }

    private func deleteForm(_ draft: ProjectDraft) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(L.text("draft.deletePrompt")).font(.footnote)
            HStack {
                Button(L.text("common.cancel")) { edit = nil }.frame(minHeight: 44)
                Spacer()
                Button(L.text("draft.delete"), role: .destructive) {
                    model.deleteDraft(draft.id)
                    edit = nil
                }.frame(minHeight: 44)
            }
        }.padding(.horizontal, 12)
    }
}
