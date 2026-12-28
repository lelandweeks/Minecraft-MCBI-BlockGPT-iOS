import SwiftUI

/// The open-source software in the app. setup.sh writes the list.
struct License: Decodable, Identifiable {
    let name: String
    let license: String
    let text: String
    var id: String { name }

    static let all: [License] = {
        guard let url = Bundle.main.url(forResource: "Licenses", withExtension: "json"),
            let data = try? Data(contentsOf: url)
        else { return [] }
        return (try? JSONDecoder().decode([License].self, from: data)) ?? []
    }()
}

struct LicensesView: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List(License.all) { license in
                NavigationLink {
                    ScrollView {
                        Text(license.text).geist(.regular, 14).padding(24).frame(
                            maxWidth: .infinity, alignment: .leading)
                    }
                    .navigationTitle(license.name)
                    .navigationBarTitleDisplayMode(.inline)
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(license.name).geist(.semibold, 15)
                        Text(license.license).geist(.regular, 14).foregroundStyle(Color.muted)
                    }
                }
            }
            .navigationTitle("Licenses")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .tint(Color.action)
    }
}
