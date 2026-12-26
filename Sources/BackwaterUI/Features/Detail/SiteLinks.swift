import BackwaterKit
import SwiftUI

/// Leads to the page of an artist or an album on the sites chosen in the settings. With one site there is nothing to choose.
struct SiteLinks: View {
    let subject: MusicSite.Subject

    @Environment(AppModel.self) private var model

    private struct Destination: Identifiable {
        let id: MusicSite
        let url: URL
    }

    var body: some View {
        let sites = model.preferences.sites
        let destinations = MusicSite.allCases.compactMap { site in
            sites.contains(site) ? site.address(of: subject).map { Destination(id: site, url: $0) } : nil
        }
        Group {
            if let only = destinations.first, destinations.count == 1 {
                Link(destination: only.url) {
                    Label { Text("Open on \(only.id.name)") } icon: { symbol }
                }
            } else if !destinations.isEmpty {
                Menu {
                    ForEach(destinations) { destination in
                        Link(destination: destination.url) { Text(verbatim: destination.id.name) }
                    }
                } label: {
                    Label { Text("Open on other sites") } icon: { symbol }
                }
                .menuIndicator(.hidden)
            }
        }
        .buttonStyle(IconButtonStyle())
        .foregroundStyle(Theme.inkSoft)
    }

    private var symbol: Image { Image(systemName: "arrow.up.right.circle") }
}
