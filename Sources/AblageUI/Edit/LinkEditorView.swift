import AblageCore
import SwiftUI

/// "Link bearbeiten": address and title. ↩ in a field saves.
struct LinkEditorView: View {
    @Bindable var document: LinkDocument
    var session: EditorSession
    @FocusState private var focusedField: Field?

    enum Field: Hashable { case address, title }

    var body: some View {
        Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 12, verticalSpacing: 14) {
            GridRow {
                Text("Adresse")
                    .foregroundStyle(.secondary)
                    .gridColumnAlignment(.trailing)
                TextField("https://", text: $document.address)
                    .textFieldStyle(.roundedBorder)
                    .focused($focusedField, equals: .address)
                    .onSubmit { session.saveAndClose() }
                    .overlay(alignment: .trailing) {
                        if !document.isValid, !document.address.isEmpty {
                            Image(systemName: "exclamationmark.circle.fill")
                                .foregroundStyle(.red)
                                .padding(.trailing, 6)
                                .help(document.validationMessage ?? "")
                        }
                    }
            }
            GridRow {
                Text("Titel")
                    .foregroundStyle(.secondary)
                TextField("Ohne Titel", text: $document.title)
                    .textFieldStyle(.roundedBorder)
                    .focused($focusedField, equals: .title)
                    .onSubmit { session.saveAndClose() }
            }
        }
        .controlSize(.large)
        .padding(.horizontal, 20)
        .padding(.vertical, 22)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .onAppear { focusedField = .address }
    }
}
