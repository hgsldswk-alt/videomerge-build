import SwiftUI

enum Theme {
    static let paper = Color(hex: 0xFBF8F3)
    static let ink = Color(hex: 0x2D3142)
    static let muted = Color(hex: 0x615B58)
    static let line = Color(hex: 0xEAE2D8)
    static let accent = Color(hex: 0xE4572E)
    static let redInk = Color(hex: 0x9B321B)
    static let peach = Color(hex: 0xFBE8DF)
    static let yellow = Color(hex: 0xF6C85F)
    static let cream = Color(hex: 0xFFF1CD)
    static let goldInk = Color(hex: 0x644701)
    static let stone = Color(hex: 0xEEECE8)
}

extension Color {
    fileprivate init(hex: UInt32) {
        self.init(red: Double(hex >> 16) / 255, green: Double((hex >> 8) & 255) / 255, blue: Double(hex & 255) / 255)
    }
}

extension View {
    func card(radius: CGFloat = 18, fill: Color = .white) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius)
        return background(fill, in: shape)
            .overlay { shape.strokeBorder(Theme.line, lineWidth: 1).allowsHitTesting(false) }
            .shadow(color: Theme.ink.opacity(0.07), radius: 12, y: 4)
    }
}

struct HeroCard: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(L.text("home.hero")).font(.title.bold()).accessibilityAddTraits(.isHeader)
            Text(L.text("home.subtitle")).font(.subheadline).foregroundStyle(Theme.muted)
            Image("FilmJoin").resizable().scaledToFit().frame(maxWidth: 300)
                .padding(.horizontal, 8).padding(.top, 17)
                .frame(maxWidth: .infinity).accessibilityHidden(true)
        }
        .padding(.horizontal, 17).padding(.vertical, 22)
        .background {
            RoundedRectangle(cornerRadius: 18).fill(LinearGradient(
                colors: [Color(hex: 0xFCE2D4), Color(hex: 0xFFF6E0)], startPoint: .topLeading, endPoint: .bottomTrailing
            ))
        }
        .overlay { RoundedRectangle(cornerRadius: 18).strokeBorder(Theme.peach, lineWidth: 1).allowsHitTesting(false) }
        .shadow(color: Theme.ink.opacity(0.07), radius: 12, y: 4)
    }
}

struct IconTile: View {
    let title: String
    let icon: String
    let color: Color
    let id: String
    var compact = false
    var centered = false
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            if compact {
                VStack(spacing: 4) { mark; label }
                    .frame(maxWidth: .infinity, minHeight: 59).padding(.vertical, 4)
                    .contentShape(Rectangle())
            } else {
                HStack(spacing: 8) {
                    if centered { Spacer(minLength: 0) }
                    mark
                    label
                    Spacer(minLength: 0)
                }
                    .padding(.horizontal, 9).frame(maxWidth: .infinity, minHeight: 55)
                    .contentShape(Rectangle())
            }
        }
        .buttonStyle(.plain).card(radius: compact ? 13 : 18)
        .accessibilityIdentifier(id)
    }

    private var label: some View {
        Text(L.text(title)).font(compact ? .caption.bold() : .subheadline.weight(.semibold))
            .multilineTextAlignment(compact ? .center : .leading)
    }

    private var mark: some View { IconMark(icon: icon, color: color, size: compact ? 26 : 38) }
}

struct IconMark: View {
    let icon: String
    let color: Color
    var size: CGFloat = 38

    var body: some View {
        Image(systemName: icon).font(.system(size: size * 0.43, weight: .semibold))
            .frame(width: size, height: size).background(color, in: RoundedRectangle(cornerRadius: size * 0.29))
            .accessibilityHidden(true)
    }
}

struct IconRow: View {
    let icon: String
    let color: Color
    let title: String
    let detail: String
    let status: String

    var body: some View {
        HStack(spacing: 8) {
            IconMark(icon: icon, color: color)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.subheadline.bold()).lineLimit(1)
                Text(detail).font(.caption).foregroundStyle(Theme.muted)
            }
            Spacer(minLength: 4)
            StatusPill(title: status, color: color)
            Image(systemName: "chevron.right").font(.caption2.bold()).foregroundStyle(Theme.muted)
                .accessibilityHidden(true)
        }
        .padding(.vertical, 8).frame(minHeight: 64).contentShape(Rectangle())
    }
}

struct StatusPill: View {
    let title: String
    var color = Theme.cream

