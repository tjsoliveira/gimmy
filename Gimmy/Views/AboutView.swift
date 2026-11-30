import SwiftUI

/// About the app: what it is and which build is installed, to check that an update went in.
struct AboutView: View {
    @Environment(\.dismiss) private var dismiss
    private let version = AppVersion.current

    var body: some View {
        NavigationStack {
            List {
                Section {
                    VStack(alignment: .leading, spacing: Spacing.xs) {
                        Image(systemName: "dumbbell.fill")
                            .font(.system(size: 28))
                            .foregroundStyle(Color.linearBlue)
                        Text("Gimmy")
                            .font(AppFont.display)
                            .foregroundStyle(Color.textPrimary)
                        Text("App pessoal para registrar os meus treinos na planilha Controle de Treinos.")
                            .font(AppFont.body)
                            .foregroundStyle(Color.textSecondary)
                    }
                    .padding(.vertical, Spacing.xs)
                }
                .listRowBackground(Color.appSurface)

                Section {
                    LabeledContent("Versão", value: version.title)
                    LabeledContent("Commit") {
                        Text(version.commit ?? "build local")
                            .monospaced()
                    }
                    LabeledContent("Gerado em", value: version.builtText ?? "—")
                } header: {
                    Text("Este build")
                } footer: {
                    Text(version.commit == nil
                         ? "Este build foi feito fora do GitHub Actions."
                         : "O build é o número da execução do Build IPA no GitHub Actions (#\(version.build)), e o commit aparece na mesma página. Se baterem com o último build de lá, você está na versão mais recente.")
                }
                .listRowBackground(Color.appSurface)
                .monospacedDigit()
            }
            .listStyle(.insetGrouped)
            .appListStyle()
            .navigationTitle("Sobre")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("OK") { dismiss() }
                }
            }
        }
        .preferredColorScheme(.dark)
    }
}
