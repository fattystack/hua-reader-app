import ReaderCore
import SwiftUI

struct MoreView: View {
    var body: some View {
        NavigationStack {
            List {
                NavigationLink {
                    SettingsView()
                } label: {
                    Label("Settings", systemImage: "gearshape")
                }
                NavigationLink {
                    AboutView()
                } label: {
                    Label("About", systemImage: "info.circle")
                }
                NavigationLink {
                    CreditsView()
                } label: {
                    Label("Credits", systemImage: "heart.text.square")
                }
            }
            .navigationTitle("More")
            .navigationBarTitleDisplayMode(.large)
        }
    }
}

struct SettingsView: View {
    @AppStorage("appearance") private var appearanceRaw = AppearancePreference.system.rawValue
    @AppStorage("hapticsEnabled") private var hapticsEnabled = true
    @Environment(ProStore.self) private var pro
    @State private var showPaywall = false

    var body: some View {
        Form {
            Section {
                Button {
                    showPaywall = true
                } label: {
                    LabeledContent {
                        Text(pro.isPro ? "Active" : "Free")
                    } label: {
                        Label("Reader Pro", systemImage: "sparkles")
                    }
                }
                .foregroundStyle(.primary)
            }

            Section {
                Picker("Appearance", selection: $appearanceRaw) {
                    ForEach(AppearancePreference.allCases) { preference in
                        Text(preference.title).tag(preference.rawValue)
                    }
                }
                .accessibilityLabel("Appearance")
            } footer: {
                Text("Follows the system setting unless you choose Light or Dark.")
            }

            Section {
                Toggle("Page-turn haptics", isOn: $hapticsEnabled)
            } footer: {
                Text("A light tap when the page changes. Reader stores comics on this device and doesn’t upload them.")
            }
        }
        .navigationTitle("Settings")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showPaywall) { PaywallView() }
    }
}

struct AboutView: View {
    var body: some View {
        List {
            Section {
                LabeledContent("Version", value: appVersion)
            }
            Section {
                Text("Reader is a comic and manga reader for iPhone and iPad. It ships empty. You import CBZ, ZIP, and images you already have from Files or iCloud Drive.")
                Text("There is no catalogue, no scrapers, and no plugin system. This version makes no network requests and has no ads or analytics.")
            }
        }
        .navigationTitle("About")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var appVersion: String {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "1"
        return "\(version) (\(build))"
    }
}

struct CreditsView: View {
    var body: some View {
        List {
            Section {
                Text(Credits.noCodeStatement)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }

            Section("Inspired by") {
                ForEach(Credits.inspirations, id: \.name) { project in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(project.name)
                                .font(.body.weight(.semibold))
                            Spacer()
                            Text(project.license)
                                .font(.caption.weight(.semibold))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(.quaternary, in: Capsule())
                        }
                        Text(project.note)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                        Text(project.url)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel("\(project.name), \(project.license). \(project.note)")
                }
            }

            Section("Swift packages") {
                ForEach(Credits.dependencies, id: \.name) { dependency in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(dependency.name)
                                .font(.body.weight(.semibold))
                            Spacer()
                            Text(dependency.license)
                                .font(.caption.weight(.semibold))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(.quaternary, in: Capsule())
                        }
                        Text("\(dependency.version) · \(dependency.copyright)")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                        Text(dependency.url)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel("\(dependency.name), \(dependency.license) license")
                }
            }

            Section {
                Text("Reader does not contact these sites. License texts are in the repository, including Licenses/ZIPFoundation-LICENSE.txt.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .navigationTitle("Credits")
        .navigationBarTitleDisplayMode(.inline)
    }
}
