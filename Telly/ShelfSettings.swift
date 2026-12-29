// SPDX-License-Identifier: GPL-3.0-or-later
import SwiftUI

/// The choices, shared by the Settings rows and their pages.
@MainActor private final class ShelfStore: ObservableObject {
    static let shared = ShelfStore()
    @Published var choices = ShelfChoices.load() { didSet { choices.save() } }
}

private struct ShelfArrow: Hashable { let part: ShelfPart; let step: Int }

/// Settings › Apple TV.
struct ShelfSettings: View {
    @ObservedObject private var store = ShelfStore.shared
    @ObservedObject private var networks = NetworkSettings.shared
    @State private var programmes = TellyShared.shelfProgrammes
    @FocusState private var focused: ShelfArrow?
    private var featured: String {
        let on = store.choices.channels(hidden: networks.hidden)
        return on.count == ShelfChoices.broadcasters.count ? "All five" : on.map(\.title).joined(separator: ", ")
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Top Shelf").font(.system(size: 32, weight: .semibold)).accessibilityAddTraits(.isHeader)
                SettingNote("The row above your apps, when Telly is in the top row")
            }.padding(.top, 14)
            SettingLink("Show", value: programmes ? "Programmes" : "Live channels") {
                SettingChoices(title: "Show in the Top Shelf", choices: [(value: true, title: "Programmes"), (value: false, title: "Live channels")], chosen: programmes) {
                    programmes = $0; TopShelfFeed.setProgrammes($0)
                }
            }
            if programmes { choices }
        }
    }
    @ViewBuilder private var choices: some View {
        SettingHeading("Groups, in this order")
        ForEach(store.choices.order, id: \.self) { part in row(part) }
        if store.choices.off.count == ShelfPart.allCases.count - 1 { SettingNote("At least one of these has to stay on.") }
        SettingHeading("Cards")
        SettingLink("Featured programmes from", value: featured) { ShelfBroadcasters() }
        SettingLink("How many to show", value: "\(store.choices.limit)") {
            SettingChoices(title: "How many to show", note: "The most cards altogether. The groups that are on share them.",
                           choices: ShelfChoices.limits.map { (value: $0, title: "\($0)") }, chosen: store.choices.limit) { store.choices.limit = $0 }
        }
    }
    private func row(_ part: ShelfPart) -> some View {
        // The wide gap keeps the focused row, which grows, clear of the arrows.
        HStack(spacing: 36) {
            SettingSwitch(title: part.title, on: store.choices.isOn(part), available: store.choices.canTurnOff(part)) { store.choices.set(part, on: $0) }
            HStack(spacing: 18) {
                arrow(part, step: -1)
                arrow(part, step: 1)
            }
        }.focusSection()   // so Up and Down don't skip a row whose arrow in that column is disabled
    }
    private func arrow(_ part: ShelfPart, step: Int) -> some View {
        let possible = store.choices.canMove(part, by: step)
        return Button { move(part, by: step) } label: {
            Image(systemName: step < 0 ? "arrowtriangle.up.fill" : "arrowtriangle.down.fill").font(.system(size: 24))
        }.buttonStyle(SettingRowStyle(available: possible, square: true))
            .disabled(!possible)
            .focused($focused, equals: ShelfArrow(part: part, step: step))
            .accessibilityLabel("Move \(part.title) \(step < 0 ? "up" : "down")")
    }
    /// Focus stays with the row that moved; at either end, on its arrow that still works.
    private func move(_ part: ShelfPart, by step: Int) {
        store.choices.move(part, by: step)
        focused = ShelfArrow(part: part, step: store.choices.canMove(part, by: step) ? step : -step)
    }
}

private struct ShelfBroadcasters: View {
    @ObservedObject private var store = ShelfStore.shared
    @ObservedObject private var networks = NetworkSettings.shared
    var body: some View {
        SettingPage(title: "Featured programmes from",
                    note: "Featured has up to two programmes from each. Those turned off in Networks aren't listed. At least one stays on.") {
            ForEach(ShelfChoices.broadcasters.filter { !networks.hidden.contains($0.rawValue) }, id: \.self) { channel in
                let on = store.choices.channels(hidden: networks.hidden).contains(channel)
                Button { store.choices.set(channel, on: !on, hidden: networks.hidden) } label: { SettingTick(title: channel.title, on: on) }
                    .buttonStyle(SettingRowStyle()).accessibilityAddTraits(on ? .isSelected : [])
            }
        }
    }
}
