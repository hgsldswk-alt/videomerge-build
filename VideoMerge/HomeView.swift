import SwiftUI

@MainActor
struct HomeView: View {
    @ObservedObject var model: VideoModel
    let photos: () -> Void
    let files: () -> Void
    let code: () -> Void
    let settings: () -> Void
    let shareMilestone: (Int) -> Void
    let projects: () -> Void
    let record: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            Header(title: "app.title", settings: settings)
            ScrollView {
                VStack(spacing: 14) {
                    HeroCard()
                    PrimaryButton(title: "home.media", icon: "plus", id: "home.pick", action: photos)
                    HStack(spacing: 8) {
                        IconTile(title: "home.files", icon: "folder", color: Theme.peach, id: "home.files", action: files)
                        IconTile(title: "code.title", icon: "slider.horizontal.3", color: Theme.cream, id: "home.code", action: code)
                    }
                    HStack(spacing: 8) {
                        IconTile(title: "camera.title", icon: "video", color: Theme.peach, id: "home.camera", action: record)
                        IconTile(title: "draft.title", icon: "rectangle.stack", color: Theme.cream, id: "home.projects", action: projects)
                    }
                    if model.hasDraft {
                        IconTile(title: "home.resume", icon: "film", color: Theme.stone, id: "home.resume", action: model.resume)
                    }
                    if let count = model.milestone {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(L.format("milestone.title", count)).font(.headline)
                            HStack {
                                Button(L.text("milestone.share")) { shareMilestone(count) }
                                    .accessibilityIdentifier("home.milestone")
                                Spacer()
                                Button(L.text("common.close")) { model.milestone = nil }
                                    .accessibilityIdentifier("home.milestone.close")
                            }.frame(minHeight: 44)
                        }.padding(12).card(fill: Theme.cream)
                    }
                    VStack(alignment: .leading, spacing: 9) {
                        Text(L.text("home.recent")).font(.headline).accessibilityAddTraits(.isHeader)
                        if model.records.isEmpty {
                            EmptyIllustration()
                        } else {
                            VStack(spacing: 0) {
                                ForEach(Array(model.records.prefix(3).enumerated()), id: \.element.id) { index, record in
                                    if index > 0 { Divider().overlay(Theme.line) }
                                    Button { model.open(record) } label: {
                                        IconRow(icon: "film", color: [Theme.peach, Theme.cream, Theme.stone][index],
                                                title: record.name, detail: detail(record), status: status(record))
                                    }
                                    .buttonStyle(.plain).accessibilityIdentifier("home.recent.\(index)")
                                }
                            }.padding(.horizontal, 12).card()
                        }
                    }.padding(.top, 8)
                    Text(L.text("home.private")).font(.footnote).foregroundStyle(Theme.muted)
                        .multilineTextAlignment(.center).padding(.vertical, 5)
                }
                .padding(.horizontal, 16).padding(.bottom, 16)
                .frame(maxWidth: 560)
                .frame(maxWidth: .infinity)
            }
            .accessibilityIdentifier("home.scroll")
        }
    }

    private func detail(_ record: MediaResult) -> String {
        L.format("history.detail", record.sources.count, L.clock(record.duration), L.mb(record.bytes))
    }

    private func status(_ record: MediaResult) -> String {
        if model.path(record) == nil { return L.text("history.only") }
        return L.text(record.saved ? "history.saved" : "history.shareable")
    }
}
