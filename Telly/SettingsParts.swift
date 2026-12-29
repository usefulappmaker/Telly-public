// SPDX-License-Identifier: GPL-3.0-or-later
// The rows and pages that every section of Settings is made of.
import SwiftUI

/// A small heading over a group of rows.
struct SettingHeading: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text).font(.system(size: 24, weight: .medium)).foregroundStyle(.secondary).padding(.top, 14)
            .accessibilityAddTraits(.isHeader)
    }
}
/// A line of explanation under a row.
struct SettingNote: View {
    let text: String
    var colour: Color?
    init(_ text: String, colour: Color? = nil) { self.text = text; self.colour = colour }
    var body: some View {
        Text(text).font(.system(size: 22)).foregroundStyle(colour ?? .secondary).fixedSize(horizontal: false, vertical: true)
    }
}
/// A full-width row: solid white when focused. `available: false` dims it and stops it being chosen. Rows that are
/// only out of reach for the moment (see SettingsView) are disabled without being dimmed.
struct SettingRowStyle: ButtonStyle {
    var available = true
    var square = false
    func makeBody(configuration: Configuration) -> some View {
        SettingRowSurface(content: configuration.label, pressed: configuration.isPressed, available: available, square: square)
    }
}
private struct SettingRowSurface<Content: View>: View {
    let content: Content
    let pressed: Bool
    let available: Bool
    let square: Bool
    @Environment(\.isFocused) private var focused
    var body: some View {
        content.font(.system(size: 27, weight: .medium)).foregroundStyle(focused ? Color.black : Color.white)
            .padding(.horizontal, square ? 0 : 32).frame(width: square ? 66 : nil, height: 66)
            .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(Color.white.opacity(focused ? 1 : 0.1)))
            .scaleEffect(pressed ? 0.98 : focused ? (square ? 1.06 : 1.03) : 1)
            .shadow(color: .black.opacity(focused ? 0.45 : 0), radius: 16, y: 8)
            .opacity(available ? 1 : 0.4)
            .animation(.easeOut(duration: 0.15), value: focused)
            .focusEffectDisabled()
    }
}
/// "Title … value ›". Without `opens` it has no arrow: choosing it does something rather than opening a page.
struct SettingLabel: View {
    let title: String
    var value = ""
    var opens = true
    var body: some View {
        HStack(spacing: 18) {
            Text(title).lineLimit(1).layoutPriority(1)
            Spacer(minLength: 24)
            Text(value).fontWeight(.regular).foregroundStyle(.secondary).lineLimit(1)
            if opens { Image(systemName: "chevron.right").font(.system(size: 22, weight: .semibold)).opacity(0.7).accessibilityHidden(true) }
        }.frame(maxWidth: .infinity)
    }
}
/// A row that opens a page.
struct SettingLink<Page: View>: View {
    let title: String
    let value: String
    @ViewBuilder let page: () -> Page
    init(_ title: String, value: String = "", @ViewBuilder page: @escaping () -> Page) { self.title = title; self.value = value; self.page = page }
    var body: some View {
        NavigationLink(destination: page) { SettingLabel(title: title, value: value) }.buttonStyle(SettingRowStyle())
    }
}
struct SettingSwitchMark: View {
    let on: Bool
    var body: some View {
        Capsule().fill(on ? Color.green : Color.gray.opacity(0.55)).frame(width: 64, height: 36)
            .overlay(alignment: on ? .trailing : .leading) { Circle().fill(.white).padding(3) }
            .animation(.easeOut(duration: 0.15), value: on).accessibilityHidden(true)
    }
}
/// A row that turns something on or off.
struct SettingSwitch: View {
    let title: String
    var logo: String?
    let on: Bool
    var available = true
    let set: (Bool) -> Void
    var body: some View {
        Button { set(!on) } label: {
            HStack(spacing: 22) {
                if let logo { Image(logo).renderingMode(.template).resizable().scaledToFit().frame(width: 70, height: 34).accessibilityHidden(true) }
                Text(title).lineLimit(1)
                Spacer(minLength: 24)
                SettingSwitchMark(on: on)
            }.frame(maxWidth: .infinity)
        }.buttonStyle(SettingRowStyle(available: available)).disabled(!available).accessibilityValue(on ? "On" : "Off")
    }
}
/// A page opened from a row, full width, with a title and a line of explanation.
struct SettingPage<Content: View>: View {
    let title: String
    var note = ""
    @ViewBuilder let content: Content
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                Text(title).font(.tellyTitle)
                if !note.isEmpty { SettingNote(note) }
                content
            }.frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 36).padding(.vertical, 20)
        }.scrollClipDisabled().padding(60)
        .onExitCommand { dismiss() }
    }
}
/// A page of choices, one of them ticked. Choosing one goes back.
struct SettingChoices<Value: Hashable>: View {
    let title: String
    var note = ""
    let choices: [(value: Value, title: String)]
    let chosen: Value
    /// Two for a long list.
    var columns = 1
    let choose: (Value) -> Void
    @Environment(\.dismiss) private var dismiss
    @FocusState private var focused: Value?
    var body: some View {
        SettingPage(title: title, note: note) {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 36), count: columns), spacing: 22) {
                ForEach(choices, id: \.value) { choice in
                    Button { choose(choice.value); dismiss() } label: { SettingTick(title: choice.title, on: choice.value == chosen) }
                        .buttonStyle(SettingRowStyle()).focused($focused, equals: choice.value)
                        .accessibilityAddTraits(choice.value == chosen ? .isSelected : [])
                }
            }
        }.defaultFocus($focused, chosen)
    }
}
struct SettingTick: View {
    let title: String
    let on: Bool
    var body: some View {
        HStack(spacing: 18) {
            Text(title).lineLimit(1); Spacer(minLength: 24)
            Image(systemName: on ? "checkmark.circle.fill" : "circle").opacity(on ? 1 : 0.3)
        }.frame(maxWidth: .infinity)
    }
}
