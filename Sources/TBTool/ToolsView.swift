import SwiftUI
import TBCore

/// The Tools screen: the work Claude can do on this file, the connection that lets Claude work on
/// the whole client folder, and exports for tax software.
struct ToolsView: View {
    @EnvironmentObject private var model: AppModel
    @State private var hasKey = AIKey.isSet

    var body: some View {
        if let e = model.engagement {
            let ungrouped = e.ungroupedAccounts.count
            let prior = e.currentYear.map { String($0 - 1) } ?? "prior-year"
            VStack(spacing: 0) {
                PageHeader(title: "Tools", subtitle: "Work Claude can do on this file, and exports for tax software") { EmptyView() }
                Divider()
                ScrollView {
                    VStack(alignment: .leading, spacing: 22) {
                        section("Claude, inside TB Tool",
                                "Each of these sends what it names to Anthropic's API under your own API key, only when you press Send, and shows you the result to review before anything changes.") {
                            ToolCard(icon: "sparkles", title: "Group Accounts with AI",
                                     text: "A first pass at the accounts that have no grouping, following how this client's other accounts are grouped.",
                                     status: ungrouped == 0 ? "Every account is grouped." : "\(ungrouped) account\(ungrouped == 1 ? " has" : "s have") no grouping.",
                                     button: "Group with AI…") { model.showAIGrouping() }
                            ToolCard(icon: "doc.text.magnifyingglass", title: "Tie Out to Prior-Year Return",
                                     text: "Reads the \(prior) return (PDF) and ties its Schedule L to the books' beginning balances, line by line. Proposes the entries that tie retained earnings where it can see what happened, and lists what it can't explain.",
                                     status: "Needs the \(prior) return as a PDF. A general ledger and trial balances with beginning balances are optional.",
                                     button: "Tie Out…") { model.showTieOut() }
                            HStack(spacing: 8) {
                                Label(hasKey ? "An Anthropic API key is saved in this Mac's Keychain." : "No Anthropic API key is saved on this Mac yet.",
                                      systemImage: hasKey ? "checkmark.circle.fill" : "key")
                                    .foregroundStyle(hasKey ? Color.green : Color.secondary)
                                Button(hasKey ? "AI Settings…" : "Add API Key…") { model.showAppSettings(tab: "ai") }
                                    .buttonStyle(.link)
                            }
                            .font(.callout)
                        }
                        section("Claude, working on the whole client",
                                "Connect TB Tool to Claude on this Mac, and a chat can open a client's folder — every year, every binder — and do what you can do in the app: import, group, post entries, file workpapers, leave notes, roll forward.") {
                            ClaudeConnectPanel()
                        }
                        section("Tax software", "") {
                            ToolCard(icon: "square.and.arrow.up.on.square", title: "Export to CCH Access Tax (.dat)",
                                     text: "Converts the whole trial balance into a .dat file that CCH Access Tax imports as a ready-to-go tax file.",
                                     status: "Not built yet.", button: "Export…", comingSoon: true) {}
                        }
                    }
                    .padding(18)
                    .frame(maxWidth: 900, alignment: .leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: AISettings.keyChanged)) { _ in hasKey = AIKey.isSet }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in hasKey = AIKey.isSet }
        }
    }

    private func section<Content: View>(_ title: String, _ text: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.title3.weight(.semibold))
                if !text.isEmpty {
                    Text(text).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            content()
        }
    }
}

/// One tool: what it does, where things stand, and the button that starts it.
struct ToolCard: View {
    let icon: String
    let title: String
    let text: String
    let status: String
    let button: String
    var comingSoon = false
    let action: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 20))
                .foregroundStyle(comingSoon ? Color.secondary : Color.accentColor)
                .frame(width: 30)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    Text(title).font(.headline)
                    if comingSoon {
                        Text("Coming Soon")
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(Color.secondary.opacity(0.18)))
                    }
                }
                Text(text).fixedSize(horizontal: false, vertical: true)
                Text(status).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button(button, action: action)
                .disabled(comingSoon)
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 9).fill(Color.primary.opacity(0.04)))
        .overlay(RoundedRectangle(cornerRadius: 9).stroke(Color.primary.opacity(0.08)))
        .opacity(comingSoon ? 0.6 : 1)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(comingSoon ? "\(title), coming soon" : title)
    }
}
