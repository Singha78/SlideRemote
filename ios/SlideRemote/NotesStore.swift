import Foundation
import SwiftUI

/// Notes personnelles d'une présentation, stockées sur l'iPhone.
struct PresentationRecord: Codable, Identifiable {
    var name: String
    var slides: [SlideInfo]
    /// Clé = SlideID PowerPoint (en texte), valeur = note écrite dans l'app.
    var notes: [String: String]
    var updatedAt: Date

    var id: String { name }

    var notesCount: Int {
        notes.values.filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }.count
    }
}

/// Utilisé uniquement depuis le thread principal (vues SwiftUI).
final class NotesStore: ObservableObject {
    @Published private(set) var records: [String: PresentationRecord] = [:]

    private let fileURL: URL
    private var saveWorkItem: DispatchWorkItem?

    init() {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        fileURL = docs.appendingPathComponent("slideremote-notes.json")
        load()
    }

    var sortedRecords: [PresentationRecord] {
        records.values.sorted { $0.updatedAt > $1.updatedAt }
    }

    func record(_ presentation: String) -> PresentationRecord? {
        records[presentation]
    }

    // MARK: - Notes

    func note(presentation: String, slideId: Int) -> String {
        records[presentation]?.notes[String(slideId)] ?? ""
    }

    func setNote(_ text: String, presentation: String, slideId: Int) {
        var rec = records[presentation] ?? PresentationRecord(name: presentation, slides: [], notes: [:], updatedAt: Date())
        if text.isEmpty {
            rec.notes.removeValue(forKey: String(slideId))
        } else {
            rec.notes[String(slideId)] = text
        }
        rec.updatedAt = Date()
        records[presentation] = rec
        scheduleSave()
    }

    func binding(presentation: String, slideId: Int) -> Binding<String> {
        Binding(
            get: { [weak self] in self?.note(presentation: presentation, slideId: slideId) ?? "" },
            set: { [weak self] in self?.setNote($0, presentation: presentation, slideId: slideId) }
        )
    }

    /// Met à jour la liste des diapositives connue (permet d'éditer les notes hors connexion).
    func updateSlides(_ slides: [SlideInfo], presentation: String) {
        var rec = records[presentation] ?? PresentationRecord(name: presentation, slides: [], notes: [:], updatedAt: Date())
        guard rec.slides != slides else {
            if records[presentation] == nil { records[presentation] = rec; scheduleSave() }
            return
        }
        rec.slides = slides
        rec.updatedAt = Date()
        records[presentation] = rec
        scheduleSave()
    }

    /// Copie les notes du commentateur PowerPoint dans les notes de l'app.
    @discardableResult
    func importPowerPointNotes(presentation: String, overwrite: Bool) -> Int {
        guard var rec = records[presentation] else { return 0 }
        var count = 0
        for slide in rec.slides where !slide.pptNotes.isEmpty {
            let key = String(slide.id)
            let existing = rec.notes[key]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if overwrite || existing.isEmpty {
                rec.notes[key] = slide.pptNotes
                count += 1
            }
        }
        rec.updatedAt = Date()
        records[presentation] = rec
        scheduleSave()
        return count
    }

    func clearNotes(presentation: String) {
        guard var rec = records[presentation] else { return }
        rec.notes = [:]
        rec.updatedAt = Date()
        records[presentation] = rec
        scheduleSave()
    }

    func delete(presentation: String) {
        records.removeValue(forKey: presentation)
        scheduleSave()
    }

    /// Texte exportable (partage, copie…).
    func exportText(presentation: String) -> String {
        guard let rec = records[presentation] else { return "" }
        var lines = ["Notes – \(rec.name)", ""]
        for slide in rec.slides {
            let note = rec.notes[String(slide.id)] ?? ""
            lines.append("— Diapo \(slide.index) : \(slide.displayTitle)")
            lines.append(note.isEmpty ? "(pas de note)" : note)
            lines.append("")
        }
        return lines.joined(separator: "\n")
    }

    // MARK: - Persistance

    private func load() {
        guard let data = try? Data(contentsOf: fileURL) else { return }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if let decoded = try? decoder.decode([String: PresentationRecord].self, from: data) {
            records = decoded
        }
    }

    private func scheduleSave() {
        saveWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            self?.saveNow()
        }
        saveWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6, execute: item)
    }

    func saveNow() {
        saveWorkItem?.cancel()
        saveWorkItem = nil
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(records) else { return }
        try? data.write(to: fileURL, options: [.atomic])
    }
}
