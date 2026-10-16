import SwiftUI

struct MainWindow: View {
    static let id = "main"
    @EnvironmentObject private var model: AppModel

    var body: some View {
        NavigationSplitView {
            List(selection: $model.selection) {
                Section("Cartelle sincronizzate") {
                    ForEach(model.pairs) { pair in
                        SidebarPairRow(pair: pair, state: model.state(pair.id))
                            .tag(SidebarItem.pair(pair.id))
                    }
                }
                Section {
                    Label("Attività", systemImage: "clock.arrow.circlepath")
                        .tag(SidebarItem.activity)
                    Label("Impostazioni", systemImage: "gearshape")
                        .tag(SidebarItem.settings)
                }
            }
            .navigationSplitViewColumnWidth(min: 220, ideal: 260)
        } detail: {
            switch model.selection {
            case .pair(let id):
                if let pair = model.pair(id) {
                    PairDetailView(pair: pair, state: model.state(id))
                        .id(id)
                } else {
                    emptyState
                }
            case .activity:
                ActivityView()
            case .settings:
                SettingsView()
            case nil:
                emptyState
            }
        }
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button {
                    model.syncAll()
                } label: {
                    Label("Sincronizza tutto", systemImage: "arrow.triangle.2.circlepath")
                }
                .help("Sincronizza tutte le coppie attive")
                .disabled(model.pairs.isEmpty)

                Button {
                    model.isAddingPair = true
                } label: {
                    Label("Aggiungi coppia", systemImage: "plus")
                }
                .help("Aggiungi una coppia di cartelle")
            }
        }
        .sheet(isPresented: $model.isAddingPair) {
            AddPairSheet()
        }
        .frame(minWidth: 760, minHeight: 480)
        // Finché la finestra è aperta Clony si comporta da app normale (Dock, Cmd-Tab, menu).
        .onAppear { NSApp.setActivationPolicy(.regular) }
        .onDisappear { NSApp.setActivationPolicy(.accessory) }
    }

    private var emptyState: some View {
        ContentUnavailableView {
            Label("Nessuna coppia selezionata", systemImage: "arrow.triangle.2.circlepath")
        } description: {
            Text(model.pairs.isEmpty
                 ? "Scegli due cartelle da tenere sincronizzate. Possono trovarsi anche su un disco esterno o su un NAS."
                 : "Seleziona una coppia nella barra laterale.")
        } actions: {
            if model.pairs.isEmpty {
                Button("Aggiungi coppia di cartelle…") { model.isAddingPair = true }
                    .buttonStyle(.borderedProminent)
            }
        }
    }
}

private struct SidebarPairRow: View {
    let pair: SyncPair
    let state: PairState

    var body: some View {
        HStack(spacing: 8) {
            StatusIcon(pair: pair, state: state)
            VStack(alignment: .leading, spacing: 2) {
                Text(pair.name).lineLimit(1)
                Text(Presentation.statusLine(pair, state))
                    .font(.caption)
                    .foregroundStyle(Presentation.statusColor(pair, state))
                    .lineLimit(1)
            }
        }
        .padding(.vertical, 2)
    }
}
