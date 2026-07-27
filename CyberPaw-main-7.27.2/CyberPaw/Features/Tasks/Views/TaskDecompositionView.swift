import SwiftUI

struct TaskDecompositionView: View {
    @ObservedObject var viewModel: TaskListViewModel
    let sourceTask: TaskItem

    @Environment(\.dismiss) private var dismiss
    @FocusState private var isInputFocused: Bool

    @State private var subtasks: [EditableSubtask] = []
    @State private var isSaving = false

    private var selectedSubtasks: [EditableSubtask] {
        subtasks.filter(\.isIncluded)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Task") {
                    Text(sourceTask.title)
                        .font(.headline)

                    if !sourceTask.description.isEmpty {
                        Text(sourceTask.description)
                            .foregroundStyle(.secondary)
                    }

                    LabeledContent(
                        "Deadline",
                        value: sourceTask.deadline.formatted(date: .abbreviated, time: .shortened)
                    )
                    LabeledContent("Priority", value: sourceTask.priority.label)
                }

                if viewModel.isDecomposing && subtasks.isEmpty {
                    Section {
                        HStack {
                            ProgressView()
                            Text("Generating steps...")
                                .foregroundStyle(.secondary)
                        }
                    }
                } else if subtasks.isEmpty {
                    Section {
                        Button {
                            generate()
                        } label: {
                            Label("Try Again", systemImage: "arrow.clockwise")
                                .frame(maxWidth: .infinity)
                        }
                    }
                }

                if !subtasks.isEmpty {
                    Section("Review Steps") {
                        ForEach($subtasks) { $subtask in
                            DisclosureGroup {
                                TextField("Title", text: $subtask.title)
                                    .focused($isInputFocused)
                                TextField("Description", text: $subtask.details, axis: .vertical)
                                    .lineLimit(2...4)
                                    .focused($isInputFocused)
                                DatePicker(
                                    "Deadline",
                                    selection: $subtask.deadline,
                                    in: Date()...sourceTask.deadline
                                )
                                Picker("Priority", selection: $subtask.priority) {
                                    ForEach(TaskPriority.allCases) { item in
                                        Text(item.label).tag(item)
                                    }
                                }
                                if !subtask.rationale.isEmpty {
                                    Text(subtask.rationale)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            } label: {
                                Toggle(isOn: $subtask.isIncluded) {
                                    Text(subtask.title)
                                        .lineLimit(2)
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle("Break Down Task")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }

                if !subtasks.isEmpty {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Add \(selectedSubtasks.count)") {
                            saveSelected()
                        }
                        .disabled(
                            selectedSubtasks.isEmpty ||
                            selectedSubtasks.contains {
                                $0.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                            } ||
                            isSaving
                        )
                    }
                }

                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Done") { isInputFocused = false }
                }
            }
            .alert(
                "Task Breakdown",
                isPresented: Binding(
                    get: { viewModel.decompositionErrorMessage != nil },
                    set: { if !$0 { viewModel.decompositionErrorMessage = nil } }
                )
            ) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(viewModel.decompositionErrorMessage ?? "")
            }
            .task(id: sourceTask.id) {
                await generateSteps()
            }
        }
    }

    private func generate() {
        isInputFocused = false
        Task {
            await generateSteps()
        }
    }

    private func generateSteps() async {
        let suggestions = await viewModel.decomposeTask(sourceTask)
        if !suggestions.isEmpty {
            subtasks = suggestions.map(EditableSubtask.init)
        }
    }

    private func saveSelected() {
        isSaving = true
        Task {
            let saved = await viewModel.saveDecomposedTasks(
                selectedSubtasks.map(\.suggestion)
            )
            isSaving = false
            if saved {
                dismiss()
            }
        }
    }
}

private struct EditableSubtask: Identifiable {
    let id: UUID
    var isIncluded: Bool
    var title: String
    var details: String
    var deadline: Date
    var priority: TaskPriority
    var rationale: String

    init(suggestion: TaskDecompositionSuggestion) {
        self.id = suggestion.id
        self.isIncluded = true
        self.title = suggestion.title
        self.details = suggestion.details
        self.deadline = suggestion.deadline
        self.priority = suggestion.priority
        self.rationale = suggestion.rationale
    }

    var suggestion: TaskDecompositionSuggestion {
        TaskDecompositionSuggestion(
            id: id,
            title: title.trimmingCharacters(in: .whitespacesAndNewlines),
            details: details.trimmingCharacters(in: .whitespacesAndNewlines),
            deadline: deadline,
            priority: priority,
            rationale: rationale
        )
    }
}
