import SwiftUI
import TheoCore

/// Mail groups: some of the owner's own addresses under one name ("Tutoring": the tutoring
/// Gmail and tutoring@ of the owner's own domain). Choosing a group above the Mail page shows
/// only the mail sent to its addresses. Each group lists the owner's addresses to switch on
/// (every account's, then the others mail came to), and takes any other address or a whole domain
/// ("@example.org"). Opened from the Mail page (a sheet), from a mail's details ("Add … to a
/// Group…") and from Settings → Connections → Mail (pushed on iPhone and iPad).
struct MailGroupsEditor: View {
    /// In a sheet of its own: a Done button closes it.
    var showsDone = true
    /// One of the owner's addresses to offer on top and pick for a new group.
    var offered: String? = nil

    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var newName = ""
    /// The addresses picked for the new group.
    @State private var newMembers: [String] = []
    @State private var newOther = ""
    @State private var invalidNew = false
    @State private var showsMoreNew = false
    /// The offered address was picked for the new group once (picking it off again sticks).
    @State private var tookOffer = false

    var body: some View {
        let mail = app.mail
        let groups = mail.settings.liveGroups
        let known = mail.ownerAddresses
        let accounts = mail.settings.liveAccounts
        Form {
            Section {
                Text(Self.explanation)
                    .theoFont(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            // An address of the owner's goes only into a group of his addresses (not one of
            // senders, from 1.25).
            let addressGroups = groups.filter(\.ownAddresses)
            if let offered = offeredAddress, !addressGroups.isEmpty, !addressGroups.contains(where: { Self.holds($0, offered) }) {
                offerSection(offered, groups: addressGroups)
            }
            ForEach(groups) { group in
                MailGroupSection(group: group, known: known, accounts: accounts)
            }
            newGroupSection(known: known, accounts: accounts)
        }
        .formStyle(.grouped)
        .theoGroupedBackground()
        .navigationTitle("Mail Groups")
        .toolbar {
            if showsDone {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .onAppear {
            guard let offered = offeredAddress, !tookOffer else { return }
            tookOffer = true
            // Already in a group: nothing to offer.
            guard !app.mail.settings.liveGroups.contains(where: { $0.ownAddresses && Self.holds($0, offered) }) else { return }
            if !newMembers.contains(offered) { newMembers.append(offered) }
        }
    }

    private static var explanation: String {
        #if os(macOS)
        "Group your own addresses, for example Tutoring: your tutoring Gmail and tutoring@yourdomain. Click the group on the Mail page to see only the mail sent to them."
        #else
        "Group your own addresses, for example Tutoring: your tutoring Gmail and tutoring@yourdomain. Tap the group on the Mail page to see only the mail sent to them."
        #endif
    }

    private var offeredAddress: String? {
        offered.flatMap(MailGroup.member)
    }

    /// Whether the group takes mail to `address`: the address itself, or its domain.
    static func holds(_ group: MailGroup, _ address: String) -> Bool {
        let domain = MailAddress(address: address).domain
        return group.members.contains { member in
            if member.hasPrefix("@") {
                let parent = String(member.dropFirst())
                return domain == parent || domain.hasSuffix("." + parent)
            }
            return member == address
        }
    }

    /// "alex@example.org": Add to Tutoring, Add to Work, or a new group below (picked already).
    private func offerSection(_ address: String, groups: [MailGroup]) -> some View {
        Section {
            ForEach(groups) { group in
                Button {
                    Motion.animate(Motion.list) {
                        app.mail.addToGroup(groupID: group.id, member: address)
                        newMembers.removeAll { $0 == address }
                    }
                } label: {
                    Label {
                        Text(verbatim: "Add to " + group.name)
                    } icon: {
                        Image(systemName: "plus.circle.fill")
                            .foregroundStyle(Tint.mail)
                    }
                }
            }
        } header: {
            Text(verbatim: address)
                .textCase(nil)
        } footer: {
            Text("Or make a new group with it below: it's picked already.")
                .theoFont(.footnote)
        }
    }

    // MARK: - New group

    private func newGroupSection(known: [String], accounts: [MailAccount]) -> some View {
        let accountAddresses = Set(accounts.map(\.address))
        let main = known.filter { accountAddresses.contains($0) || newMembers.contains($0) }
        let more = known.filter { !main.contains($0) }
        let typed = newMembers.filter { !known.contains($0) }
        return Section {
            TextField("Name, e.g. Tutoring", text: $newName)
                .onSubmit(addGroup)
            ForEach(main, id: \.self) { address in
                MailAddressToggle(address: address, account: accounts.first { $0.address == address },
                                  isOn: newBinding(address))
            }
            if !more.isEmpty {
                DisclosureGroup(isExpanded: $showsMoreNew) {
                    ForEach(more, id: \.self) { address in
                        MailAddressToggle(address: address, account: nil, isOn: newBinding(address))
                    }
                } label: {
                    Text(verbatim: Self.moreTitle(more.count))
                }
            }
            ForEach(typed, id: \.self) { member in
                MailMemberRow(member: member) {
                    Motion.animate(Motion.list) { newMembers.removeAll { $0 == member } }
                }
            }
            MailMemberField(text: $newOther, invalid: invalidNew, add: addNewOther)
            Button("Create Group", action: addGroup)
                .disabled(trimmedName.isEmpty)
        } header: {
            Text("New Group")
        } footer: {
            Text("Pick the addresses whose mail belongs together. A whole domain works too: @example.org.")
                .theoFont(.footnote)
        }
    }

    static func moreTitle(_ count: Int) -> String {
        count == 1 ? "1 More of Your Addresses" : String(count) + " More of Your Addresses"
    }

    private func newBinding(_ address: String) -> Binding<Bool> {
        Binding(
            get: { newMembers.contains(address) },
            set: { on in
                if on {
                    if !newMembers.contains(address) { newMembers.append(address) }
                } else {
                    newMembers.removeAll { $0 == address }
                }
            }
        )
    }

    private func addNewOther() {
        guard let member = MailGroup.member(newOther) else {
            Motion.animate(Motion.list) { invalidNew = true }
            return
        }
        Motion.animate(Motion.list) {
            invalidNew = false
            if !newMembers.contains(member) { newMembers.append(member) }
        }
        newOther = ""
    }

    private var trimmedName: String {
        newName.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func addGroup() {
        let name = trimmedName
        guard !name.isEmpty else { return }
        let members = newMembers
        Motion.animate(Motion.list) {
            app.mail.saveGroup(MailGroup(name: name, members: members, updatedAt: Date()))
        }
        newName = ""
        newMembers = []
        newOther = ""
        invalidNew = false
    }
}

/// One group: its name, the owner's addresses to switch on (the accounts' and those already in
/// it, the rest folded away), other addresses or domains in it (each with a remove button), a
/// field to add one, and Delete Group.
private struct MailGroupSection: View {
    let group: MailGroup
    let known: [String]
    let accounts: [MailAccount]

    @Environment(AppModel.self) private var app
    @State private var name: String
    @State private var newMember = ""
    @State private var invalid = false
    @State private var confirmsDelete = false
    @State private var showsMore = false

    init(group: MailGroup, known: [String], accounts: [MailAccount]) {
        self.group = group
        self.known = known
        self.accounts = accounts
        _name = State(initialValue: group.name)
    }

    var body: some View {
        if group.ownAddresses {
            addressSection
        } else {
            senderSection
        }
    }

    /// A group made with 1.25: its members are senders, and it shows their mail, as it did then.
    /// One button makes it a group of the owner's own addresses (starting empty).
    private var senderSection: some View {
        Section {
            TextField("Name", text: $name)
                .onSubmit(saveName)
                .onDisappear(perform: saveName)
            ForEach(group.members, id: \.self) { member in
                MailMemberRow(member: member) { remove(member) }
            }
            MailMemberField(text: $newMember, invalid: invalid, add: addMember)
            Button("Use My Addresses Instead") {
                guard var changed = app.mail.settings.liveGroups.first(where: { $0.id == group.id }) else { return }
                changed.members = []
                changed.ownAddresses = true
                changed.updatedAt = Date()
                Motion.animate(Motion.list) { app.mail.saveGroup(changed) }
            }
            deleteButton
        } header: {
            Text(verbatim: group.name.isEmpty ? "Group" : group.name)
        } footer: {
            Text(verbatim: "Made with an earlier version of Theo: it shows the mail these senders send. "
                 + "Use My Addresses Instead makes it a group of your own addresses, like the others.")
                .theoFont(.footnote)
        }
    }

    private var deleteButton: some View {
        Button("Delete Group", role: .destructive) {
            confirmsDelete = true
        }
        .confirmationDialog("Delete “" + group.name + "”?", isPresented: $confirmsDelete, titleVisibility: .visible) {
            Button("Delete Group", role: .destructive) {
                Motion.animate(Motion.list) { app.mail.deleteGroup(id: group.id) }
            }
        } message: {
            Text("The mail stays; only the group goes.")
        }
    }

    private var addressSection: some View {
        let accountAddresses = Set(accounts.map(\.address))
        let main = known.filter { accountAddresses.contains($0) || group.members.contains($0) }
        let more = known.filter { !main.contains($0) }
        let typed = group.members.filter { !known.contains($0) }
        return Section {
            TextField("Name", text: $name)
                .onSubmit(saveName)
                .onDisappear(perform: saveName)
            ForEach(main, id: \.self) { address in
                MailAddressToggle(address: address, account: accounts.first { $0.address == address },
                                  isOn: binding(address))
            }
            if !more.isEmpty {
                DisclosureGroup(isExpanded: $showsMore) {
                    ForEach(more, id: \.self) { address in
                        MailAddressToggle(address: address, account: nil, isOn: binding(address))
                    }
                } label: {
                    Text(verbatim: MailGroupsEditor.moreTitle(more.count))
                }
            }
            ForEach(typed, id: \.self) { member in
                MailMemberRow(member: member) { remove(member) }
            }
            MailMemberField(text: $newMember, invalid: invalid, add: addMember)
            deleteButton
        } header: {
            Text(verbatim: group.name.isEmpty ? "Group" : group.name)
        } footer: {
            Text(verbatim: Self.summary(group))
                .theoFont(.footnote)
        }
    }

    /// "Mail sent to 2 of your addresses shows under Tutoring."
    private static func summary(_ group: MailGroup) -> String {
        let name = group.name.isEmpty ? "this group" : group.name
        switch group.members.count {
        case 0: return "No addresses yet: switch on the ones whose mail belongs under " + name + "."
        case 1: return "Mail sent to this address shows under " + name + "."
        default: return "Mail sent to these " + String(group.members.count) + " addresses shows under " + name + "."
        }
    }

    private func binding(_ address: String) -> Binding<Bool> {
        Binding(
            get: { group.members.contains(address) },
            set: { on in
                if on {
                    Motion.animate(Motion.list) { app.mail.addToGroup(groupID: group.id, member: address) }
                } else {
                    remove(address)
                }
            }
        )
    }

    private func saveName() {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != group.name else { return }
        // The field also saves when it leaves the screen, which is what happens right after
        // Delete Group (or a deletion on another device): this copy of the group is out of date
        // then, and saving it would bring the group back.
        guard let live = app.mail.settings.liveGroups.first(where: { $0.id == group.id }) else { return }
        var changed = live
        changed.name = trimmed
        changed.updatedAt = Date()
        app.mail.saveGroup(changed)
    }

    private func addMember() {
        guard let member = MailGroup.member(newMember) else {
            Motion.animate(Motion.list) { invalid = true }
            return
        }
        Motion.animate(Motion.list) {
            invalid = false
            app.mail.addToGroup(groupID: group.id, member: member)
        }
        newMember = ""
    }

    private func remove(_ member: String) {
        // The group as it is now: an address switched on a moment ago is in it.
        guard var changed = app.mail.settings.liveGroups.first(where: { $0.id == group.id }) else { return }
        changed.members.removeAll { $0 == member }
        changed.updatedAt = Date()
        Motion.animate(Motion.list) { app.mail.saveGroup(changed) }
    }
}

/// One of the owner's addresses as a switch: on, it's in the group. An account's address has
/// its colour's dot and the account's name under it.
private struct MailAddressToggle: View {
    let address: String
    let account: MailAccount?
    @Binding var isOn: Bool

    var body: some View {
        Toggle(isOn: $isOn) {
            HStack(spacing: 10) {
                Circle()
                    .fill(account.map { MailLook.accountColor($0) } ?? Color.secondary.opacity(0.35))
                    .frame(width: 8, height: 8)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text(verbatim: address)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    if let account {
                        Text(verbatim: account.label)
                            .theoFont(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
    }
}

/// An address or domain typed into a group, with its remove button.
private struct MailMemberRow: View {
    let member: String
    let remove: () -> Void

    var body: some View {
        HStack {
            Text(verbatim: member)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 8)
            Button(role: .destructive, action: remove) {
                Image(systemName: "minus.circle.fill")
                    .foregroundStyle(.red)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("Remove " + member)
        }
    }
}

/// "Add address or @domain" and its Add button, with a word when it's neither.
private struct MailMemberField: View {
    @Binding var text: String
    let invalid: Bool
    let add: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            TextField("Add address or @domain", text: $text)
                #if os(iOS)
                .keyboardType(.emailAddress)
                .textInputAutocapitalization(.never)
                #endif
                .autocorrectionDisabled()
                .onSubmit(add)
            Button("Add", action: add)
                .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
        if invalid {
            Text("That's neither an address nor a domain.")
                .theoFont(.footnote)
                .foregroundStyle(Tint.todayInk)
        }
    }
}
