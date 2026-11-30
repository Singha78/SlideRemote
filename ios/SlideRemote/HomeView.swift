import SwiftUI

struct HomeView: View {
    @EnvironmentObject private var controller: RemoteController
    @EnvironmentObject private var notes: NotesStore
    @FocusState private var focusedField: Field?

    enum Field { case host, port, pin }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack {
                        Image(systemName: "desktopcomputer")
                            .foregroundStyle(.secondary)
                            .frame(width: 24)
                        TextField("Adresse IP du PC (ex. 192.168.1.20)", text: $controller.host)
                            .keyboardType(.numbersAndPunctuation)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .focused($focusedField, equals: .host)
                    }
                    HStack {
                        Image(systemName: "number")
                            .foregroundStyle(.secondary)
                            .frame(width: 24)
                        TextField("Port", value: $controller.port, format: .number.grouping(.never))
                            .keyboardType(.numberPad)
                            .focused($focusedField, equals: .port)
                    }
                    HStack {
                        Image(systemName: "lock")
                            .foregroundStyle(.secondary)
                            .frame(width: 24)
                        TextField("Code PIN affiché sur le PC", text: $controller.pin)
                            .keyboardType(.numberPad)
                            .focused($focusedField, equals: .pin)
                    }
                    Button {
                        focusedField = nil
                        Task { await controller.scanNetwork() }
                    } label: {
                        HStack {
                            Label("Rechercher le PC sur le Wi-Fi", systemImage: "wifi")
                            Spacer()
                            if controller.isScanning { ProgressView() }
                        }
                    }
                    .disabled(controller.isScanning)

                    ForEach(controller.foundServers) { server in
                        Button {
                            controller.host = server.host
                        } label: {
                            HStack {
                                VStack(alignment: .leading) {
                                    Text(server.name).foregroundStyle(.primary)
                                    Text(server.host).font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                if controller.host == server.host {
                                    Image(systemName: "checkmark").foregroundStyle(.tint)
                                }
                            }
                        }
                    }
                    if let message = controller.scanMessage {
                        Text(message).font(.footnote).foregroundStyle(.secondary)
                    }
                } header: {
                    Text("Ordinateur")
                } footer: {
                    Text("Lancez « Lancer_SlideRemote.bat » sur le PC : il affiche l'adresse IP et le code PIN.")
                }

                Section {
                    Button {
                        focusedField = nil
                        Task { await controller.connect() }
                    } label: {
                        HStack {
                            Spacer()
                            if controller.status == .connecting {
                                ProgressView().tint(.white)
                            } else {
                                Label("Se connecter", systemImage: "play.rectangle.fill")
                                    .font(.headline)
                            }
                            Spacer()
                        }
                        .padding(.vertical, 6)
                    }
                    .listRowBackground(Color.accentColor)
                    .foregroundStyle(.white)
                    .disabled(controller.status == .connecting)

                    if case .failed(let message) = controller.status {
                        Label(message, systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.red)
                            .font(.callout)
                    }
                }

                Section {
                    if notes.sortedRecords.isEmpty {
                        Text("Connectez-vous une première fois à une présentation : vous pourrez ensuite écrire vos notes diapo par diapo, même sans être connecté.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    ForEach(notes.sortedRecords) { record in
                        NavigationLink {
                            NotesEditorView(presentation: record.name)
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(record.name).lineLimit(1)
                                Text("\(record.slides.count) diapos · \(record.notesCount) notes")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    .onDelete { offsets in
                        let list = notes.sortedRecords
                        for index in offsets { notes.delete(presentation: list[index].name) }
                    }
                } header: {
                    Text("Mes notes")
                }
            }
            .navigationTitle("SlideRemote")
            .scrollDismissesKeyboard(.interactively)
            .toolbar {
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("OK") { focusedField = nil }
                }
            }
        }
    }
}