    var body: some View {
        Text(title).font(.caption2.bold()).padding(.vertical, 5).padding(.horizontal, 8)
            .background(color, in: Capsule())
    }
}

struct EmptyIllustration: View {
    var body: some View {
        VStack(spacing: 9) {
            Image("FilmJoin").resizable().scaledToFit().frame(maxWidth: 112).accessibilityHidden(true)
            Text(L.text("home.empty")).font(.footnote).foregroundStyle(Theme.muted).multilineTextAlignment(.center)
        }
        .padding(14).frame(maxWidth: .infinity).card()
    }
}

struct PrimaryButton: View {
    let title: String
    let icon: String
    let id: String
    var secondary = false
    var enabled = true
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label(L.text(title), systemImage: icon)
                .font(secondary ? .body.bold() : .system(.title3, design: .default).weight(.heavy))
                .multilineTextAlignment(.center)
                .padding(.horizontal, 10).padding(.vertical, 8)
                .frame(maxWidth: .infinity, minHeight: 52)
                .foregroundStyle(secondary ? Theme.redInk : .white)
                .background(secondary ? Theme.peach : Theme.accent, in: RoundedRectangle(cornerRadius: 14))
                .contentShape(RoundedRectangle(cornerRadius: 14))
        }
        .buttonStyle(.plain).disabled(!enabled).opacity(enabled ? 1 : 0.45)
        .accessibilityIdentifier(id)
    }
}

struct Header: View {
    let title: String
    var back: (() -> Void)?
    var detail: String?
    var settings: (() -> Void)?
    var backID = "navigation.back"

    var body: some View {
        HStack(spacing: 9) {
            if let back { control("arrow.left", title: "common.back", id: backID, action: back) }
            Text(L.text(title)).font(.title2.weight(.heavy)).accessibilityAddTraits(.isHeader)
            Spacer(minLength: 6)
            if let detail { StatusPill(title: detail) }
            if let settings { control("slider.horizontal.3", title: "settings.title", id: "home.settings", action: settings) }
        }
        .frame(minHeight: 50).padding(.top, 2).padding(.horizontal, 16)
        .padding(.bottom, 8).background(Theme.paper)
    }

    private func control(_ icon: String, title: String, id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 18, weight: .semibold))
                .frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain).card(radius: 14)
        .accessibilityLabel(L.text(title)).accessibilityIdentifier(id)
    }
}

struct InlineIssue: View {
    let key: String
    var recovery: (() -> Void)? = nil
    let dismiss: () -> Void

    var body: some View {
        HStack(alignment: .center, spacing: 8) {
            Image(systemName: "exclamationmark.circle").accessibilityHidden(true)
            Text(L.text(key)).font(.footnote.weight(.semibold)).frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityIdentifier("issue.message")
            if let recovery {
                Button(L.text("camera.openSettings"), action: recovery)
                    .font(.caption.bold()).frame(minHeight: 44)
                    .accessibilityIdentifier("camera.settings")
            }
            Button(action: dismiss) {
                Image(systemName: "xmark").font(.caption.bold()).frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel(L.text("common.close")).accessibilityIdentifier("issue.dismiss")
        }
        .padding(.leading, 10).foregroundStyle(Theme.redInk).card(fill: Theme.peach)
    }
}

struct WorkOverlay: View {
    let work: WorkState
    let cancel: () -> Void

    var body: some View {
        ZStack {
            Theme.ink.opacity(0.38).ignoresSafeArea().accessibilityHidden(true)
            VStack(spacing: 13) {
                Text(L.text(work.cancelling ? "progress.cancel" : work.key))
                    .font(.headline).accessibilityIdentifier("work.stage")
                if let index = work.index, let count = work.count {
                    Text(L.format("progress.part", index, count)).font(.footnote).foregroundStyle(Theme.muted)
                }
                if let progress = work.progress {
                    ProgressView(value: min(1, max(0, progress)))
                    Text(progress.formatted(.percent.precision(.fractionLength(0))))
                        .font(.footnote.monospacedDigit())
                } else {
                    ProgressView()
                }
                PrimaryButton(title: "common.cancel", icon: "xmark", id: "work.cancel",
                              secondary: true, enabled: !work.cancelling, action: cancel)
            }
            .padding(20).frame(maxWidth: 330).card().padding(24)
            .accessibilityElement(children: .contain)
        }
    }
}
