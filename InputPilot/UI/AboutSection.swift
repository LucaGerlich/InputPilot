import SwiftUI

struct AboutSection: View {
    var body: some View {
        Section("About") {
            appRow
            developerRow

            HStack(spacing: 16) {
                link("GitHub", to: "https://github.com/LucaGerlich/InputPilot")
                link("Website", to: "https://inputpilot.lucagerlich.dev")
            }
        }
        Section {
            Text(bundleValue("NSHumanReadableCopyright"))
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .center)
                .listRowBackground(Color.clear)
        }
    }

    private var appRow: some View {
        HStack(spacing: 12) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 48, height: 48)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text("InputPilot")
                    .font(.headline)
                Text("Version \(bundleValue("CFBundleShortVersionString")) (\(bundleValue("CFBundleVersion")))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
    }

    private var developerRow: some View {
        HStack(spacing: 12) {
            Image(systemName: "person.crop.circle.fill")
                .resizable()
                .scaledToFit()
                .frame(width: 40, height: 40)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text("Luca Gerlich")
                    .font(.body.weight(.medium))
                Text("Frankfurt, Germany")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
    }

    @ViewBuilder
    private func link(_ label: String, to address: String) -> some View {
        if let url = URL(string: address) {
            Link(label, destination: url)
        }
    }

    private func bundleValue(_ key: String) -> String {
        Bundle.main.infoDictionary?[key] as? String ?? "—"
    }
}
