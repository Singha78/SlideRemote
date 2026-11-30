import SwiftUI

/// Liste de toutes les diapos d'une présentation avec leurs notes, modifiable hors connexion.
struct NotesEditorView: View {
    @EnvironmentObject private var notes: NotesStore
    @EnvironmentObject private var controller: RemoteController
    @Environment(\.dismiss) private var dismiss

    let presentation: String
    var showsCloseButton = false

    @State private var confirmReplace = false
    @State private var confirmClear = false
    @State private var info: String?
    @FocusState private var focusedSlide: Int?

    /// Les miniatures ne sont chargées que si le PC affiche cette même présentation.
    private var isLive: Bool {
        controller.status == .connected && controller.presentationName == presentation
    }

    var body: some View {
        let record = notes.record(presentation)
        let currentId = isLive ? controller.currentSlide?.id : nil

        ScrollViewReader { proxy in
            List {
                if let info {
                    Text(info).font(.footnote).foregroundStyle(.secondary)
                }
                if let record, !record.slides.isEmpty {
                    ForEach(record.slides) { slide in
                        Section {
                            HStack(alignment: .center, spacing: 12) {
                                if isLive {
                                    SlideThumbnail(slide: slide, cornerRadius: 6)
                                        .frame(width: 88)
                                }
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("Diapo \(slide.index)")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(slide.id == currentId ? Color.accentColor : .secondary)
                                    Text(slide.displayTitle)
                                        .font(.subheadline.weight(.medium))
                                        .lineLimit(2)
                                }
                                Spacer(minLength: 0)
                                if slide.hidden {
                                    Image(systemName: "eye.slash").foregroundStyle(.secondary)
                                }
                            }

                            TextField("Vos notes pour cette diapo…",
                                      text: notes.binding(presentation: presentation, slideId: slide.id),
                                      axis: .vertical)
                                .lineLimit(2...14)
                                .focused($focusedSlide, equals: slide.id)

                            if !slide.pptNotes.isEmpty,
                               notes.note(presentation: presentation, slideId: slide.id).isEmpty {
                                Button {
                                    notes.setNote(slide.pptNotes, presentation: presentation, slideId: slide.id)
                                } label: {
                                    Label("Reprendre les notes du fichier PowerPoint", systemImage: "arrow.down.doc")
                                        .font(.footnote)
                                }
                            }
                        }
                        .id(slide.id)
                    }
                } else {
                    Text("La liste des diapositives n'est pas encore connue. Connectez-vous au PC avec cette présentation ouverte.")
                        .foregroundStyle(.secondary)
                }
            }
            .listStyle(.insetGrouped)
            .scrollDismissesKeyboard(.interactively)
            .onAppear {
                if let currentId {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                        withAnimation { proxy.scrollTo(currentId, anchor: .top) }
                    }
                }
            }
        }
        .navigationTitle(presentation)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if showsCloseButton {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Fermer") {
                        notes.saveNow()
                        dismiss()
                    }
                }
            }
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Button {
                        let n = notes.importPowerPointNotes(presentation: presentation, overwrite: false)
                        info = n == 0 ? "Aucune note PowerPoint à importer." : "\(n) note(s) importée(s) depuis PowerPoint."
                    } label: {
                        Label("Importer les notes PowerPoint (diapos vides)", systemImage: "arrow.down.doc")
                    }
                    Button(role: .destructive) {
                        confirmReplace = true
                    } label: {
                        Label("Remplacer tout par les notes PowerPoint", systemImage: "arrow.triangle.2.circlepath")
                    }
                    ShareLink(item: notes.exportText(presentation: presentation)) {
                        Label("Exporter en texte", systemImage: "square.and.arrow.up")
                    }
                    Divider()
                    Button(role: .destructive) {
                        confirmClear = true
                    } label: {
                        Label("Effacer toutes mes notes", systemImage: "trash")
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
            }
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("OK") { focusedSlide = nil }
            }
        }
        .confirmationDialog("Remplacer vos notes par celles du fichier PowerPoint ?",
                            isPresented: $confirmReplace, titleVisibility: .visible) {
            Button("Remplacer", role: .destructive) {
                let n = notes.importPowerPointNotes(presentation: presentation, overwrite: true)
                info = "\(n) note(s) remplacée(s)."
            }
        }
        .confirmationDialog("Effacer toutes vos notes pour cette présentation ?",
                            isPresented: $confirmClear, titleVisibility: .visible) {
            Button("Tout effacer", role: .destructive) {
                notes.clearNotes(presentation: presentation)
            }
        }
        .onDisappear { notes.saveNow() }
    }
}

