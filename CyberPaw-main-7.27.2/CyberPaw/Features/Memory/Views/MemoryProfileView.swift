import SwiftUI

struct MemoryProfileView: View {
    @ObservedObject var viewModel: MemoryProfileViewModel
    @State private var selectedMemory: MemoryRecord?
    @State private var editingMemory: MemoryRecord?
    @State private var pendingAction: DestructiveAction?
    @State private var showingCategorySettings = false
    @State private var showingTimeRangeClear = false
    @State private var startDate = Calendar.current.date(byAdding: .day, value: -7, to: Date()) ?? Date()
    @State private var endDate = Date()

    var body: some View {
        List {
            overviewSection
            filterSection
            memorySection
            bulkActionsSection
        }
        .navigationTitle("Memory Profile")
        .searchable(text: $viewModel.searchText, prompt: "Search memories")
        .task {
            await viewModel.load()
        }
        .refreshable {
            await viewModel.load()
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    showingCategorySettings = true
                } label: {
                    Image(systemName: "slider.horizontal.3")
                }
                .accessibilityLabel("Memory category settings")
            }
        }
        .overlay {
            if viewModel.loadState == .loading {
                ProgressView("Loading memory")
                    .padding()
                    .background(.thinMaterial)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
        }
        .sheet(item: $selectedMemory) { memory in
            MemoryDetailView(memory: memory, viewModel: viewModel)
        }
        .sheet(item: $editingMemory) { memory in
            MemoryEditView(memory: memory, viewModel: viewModel)
        }
        .sheet(isPresented: $showingCategorySettings) {
            NavigationStack {
                MemoryCategorySettingsView(viewModel: viewModel)
            }
        }
        .sheet(isPresented: $showingTimeRangeClear) {
            NavigationStack {
                Form {
                    DatePicker("Start", selection: $startDate, displayedComponents: [.date])
                    DatePicker("End", selection: $endDate, displayedComponents: [.date])
                    Text("Memories created or evidenced in this range will be deleted.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                .navigationTitle("Clear by Time")
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") {
                            showingTimeRangeClear = false
                        }
                    }
                    ToolbarItem(placement: .destructiveAction) {
                        Button("Review") {
                            pendingAction = .clearTimeRange(start: startDate, end: endDate)
                            showingTimeRangeClear = false
                        }
                    }
                }
            }
            .presentationDetents([.medium])
        }
        .confirmationDialog(
            pendingAction?.title ?? "Confirm",
            isPresented: Binding(
                get: { pendingAction != nil },
                set: { if !$0 { pendingAction = nil } }
            ),
            titleVisibility: .visible
        ) {
            if let pendingAction {
                Button(pendingAction.buttonTitle, role: .destructive) {
                    perform(pendingAction)
                    self.pendingAction = nil
                }
            }
            Button("Cancel", role: .cancel) {
                pendingAction = nil
            }
        } message: {
            Text(pendingAction?.message ?? "")
        }
        .alert("Memory Error", isPresented: Binding(
            get: { viewModel.errorMessage != nil },
            set: { if !$0 { viewModel.errorMessage = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(viewModel.errorMessage ?? "")
        }
        .alert("Memory Updated", isPresented: Binding(
            get: { viewModel.deletionSummary != nil },
            set: { if !$0 { viewModel.deletionSummary = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(viewModel.deletionSummary?.message ?? "")
        }
    }

    private var overviewSection: some View {
        Section("Overview") {
            if viewModel.categorySummaries.allSatisfy({ $0.totalCount == 0 }) {
                EmptyStateView(
                    title: "No persistent memory yet",
                    message: "CyberPaw will show remembered preferences, goals, and patterns here once they are created."
                )
                .listRowBackground(Color.clear)
            } else {
                ForEach(viewModel.categorySummaries) { summary in
                    Button {
                        viewModel.selectedCategory = summary.kind
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(viewModel.label(for: summary.kind))
                                    .font(.headline)
                                Text("\(summary.activeCount) active • \(summary.candidateCount) candidates")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            if summary.isDisabled {
                                Label("Disabled", systemImage: "nosign")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(
                        "\(viewModel.label(for: summary.kind)), \(summary.activeCount) active memories, \(summary.candidateCount) candidates"
                    )
                }
            }
        }
    }

    private var filterSection: some View {
        Section("Filters") {
            Picker("Status", selection: $viewModel.statusFilter) {
                ForEach(MemoryProfileViewModel.StatusFilter.allCases) { filter in
                    Text(filter.label).tag(filter)
                }
            }

            Picker("Category", selection: $viewModel.selectedCategory) {
                Text("All Categories").tag(MemoryKind?.none)
                ForEach(MemoryKind.allCases) { kind in
                    Text(viewModel.label(for: kind)).tag(Optional(kind))
                }
            }
        }
    }

    private var memorySection: some View {
        Section("Memories") {
            if viewModel.visibleMemories.isEmpty {
                EmptyStateView(
                    title: "No matching memories",
                    message: "Try another search, category, or status filter."
                )
                .listRowBackground(Color.clear)
            } else {
                ForEach(viewModel.visibleMemories) { memory in
                    MemoryCardView(
                        memory: memory,
                        sourceLabel: viewModel.sourceLabel(for: memory),
                        provenanceSummary: viewModel.provenanceSummary(for: memory),
                        categoryLabel: viewModel.label(for: memory.kind),
                        statusLabel: viewModel.label(for: memory.status),
                        sensitivityLabel: viewModel.label(for: memory.sensitivity),
                        confirm: { viewModel.confirm(memory) },
                        reject: { pendingAction = .reject(memory) },
                        edit: { editingMemory = memory },
                        delete: { pendingAction = .delete(memory) },
                        details: { selectedMemory = memory }
                    )
                }
            }
        }
    }

    private var bulkActionsSection: some View {
        Section {
            Button {
                if let selectedCategory = viewModel.selectedCategory {
                    pendingAction = .clearCategory(selectedCategory)
                }
            } label: {
                Label("Clear selected category", systemImage: "folder.badge.minus")
            }
            .disabled(viewModel.selectedCategory == nil)

            Button {
                showingTimeRangeClear = true
            } label: {
                Label("Clear by created/evidence time", systemImage: "calendar.badge.minus")
            }

            Button(role: .destructive) {
                pendingAction = .clearAll
            } label: {
                Label("Clear all memory", systemImage: "trash")
            }
        } header: {
            Text("Controls")
        } footer: {
            Text("Destructive actions call the memory repository and immediately remove deleted records from retrieval.")
        }
    }

    private func perform(_ action: DestructiveAction) {
        switch action {
        case .delete(let memory):
            viewModel.delete(memory)
        case .reject(let memory):
            viewModel.rejectCandidate(memory)
        case .clearCategory(let kind):
            viewModel.clearCategory(kind)
        case .clearTimeRange(let start, let end):
            let lower = min(start, end)
            let upper = Calendar.current.date(
                byAdding: .day,
                value: 1,
                to: max(start, end)
            ) ?? max(start, end)
            viewModel.clearCreated(in: DateInterval(start: lower, end: upper))
        case .clearAll:
            viewModel.clearAll()
        }
    }
}

private enum DestructiveAction: Identifiable {
    case delete(MemoryRecord)
    case reject(MemoryRecord)
    case clearCategory(MemoryKind)
    case clearTimeRange(start: Date, end: Date)
    case clearAll

    var id: String {
        switch self {
        case .delete(let memory): return "delete-\(memory.id)"
        case .reject(let memory): return "reject-\(memory.id)"
        case .clearCategory(let kind): return "category-\(kind.rawValue)"
        case .clearTimeRange(let start, let end): return "range-\(start.timeIntervalSince1970)-\(end.timeIntervalSince1970)"
        case .clearAll: return "all"
        }
    }

    var title: String {
        switch self {
        case .delete: return "Delete memory?"
        case .reject: return "Reject candidate?"
        case .clearCategory(let kind): return "Clear \(MemoryProfileViewModel.label(for: kind))?"
        case .clearTimeRange: return "Clear memories in this time range?"
        case .clearAll: return "Clear all persistent memory?"
        }
    }

    var message: String {
        switch self {
        case .delete:
            return "This memory will be deleted and excluded from retrieval immediately."
        case .reject:
            return "This candidate memory will be deleted rather than accepted."
        case .clearCategory:
            return "All non-deleted memories in this category will be deleted."
        case .clearTimeRange:
            return "Memories created or evidenced in the selected time range will be deleted."
        case .clearAll:
            return "All persistent memories will be deleted. Existing external provider logs are not controlled by this app."
        }
    }

    var buttonTitle: String {
        switch self {
        case .delete: return "Delete"
        case .reject: return "Reject"
        case .clearCategory: return "Clear Category"
        case .clearTimeRange: return "Clear Time Range"
        case .clearAll: return "Clear All"
        }
    }
}

private struct MemoryCardView: View {
    let memory: MemoryRecord
    let sourceLabel: String
    let provenanceSummary: String
    let categoryLabel: String
    let statusLabel: String
    let sensitivityLabel: String
    let confirm: () -> Void
    let reject: () -> Void
    let edit: () -> Void
    let delete: () -> Void
    let details: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(memory.assertion)
                        .font(.headline)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(provenanceSummary)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                MemorySourceBadge(label: sourceLabel)
            }

            HStack {
                Label(categoryLabel, systemImage: "tray.full")
                Text(statusLabel)
                Text(sensitivityLabel)
            }
            .font(.caption)
            .foregroundStyle(.secondary)

            HStack {
                Text("Confidence \(memory.confidence.formatted(.percent.precision(.fractionLength(0))))")
                Text("Updated \(memory.updatedAt.formatted(date: .abbreviated, time: .omitted))")
            }
            .font(.caption)
            .foregroundStyle(.secondary)

            HStack {
                if memory.status == .candidate {
                    Button("Accept", action: confirm)
                        .buttonStyle(.borderedProminent)
                    Button("Reject", role: .destructive, action: reject)
                        .buttonStyle(.bordered)
                }

                Button("Details", action: details)
                    .buttonStyle(.bordered)
                Button("Edit", action: edit)
                    .buttonStyle(.bordered)
                Button("Delete", role: .destructive, action: delete)
                    .buttonStyle(.bordered)
            }
            .font(.caption)
        }
        .padding(.vertical, 8)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(
            "\(sourceLabel) memory. \(memory.assertion). \(statusLabel). Confidence \(Int(memory.confidence * 100)) percent."
        )
    }
}

private struct MemorySourceBadge: View {
    let label: String

    var body: some View {
        Text(label)
            .font(.caption.bold())
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .foregroundStyle(color)
            .background(color.opacity(0.14))
            .clipShape(Capsule())
    }

    private var color: Color {
        switch label {
        case "User verified": return .green
        case "User stated": return .blue
        default: return .orange
        }
    }
}

private struct MemoryDetailView: View {
    let memory: MemoryRecord
    @ObservedObject var viewModel: MemoryProfileViewModel

    var body: some View {
        NavigationStack {
            List {
                Section("Assertion") {
                    Text(memory.assertion)
                    LabeledContent("Canonical key", value: memory.canonicalKey)
                    LabeledContent("Category", value: viewModel.label(for: memory.kind))
                    LabeledContent("Status", value: viewModel.label(for: memory.status))
                    LabeledContent("Verified", value: memory.userVerified ? "Yes" : "No")
                }

                Section("Validity") {
                    LabeledContent("Created", value: memory.createdAt.formatted(date: .abbreviated, time: .shortened))
                    LabeledContent("Updated", value: memory.updatedAt.formatted(date: .abbreviated, time: .shortened))
                    LabeledContent("Valid from", value: memory.validFrom.formatted(date: .abbreviated, time: .shortened))
                    LabeledContent("Valid until", value: memory.validUntil?.formatted(date: .abbreviated, time: .shortened) ?? "Current")
                    if let supersededMemoryID = memory.supersededMemoryID {
                        LabeledContent("Supersedes", value: supersededMemoryID.uuidString)
                    }
                }

                Section("Why CyberPaw remembers this") {
                    Text(viewModel.provenanceSummary(for: memory))
                    ForEach(memory.evidence) { evidence in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(evidence.summary ?? "Evidence without summary")
                                .font(.subheadline)
                            Text("\(evidence.type.rawValue) • \(evidence.createdAt.formatted(date: .abbreviated, time: .shortened))")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .accessibilityLabel(evidence.summary ?? "Memory evidence")
                    }
                }

                Section("Version history") {
                    if let supersededMemoryID = memory.supersededMemoryID {
                        Text("This memory replaced \(supersededMemoryID.uuidString).")
                    } else if memory.status == .superseded {
                        Text("This memory was superseded by a newer user profile version.")
                    } else {
                        Text("No prior version is linked.")
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .navigationTitle("Memory Detail")
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}

private struct MemoryEditView: View {
    let memory: MemoryRecord
    @ObservedObject var viewModel: MemoryProfileViewModel
    @Environment(\.dismiss) private var dismiss
    @State private var assertion: String
    @State private var sensitivity: MemorySensitivity

    init(memory: MemoryRecord, viewModel: MemoryProfileViewModel) {
        self.memory = memory
        self.viewModel = viewModel
        _assertion = State(initialValue: memory.assertion)
        _sensitivity = State(initialValue: memory.sensitivity)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextEditor(text: $assertion)
                        .frame(minHeight: 120)
                        .accessibilityLabel("Memory assertion")

                    Picker("Sensitivity", selection: $sensitivity) {
                        ForEach(MemorySensitivity.allCases) { level in
                            Text(viewModel.label(for: level)).tag(level)
                        }
                    }
                } header: {
                    Text("Memory")
                } footer: {
                    Text("Saving creates a new user-verified replacement and preserves the previous version.")
                }
            }
            .navigationTitle("Edit Memory")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        dismiss()
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        viewModel.edit(memory, assertion: assertion, sensitivity: sensitivity)
                        dismiss()
                    }
                }
            }
        }
    }
}

private struct MemoryCategorySettingsView: View {
    @ObservedObject var viewModel: MemoryProfileViewModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        Form {
            Section {
                ForEach(MemoryKind.allCases) { kind in
                    Toggle(
                        viewModel.label(for: kind),
                        isOn: Binding(
                            get: { viewModel.isCategoryDisabled(kind) },
                            set: { viewModel.setCategory(kind, disabled: $0) }
                        )
                    )
                    .accessibilityLabel("Disable \(viewModel.label(for: kind)) memory")
                }
            } header: {
                Text("Disabled Categories")
            } footer: {
                Text("Disabled categories create suppression rules so CyberPaw does not reconstruct that category automatically.")
            }
        }
        .navigationTitle("Memory Settings")
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Done") {
                    dismiss()
                }
            }
        }
    }
}
