import SwiftUI

struct MenuBarView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Clony").font(.headline)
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
                        .buttonStyle(.plain)
                    }
                }
            }

            Divider()

            VStack(alignment: .leading, spacing: 6) {
                Button("Apri Clony…") { showMainWindow() }
                Button("Aggiungi coppia di cartelle…") {
                    model.isAddingPair = true
                    showMainWindow()
                }
            }
            .buttonStyle(.borderless)

            Divider()

            HStack {
                Spacer()
                Button("Esci da Clony") { NSApp.terminate(nil) }
                    .buttonStyle(.borderless)
            }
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
    @State private var hovering = false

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
        .padding(.vertical, 5)
        .padding(.horizontal, 6)
        .contentShape(Rectangle())
        .background(RoundedRectangle(cornerRadius: 6).fill(hovering ? Color.primary.opacity(0.08) : .clear))
        .onHover { hovering = $0 }
    }
}