/// Éditeur plein écran de la note de la diapo en cours.
struct NoteEditorSheet: View {
    @EnvironmentObject private var notes: NotesStore
    @Environment(\.dismiss) private var dismiss
    @FocusState private var focused: Bool

    let presentation: String
    let slide: SlideInfo

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 12) {
                Text(slide.displayTitle)
                    .font(.headline)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)

                TextEditor(text: notes.binding(presentation: presentation, slideId: slide.id))
                    .font(.body)
                    .focused($focused)
                    .scrollContentBackground(.hidden)
                    .padding(8)
                    .background(RoundedRectangle(cornerRadius: 12).fill(Color(white: 0.12)))

                if !slide.pptNotes.isEmpty {
                    DisclosureGroup("Notes du fichier PowerPoint") {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(slide.pptNotes)
                                .font(.callout)
                                .foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            Button {
                                let current = notes.note(presentation: presentation, slideId: slide.id)
                                let merged = current.isEmpty ? slide.pptNotes : current + "\n\n" + slide.pptNotes
                                notes.setNote(merged, presentation: presentation, slideId: slide.id)
                            } label: {
                                Label("Ajouter à mes notes", systemImage: "plus.circle")
                            }
                        }
                        .padding(.top, 6)
                    }
                    .font(.subheadline)
                }
            }
            .padding()
            .navigationTitle("Notes · diapo \(slide.index)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Terminé") {
                        notes.saveNow()
                        dismiss()
                    }
                }
            }
            .onAppear {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { focused = true }
            }
        }
        .preferredColorScheme(.dark)
    }
}

/// Grille des diapositives pour aller directement à l'une d'elles.
struct SlideGridView: View {
    @EnvironmentObject private var controller: RemoteController
    @Environment(\.dismiss) private var dismiss

    private let columns = [GridItem(.adaptive(minimum: 150), spacing: 12)]

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVGrid(columns: columns, spacing: 14) {
                        ForEach(controller.slides) { slide in
                            let isCurrent = slide.id == controller.currentSlide?.id
                            Button {
                                controller.send("goto", slide: slide.index)
                                dismiss()
                            } label: {
                                VStack(alignment: .leading, spacing: 4) {
                                    SlideThumbnail(slide: slide)
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 8)
                                                .stroke(isCurrent ? Color.accentColor : Color.clear, lineWidth: 3)
                                        )
                                        .opacity(slide.hidden ? 0.5 : 1)
                                    HStack(spacing: 4) {
                                        Text("\(slide.index)").font(.caption.bold())
                                        Text(slide.displayTitle).font(.caption).lineLimit(1)
                                        if slide.hidden {
                                            Image(systemName: "eye.slash").font(.caption2)
                                        }
                                    }
                                    .foregroundStyle(isCurrent ? Color.accentColor : .primary)
                                }
                            }
                            .buttonStyle(.plain)
                            .id(slide.id)
                        }
                    }
                    .padding()
                }
                .onAppear {
                    if let id = controller.currentSlide?.id {
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                            proxy.scrollTo(id, anchor: .center)
                        }
                    }
                }
            }
            .navigationTitle("Aller à la diapo")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Fermer") { dismiss() }
                }
            }
        }
        .preferredColorScheme(.dark)
    }
}
