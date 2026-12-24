import SwiftUI
import TheoCore

/// Mail groups: a name and the senders in it, by address or a whole domain ("@example.org").
/// Choosing a group above the Mail page shows only its mail. Opened from the Mail page's ⋯
/// menu (a sheet) and from Settings → Connections → Mail (pushed on iPhone and iPad).
struct MailGroupsEditor: View {
    /// In a sheet of its own: a Done button closes it.
    var showsDone = true

    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var newName = ""

    var body: some View {
        let groups = app.mail.settings.liveGroups
        Form {
            ForEach(groups) { group in
                MailGroupSection(group: group)
            }
            Section {
                HStack(spacing: 8) {
                    TextField("Name, e.g. Tutoring", text: $newName)
                        .onSubmit(addGroup)
                    Button("Add", action: addGroup)
                        .disabled(trimmedName.isEmpty)
                }
            } header: {
                Text("New Group")
            } footer: {
                Text("Add the senders once the group is made: an address, or a whole domain written as @example.org.")
                    .theoFont(.footnote)
            }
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
    }

    private var trimmedName: String {
        newName.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func addGroup() {
        let name = trimmedName
        guard !name.isEmpty else { return }
        Motion.animate(Motion.list) {
            app.mail.saveGroup(MailGroup(name: name, updatedAt: Date()))
        }
        newName = ""
    }
}

/// One group: its name, its senders (each with a remove button), a field to add one, and
/// Delete Group.
private struct MailGroupSection: View {
    let group: MailGroup

    @Environment(AppModel.self) private var app
    @State private var name: String
    @State private var newMember = ""
    @State private var invalid = false
    @State private var confirmsDelete = false

    init(group: MailGroup) {
        self.group = group
        _name = State(initialValue: group.name)
    }

    var body: some View {
        Section {
            TextField("Name", text: $name)
                .onSubmit(saveName)
                .onDisappear(perform: saveName)
            ForEach(group.members, id: \.self) { member in
                HStack {
                    Text(verbatim: member)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer(minLength: 8)
                    Button(role: .destructive) {
                        remove(member)
                    } label: {
                        Image(systemName: "minus.circle.fill")
                            .foregroundStyle(.red)
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("Remove " + member)
                }
            }
            HStack(spacing: 8) {
                TextField("name@example.org or @example.org", text: $newMember)
                    #if os(iOS)
                    .keyboardType(.emailAddress)
                    .textInputAutocapitalization(.never)
                    #endif
                    .autocorrectionDisabled()
                    .onSubmit(addMember)
                Button("Add", action: addMember)
                    .disabled(newMember.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            if invalid {
                Text("That's neither an address nor a domain.")
                    .theoFont(.footnote)
                    .foregroundStyle(Tint.todayInk)
            }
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
        } header: {
            Text(verbatim: group.name.isEmpty ? "Group" : group.name)
        }
    }

    private func saveName() {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != group.name else { return }
        // The field also saves when it leaves the screen, which is what happens right after
        // Delete Group (or a deletion on another device): this copy of the group is out of date
        // then, and saving it would bring the group back.
        guard app.mail.settings.liveGroups.contains(where: { $0.id == group.id }) else { return }
        var changed = group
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
        var changed = group
        changed.members.removeAll { $0 == member }
        changed.updatedAt = Date()
        Motion.animate(Motion.list) { app.mail.saveGroup(changed) }
    }
}
