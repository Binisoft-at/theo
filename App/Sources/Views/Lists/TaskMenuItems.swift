import SwiftUI
import TheoCore

/// Context-menu content for one or more tasks (long press on iOS, right click on macOS). The
/// items keep the words and symbols they have everywhere else, grouped by what they're about,
/// with Delete last.
struct TaskMenuItems: View {
    let tasks: [TaskItem]
    var onEdit: (() -> Void)?
    /// Opens the colourful quick-action panel above the line.
    var onQuickEdit: (() -> Void)?
    /// Move Up / Down by the lines shown (the list passes them; ranked pages sort by
    /// importance, not the stored order the store would use).
    var onMove: ((TaskStore.Direction) -> Void)?
    /// Indent under the line shown above it.
    var onIndent: (() -> Void)?
    /// Move to Top of Ties / to Bottom: only where the stored order is what's shown.
    var showsEdgeMoves = true

    @Environment(AppModel.self) private var app

    private var single: TaskItem? { tasks.count == 1 ? tasks.first : nil }
    private var allDone: Bool { tasks.allSatisfy(\.isDone) }

    var body: some View {
        if let onQuickEdit {
            Button(action: onQuickEdit) {
                Label("Quick Edit…", systemImage: "slider.horizontal.3")
            }
        }
        // One tap from the menu: ! / !! / !!!. Tapping the current level clears it.
        ControlGroup {
            ForEach([Priority.low, .medium, .high]) { level in
                Button {
                    let all = tasks.allSatisfy { $0.priority == level }
                    Motion.animate(Motion.list) { app.store.setPriority(tasks, all ? .normal : level) }
                } label: {
                    Label(level.title, systemImage: tasks.allSatisfy { $0.priority == level } ? "checkmark" : level.symbol)
                }
            }
        } label: {
            Label("Priority", systemImage: "exclamationmark")
        }

        Divider()

        Button {
            Motion.animate(Motion.list) { app.markDone(tasks, !allDone) }
        } label: {
            Label(allDone ? "Reopen" : "Mark as Done", systemImage: allDone ? "arrow.uturn.backward" : "checkmark.circle")
        }

        if let single {
            Button {
                Motion.animate(Motion.list) { app.addSubtask(to: single) }
            } label: {
                Label("Add Subtask", systemImage: "arrow.turn.down.right")
            }
            if let onEdit {
                Button(action: onEdit) {
                    Label("Edit Title", systemImage: "pencil")
                }
            }
            // The inspector on the Mac, the details sheet on iPhone and iPad.
            Button {
                app.showDetails(single)
            } label: {
                Label("Details…", systemImage: "info.circle")
            }
            // Where it was left: what was worked on, what's open, a finished part split off.
            if !single.isDone {
                Button {
                    app.standTask = single
                } label: {
                    Label(single.hasStand ? "Stand…" : "Record Stand…", systemImage: "flag.checkered")
                }
            }
        }

        Divider()

        Menu {
            ForEach(QuickDate.allCases) { quick in
                Button {
                    Motion.animate(Motion.list) { app.store.setDue(tasks, quick.date(from: app.dayStart)) }
                } label: {
                    Label(quick.title, systemImage: quick.symbol)
                }
            }
            Button {
                app.dateBatch = TaskBatch(tasks: tasks)
            } label: {
                Label("Choose Date…", systemImage: "calendar")
            }
            if tasks.contains(where: { $0.dueLocal != nil }) {
                Divider()
                Button(role: .destructive) {
                    Motion.animate(Motion.list) { app.store.setDue(tasks, nil) }
                } label: {
                    Label("Remove Deadline", systemImage: "calendar.badge.minus")
                }
            }
        } label: {
            Label("Deadline", systemImage: "calendar")
        }

        Menu {
            ForEach(PowerHours.presets, id: \.self) { value in
                Button {
                    Motion.animate(Motion.list) { app.store.setEstimate(tasks, value) }
                } label: {
                    if single?.estimate == value {
                        Label(PowerHours.format(value), systemImage: "checkmark")
                    } else {
                        Text(PowerHours.format(value))
                    }
                }
            }
            if let single {
                Button {
                    app.showDetails(single)
                } label: {
                    Label("Custom…", systemImage: "slider.horizontal.3")
                }
            }
            if tasks.contains(where: { $0.estimate > 0 }) {
                Divider()
                Button(role: .destructive) {
                    Motion.animate(Motion.list) { app.store.setEstimate(tasks, 0) }
                } label: {
                    Label("No Estimate", systemImage: "xmark.circle")
                }
            }
        } label: {
            Label("Estimate", systemImage: "timer")
        }

        if tasks.allSatisfy({ $0.dueLocal != nil }) {
            Menu {
                ForEach(Recurrence.common, id: \.self) { recurrence in
                    Button {
                        app.store.setRecurrence(tasks, recurrence)
                    } label: {
                        if single?.recurrence == recurrence {
                            Label(recurrence.title, systemImage: "checkmark")
                        } else {
                            Text(recurrence.title)
                        }
                    }
                }
                if tasks.contains(where: { $0.recurrence != nil }) {
                    Divider()
                    Button(role: .destructive) {
                        app.store.setRecurrence(tasks, nil)
                    } label: {
                        Label("Don't Repeat", systemImage: "xmark.circle")
                    }
                }
            } label: {
                Label("Repeat", systemImage: "repeat")
            }
        }

        // Ongoing: never finished, each check-off is logged for the day.
        let allOngoing = tasks.allSatisfy(\.isOngoing)
        Button {
            Motion.animate(Motion.list) { app.store.setOngoing(tasks, !allOngoing) }
        } label: {
            Label(allOngoing ? "Not Ongoing" : "Ongoing (Never Finished)", systemImage: allOngoing ? "infinity.circle" : "infinity")
        }

        if let single {
            Button {
                Motion.animate(Motion.layout) { app.matrixTask = single }
            } label: {
                Label("Place in Matrix…", systemImage: "square.grid.3x3")
            }
            if !single.isDone {
                Button {
                    app.startFocus(on: single)
                } label: {
                    Label("Start Focus", systemImage: "scope")
                }
            }
        }

        Divider()

        Menu {
            Button {
                Motion.animate(Motion.list) { app.move(tasks, toGroup: nil) }
            } label: {
                Label("Quick Entry", systemImage: "tray.and.arrow.down")
            }
            let allGroups = app.store.liveGroups()
            ForEach(GroupTree.ordered(allGroups), id: \.group.uuid) { item in
                Button {
                    Motion.animate(Motion.list) { app.move(tasks, toGroup: item.group.uuid) }
                } label: {
                    Label(GroupTree.path(of: item.group, in: allGroups), systemImage: item.group.symbol)
                }
            }
            Divider()
            Button {
                app.moveBatch = TaskBatch(tasks: tasks)
            } label: {
                Label("New Group…", systemImage: "folder.badge.plus")
            }
        } label: {
            Label("Move to", systemImage: "folder")
        }

        Button {
            app.tagBatch = TaskBatch(tasks: tasks)
        } label: {
            Label("Tags…", systemImage: "number")
        }

        if !allDone {
            Divider()
            if tasks.allSatisfy({ $0.isPlanned(for: app.dayStart) }) {
                Button {
                    Motion.animate(Motion.list) { app.deferToTomorrow(tasks) }
                } label: {
                    Label("Plan for Tomorrow", systemImage: "moon.zzz.fill")
                }
            } else {
                Button {
                    Motion.animate(Motion.list) { app.plan(tasks, for: app.dayStart) }
                } label: {
                    Label("Do Today", systemImage: "sun.max.fill")
                }
            }
            Menu {
                ForEach(1..<8, id: \.self) { offset in
                    let day = DayBoundary.current.dayStart(byAdding: offset, to: app.dayStart)
                    Button(offset == 1 ? "Tomorrow" : day.formatted(.dateTime.weekday(.wide).day().month())) {
                        Motion.animate(Motion.list) { app.plan(tasks, for: day) }
                    }
                }
                if tasks.contains(where: { $0.plannedDay != nil }) {
                    Divider()
                    Button(role: .destructive) {
                        Motion.animate(Motion.list) { app.plan(tasks, for: nil) }
                    } label: {
                        Label("Off Plan", systemImage: "calendar.badge.minus")
                    }
                }
            } label: {
                Label("Plan for…", systemImage: "calendar.badge.plus")
            }
        }

        if let single {
            Divider()
            Menu {
                if showsEdgeMoves {
                    Button {
                        Motion.animate(Motion.list) { app.store.moveToEdge(single, top: true) }
                    } label: {
                        Label("Move to Top of Ties", systemImage: "arrow.up.to.line")
                    }
                }
                Button {
                    if let onMove { onMove(.up) } else { Motion.animate(Motion.list) { app.store.move(single, .up) } }
                } label: {
                    Label("Move Up", systemImage: "arrow.up")
                }
                Button {
                    if let onMove { onMove(.down) } else { Motion.animate(Motion.list) { app.store.move(single, .down) } }
                } label: {
                    Label("Move Down", systemImage: "arrow.down")
                }
                if showsEdgeMoves {
                    Button {
                        Motion.animate(Motion.list) { app.store.moveToEdge(single, top: false) }
                    } label: {
                        Label("Move to Bottom", systemImage: "arrow.down.to.line")
                    }
                }
                Divider()
                Button {
                    if let onIndent { onIndent() } else { Motion.animate(Motion.list) { app.store.indent(single, by: 1) } }
                } label: {
                    Label("Indent", systemImage: "increase.indent")
                }
                Button {
                    Motion.animate(Motion.list) { app.store.indent(single, by: -1) }
                } label: {
                    Label("Outdent", systemImage: "decrease.indent")
                }
            } label: {
                Label("Arrange", systemImage: "arrow.up.arrow.down")
            }
            Button {
                Motion.animate(Motion.list) { app.store.duplicate(single) }
            } label: {
                Label("Duplicate", systemImage: "plus.square.on.square")
            }
        }

        // As text lines, for Notes, Mail or another Theo list (⌘V there adds them).
        Button {
            TaskClipboardBridge.copy(tasks.map { ($0, $0.indent) }, app: app)
        } label: {
            Label(tasks.count > 1 ? "Copy \(tasks.count) Lines" : "Copy", systemImage: "doc.on.doc")
        }

        Divider()
        Button(role: .destructive) {
            Motion.animate(Motion.list) { app.delete(tasks) }
        } label: {
            Label(tasks.count > 1 ? "Delete \(tasks.count) Tasks" : "Delete", systemImage: "trash")
        }
    }
}
