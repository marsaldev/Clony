import SwiftUI

struct MenuBarView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(verbatim: "Clony").font(.headline)
                Spacer()
                Button {
                    model.syncAll()
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .buttonStyle(.borderless)
                .help("Sincronizza tutto adesso")
                .disabled(model.pairs.isEmpty)
            }

            if model.pairs.isEmpty {
                Text("Nessuna coppia di cartelle.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            } else {
                VStack(spacing: 2) {
                    ForEach(model.pairs) { pair in
                        Button {
                            model.selection = .pair(pair.id)
                            showMainWindow()
                        } label: {
                            MenuBarPairRow(pair: pair, state: model.state(pair.id))
                        }
                    }
                }
                .buttonStyle(MenuRowButtonStyle())
                .padding(.horizontal, -6)
            }

            Divider()

            VStack(spacing: 2) {
                Button { showMainWindow() } label: {
                    MenuActionLabel(title: "Apri Clony…", systemImage: "macwindow")
                }
                Button {
                    model.isAddingPair = true
                    showMainWindow()
                } label: {
                    MenuActionLabel(title: "Aggiungi coppia di cartelle…", systemImage: "plus")
                }

                Divider().padding(.vertical, 4).padding(.horizontal, 6)

                Button { NSApp.terminate(nil) } label: {
                    MenuActionLabel(title: "Esci da Clony", systemImage: "power")
                }
            }
            .buttonStyle(MenuRowButtonStyle())
            .padding(.horizontal, -6)
        }
        .padding(14)
        .frame(width: 340)
    }

    private func showMainWindow() {
        openWindow(id: MainWindow.id)
        NSApp.activate()
    }
}

private struct MenuBarPairRow: View {
    let pair: SyncPair
    let state: PairState

    var body: some View {
        HStack(spacing: 8) {
            StatusIcon(pair: pair, state: state)
            VStack(alignment: .leading, spacing: 1) {
                Text(pair.name).lineLimit(1)
                Text(Presentation.statusLine(pair, state))
                    .font(.caption)
                    .foregroundStyle(Presentation.statusColor(pair, state))
                    .lineLimit(2)
            }
            Spacer(minLength: 0)
        }
    }
}

private struct MenuActionLabel: View {
    let title: LocalizedStringKey
    let systemImage: String

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: systemImage)
                .foregroundStyle(.secondary)
                .frame(width: 18)
            Text(title)
        }
    }
}

/// Riga a tutta larghezza evidenziata al passaggio del mouse, come le voci di un menu:
/// senza bordo i pulsanti nel pannello della barra dei menu sembrano testo semplice.
private struct MenuRowButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        Row(configuration: configuration)
    }

    private struct Row: View {
        let configuration: ButtonStyleConfiguration
        @Environment(\.isEnabled) private var isEnabled
        @State private var hovering = false

        var body: some View {
            configuration.label
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 5)
                .padding(.horizontal, 6)
                .contentShape(Rectangle())
                .background(RoundedRectangle(cornerRadius: 6).fill(highlight))
                .opacity(isEnabled ? 1 : 0.5)
                .onHover { hovering = $0 }
        }

        private var highlight: Color {
            guard isEnabled else { return .clear }
            if configuration.isPressed { return Color.primary.opacity(0.16) }
            return hovering ? Color.primary.opacity(0.08) : .clear
        }
    }
}
