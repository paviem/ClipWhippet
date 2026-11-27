import ClipWhippetCore
import SwiftUI

struct PanelView: View {
    @ObservedObject var state: PanelState
    let blobs: BlobStore
    /// Called with an action and the row index it applies to.
    let onAction: (PanelAction, Int) -> Void
    /// Called with image or PDF files dropped on the panel.
    let onDropFiles: ([URL]) -> Void

    @FocusState private var searchFocused: Bool
    @State private var dropTargeted = false

    var body: some View {
        VStack(spacing: 0) {
            searchField
            filterBar
            Divider()
            if state.results.isEmpty {
                emptyState
            } else {
                resultsList
            }
            Divider()
            footer
        }
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(.separator, lineWidth: 0.5))
        .overlay {
            if dropTargeted {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(Color.accentColor.opacity(0.12))
                    .strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
                    .overlay {
                        Label("Drop to read text", systemImage: "doc.text.magnifyingglass")
                            .font(.headline)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .background(.regularMaterial, in: Capsule())
                    }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .dropDestination(for: URL.self) { urls, _ in
            let readable = urls.filter { $0.isFileURL && DocumentReader.canRead($0) }
            guard !readable.isEmpty else { return false }
            onDropFiles(readable)
            return true
        } isTargeted: { dropTargeted = $0 }
        .onChange(of: state.focusRequest) {
            // Focus once the panel has become key.
            DispatchQueue.main.async { searchFocused = true }
        }
    }

    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
            TextField("Search clipboard history", text: $state.query)
                .textFieldStyle(.plain)
                .font(.title3)
                .focused($searchFocused)
        }
        .padding(.horizontal, 14)
        .padding(.top, 14)
        .padding(.bottom, 10)
    }

    private var filterBar: some View {
        HStack(spacing: 6) {
            ForEach(EntryFilter.allCases) { filter in
                Button(filter.title) { state.filter = filter }
                    .buttonStyle(FilterChipStyle(selected: state.filter == filter))
            }
            Spacer()
        }
        .padding(.horizontal, 12)
        .padding(.bottom, 10)
    }

    private var resultsList: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    ForEach(Array(state.results.enumerated()), id: \.element.id) { index, entry in
                        if let header = sectionHeader(at: index) {
                            Text(header)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 10)
                                .padding(.top, index == 0 ? 2 : 10)
                                .padding(.bottom, 2)
                        }
                        EntryRow(entry: entry, index: index, selected: index == state.selection, blobs: blobs)
                            .id(entry.id)
                            .contentShape(Rectangle())
                            .onTapGesture { onAction(.paste, index) }
                            .onHover { inside in if inside { state.selection = index } }
                            .contextMenu { contextMenu(for: entry, at: index) }
                    }
                }
                .padding(8)
            }
            .onChange(of: state.selection) {
                if let id = state.selectedEntry?.id { proxy.scrollTo(id) }
            }
        }
    }

    @ViewBuilder
    private func contextMenu(for entry: Entry, at index: Int) -> some View {
        Button("Paste") { onAction(.paste, index) }
        Button("Paste as Plain Text") { onAction(.pastePlain, index) }
        if entry.kind == .table {
            Divider()
            Button("Copy as Markdown Table") { onAction(.copyMarkdown, index) }
            Button("Copy as CSV") { onAction(.copyCSV, index) }
        }
        Divider()
        Button(entry.pinned ? "Unpin" : "Pin") { onAction(.togglePin, index) }
        Button("Delete", role: .destructive) { onAction(.delete, index) }
    }

    /// "Pinned" above the pinned block and "Recent" above the rest, when both are present.
    private func sectionHeader(at index: Int) -> String? {
        let results = state.results
        guard results.contains(where: \.pinned) else { return nil }
        if index == 0 { return results[0].pinned ? "Pinned" : "Recent" }
        if results[index - 1].pinned && !results[index].pinned { return "Recent" }
        return nil
    }

    private var emptyState: some View {
        VStack(spacing: 8) {
            Image(systemName: state.query.isEmpty ? "list.clipboard" : "magnifyingglass")
                .font(.system(size: 28))
                .foregroundStyle(.tertiary)
            Text(state.query.isEmpty ? "Nothing here yet" : "No matches")
                .font(.headline)
            Text(state.query.isEmpty ? "Things you copy will appear here." : "Try fewer or shorter words.")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var footer: some View {
        HStack(spacing: 14) {
            KeyHint(keys: "↩", label: "Paste")
            KeyHint(keys: "⇧↩", label: "Plain text")
            KeyHint(keys: "⌘P", label: "Pin")
            KeyHint(keys: "⌘⌫", label: "Delete")
            Spacer()
            KeyHint(keys: "⇥", label: "Filter")
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
    }
}

private struct KeyHint: View {
    let keys: String
    let label: String

    var body: some View {
        HStack(spacing: 4) {
            Text(keys).fontWeight(.semibold)
            Text(label)
        }
    }
}

private struct FilterChipStyle: ButtonStyle {
    let selected: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.callout)
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .foregroundStyle(selected ? Color.white : Color.primary)
            .background(
                Capsule().fill(selected ? Color.accentColor : Color.primary.opacity(configuration.isPressed ? 0.15 : 0.07))
            )
    }
}
