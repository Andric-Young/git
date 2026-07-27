import Foundation

nonisolated struct MemoryEvidenceAggregator: Sendable {
    private struct CandidateSeed: Equatable {
        var kind: MemoryKind
        var canonicalKey: String
        var assertion: String
        var status: MemoryStatus
        var userVerified: Bool
        var relatedTaskID: UUID?
        var relatedFocusSessionID: UUID?
        var relatedRewardID: UUID?
        var evidenceType: MemoryEvidenceType
        var evidenceSummary: String
        var sensitivity: MemorySensitivity
    }

    var configuration: MemoryEvidenceAggregatorConfiguration

    init(configuration: MemoryEvidenceAggregatorConfiguration = .researchInitial) {
        self.configuration = configuration
    }

    func aggregate(
        events: [MemoryEvent],
        now: Date = Date()
    ) -> [MemoryEvidenceAggregationResult] {
        let seededEvents = events.compactMap { event -> (MemoryEvent, CandidateSeed)? in
            guard let seed = makeSeed(from: event) else { return nil }
            return (event, seed)
        }
        let grouped = Dictionary(grouping: seededEvents) { $0.1.canonicalKey }

        return grouped.values.compactMap { entries in
            guard let first = entries.sorted(by: eventOrdering).first else { return nil }
            let events = entries.map(\.0)
            let seeds = entries.map(\.1)
            let sensitivity = mostSensitive(from: seeds)
            let evidence = entries
                .sorted(by: eventOrdering)
                .map { event, seed in
                    MemoryEvidence(
                        id: MemoryEvent.stableID(
                            kind: event.kind,
                            sourceType: event.sourceType,
                            sourceObjectID: event.id,
                            occurredAt: event.occurredAt
                        ),
                        type: seed.evidenceType,
                        source: event.sourceReference,
                        summary: seed.evidenceSummary,
                        createdAt: event.occurredAt
                    )
                }
            let components = scoreComponents(for: events, now: now)
            let status: MemoryStatus = seeds.contains(where: \.userVerified) ? .active : first.1.status
            let userVerified = seeds.contains(where: \.userVerified)

            let memory = MemoryRecord(
                id: MemoryEvent.stableID(
                    kind: first.0.kind,
                    sourceType: first.0.sourceType,
                    sourceObjectID: first.0.id,
                    occurredAt: first.0.occurredAt
                ),
                kind: first.1.kind,
                canonicalKey: first.1.canonicalKey,
                assertion: first.1.assertion,
                createdAt: first.0.occurredAt,
                updatedAt: events.map(\.occurredAt).max() ?? first.0.occurredAt,
                validFrom: first.0.occurredAt,
                confidence: components.weightedScore,
                importance: userVerified ? 0.90 : configuration.defaultImportance,
                status: status,
                sensitivity: sensitivity,
                evidence: evidence,
                relatedTaskID: seeds.compactMap(\.relatedTaskID).first,
                relatedFocusSessionID: seeds.compactMap(\.relatedFocusSessionID).first,
                relatedRewardID: seeds.compactMap(\.relatedRewardID).first,
                userVerified: userVerified
            )

            return MemoryEvidenceAggregationResult(
                memory: memory,
                scoreComponents: components,
                contributingEventIDs: events.map(\.id).sorted { $0.uuidString < $1.uuidString }
            )
        }
        .sorted {
            if $0.memory.confidence != $1.memory.confidence {
                return $0.memory.confidence > $1.memory.confidence
            }
            return $0.memory.canonicalKey < $1.memory.canonicalKey
        }
    }

    private func makeSeed(from event: MemoryEvent) -> CandidateSeed? {
        switch (event.kind, event.payload) {
        case let (.conversationMessage, .conversationMessage(role, textSnippet, characterCount)):
            guard role == ChatRole.user.rawValue, !textSnippet.isEmpty else { return nil }
            return CandidateSeed(
                kind: .conversation,
                canonicalKey: "conversation:\(normalizedKey(textSnippet))",
                assertion: "User discussed: \(textSnippet)",
                status: .candidate,
                userVerified: false,
                relatedTaskID: nil,
                relatedFocusSessionID: nil,
                relatedRewardID: nil,
                evidenceType: .explicitStatement,
                evidenceSummary: "Conversation message snippet (\(characterCount) characters).",
                sensitivity: event.sensitivity
            )

        case let (.taskCreated, .taskSnapshot(title, _, deadline, priority, isCompleted)):
            return taskSeed(
                keyPrefix: "task_created",
                title: title,
                assertion: "User created task '\(title)' with \(priority.label.lowercased()) priority due \(deadline.formatted(date: .abbreviated, time: .omitted)).",
                isCompleted: isCompleted,
                event: event
            )

        case let (.taskUpdated, .taskUpdate(title, changedFields, _, _, isCompleted)):
            guard !changedFields.isEmpty else { return nil }
            return taskSeed(
                keyPrefix: "task_updated",
                title: title,
                assertion: "User updated task '\(title)' fields: \(changedFields.sorted().joined(separator: ", ")).",
                isCompleted: isCompleted,
                event: event
            )

        case let (.taskDeadlineChanged, .taskUpdate(title, _, oldDeadline, newDeadline, isCompleted)):
            let oldValue = oldDeadline.map { $0.formatted(date: .abbreviated, time: .omitted) } ?? "none"
            let newValue = newDeadline.map { $0.formatted(date: .abbreviated, time: .omitted) } ?? "none"
            return taskSeed(
                keyPrefix: "task_deadline_changed",
                title: title,
                assertion: "User changed task '\(title)' deadline from \(oldValue) to \(newValue).",
                isCompleted: isCompleted,
                event: event
            )

        case let (.taskCompleted, .taskSnapshot(title, _, _, priority, _)):
            return CandidateSeed(
                kind: .productivityPattern,
                canonicalKey: "task_completed:\(event.sourceObjectID.uuidString)",
                assertion: "User completed task '\(title)' with \(priority.label.lowercased()) priority.",
                status: .candidate,
                userVerified: false,
                relatedTaskID: event.sourceObjectID,
                relatedFocusSessionID: nil,
                relatedRewardID: nil,
                evidenceType: .taskObservation,
                evidenceSummary: "Task completion event.",
                sensitivity: event.sensitivity
            )

        case let (.focusSessionCompleted, .focusOutcome(taskID, durationSeconds, wasCompleted)):
            guard wasCompleted else { return nil }
            let minutes = max(1, durationSeconds / 60)
            return CandidateSeed(
                kind: .productivityPattern,
                canonicalKey: "focus_completed:\(event.sourceObjectID.uuidString)",
                assertion: "User completed a \(minutes)-minute focus session.",
                status: .candidate,
                userVerified: false,
                relatedTaskID: taskID,
                relatedFocusSessionID: event.sourceObjectID,
                relatedRewardID: nil,
                evidenceType: .focusObservation,
                evidenceSummary: "Completed focus session outcome.",
                sensitivity: event.sensitivity
            )

        case let (.rewardStateChanged, .rewardState(totalCompletedTasks, currentStreak, milestone)):
            return CandidateSeed(
                kind: .sharedMilestone,
                canonicalKey: "reward_state:\(totalCompletedTasks):\(currentStreak)",
                assertion: milestone ?? "User has completed \(totalCompletedTasks) tasks with a \(currentStreak)-day streak.",
                status: .candidate,
                userVerified: false,
                relatedTaskID: nil,
                relatedFocusSessionID: nil,
                relatedRewardID: event.sourceObjectID,
                evidenceType: .rewardObservation,
                evidenceSummary: "Reward state update.",
                sensitivity: event.sensitivity
            )

        case let (.rewardMilestone, .rewardState(totalCompletedTasks, currentStreak, milestone)):
            return CandidateSeed(
                kind: .sharedMilestone,
                canonicalKey: "reward_milestone:\(event.sourceObjectID.uuidString)",
                assertion: milestone ?? "User reached \(totalCompletedTasks) completed tasks.",
                status: .candidate,
                userVerified: false,
                relatedTaskID: nil,
                relatedFocusSessionID: nil,
                relatedRewardID: event.sourceObjectID,
                evidenceType: .rewardObservation,
                evidenceSummary: "Reward milestone with \(currentStreak)-day streak.",
                sensitivity: event.sensitivity
            )

        case let (.memoryProfileConfirmed, .memoryProfile(_, kind, canonicalKey)):
            return CandidateSeed(
                kind: kind,
                canonicalKey: canonicalKey,
                assertion: "User confirmed memory '\(canonicalKey)'.",
                status: .active,
                userVerified: true,
                relatedTaskID: nil,
                relatedFocusSessionID: nil,
                relatedRewardID: nil,
                evidenceType: .userVerification,
                evidenceSummary: "User confirmed memory in Memory Profile.",
                sensitivity: event.sensitivity
            )

        case let (.memoryProfileEdited, .memoryProfile(_, kind, canonicalKey)):
            return CandidateSeed(
                kind: kind,
                canonicalKey: canonicalKey,
                assertion: "User edited memory '\(canonicalKey)'.",
                status: .active,
                userVerified: true,
                relatedTaskID: nil,
                relatedFocusSessionID: nil,
                relatedRewardID: nil,
                evidenceType: .userVerification,
                evidenceSummary: "User edited memory in Memory Profile.",
                sensitivity: event.sensitivity
            )

        default:
            return nil
        }
    }

    private func taskSeed(
        keyPrefix: String,
        title: String,
        assertion: String,
        isCompleted: Bool,
        event: MemoryEvent
    ) -> CandidateSeed {
        CandidateSeed(
            kind: isCompleted ? .productivityPattern : .goal,
            canonicalKey: "\(keyPrefix):\(event.sourceObjectID.uuidString)",
            assertion: assertion,
            status: .candidate,
            userVerified: false,
            relatedTaskID: event.sourceObjectID,
            relatedFocusSessionID: nil,
            relatedRewardID: nil,
            evidenceType: .taskObservation,
            evidenceSummary: "Task lifecycle event for '\(title)'.",
            sensitivity: event.sensitivity
        )
    }

    private func scoreComponents(
        for events: [MemoryEvent],
        now: Date
    ) -> MemoryEvidenceScoreComponents {
        let sourceReliability = events
            .map { configuration.sourceReliability[$0.sourceType] ?? 0.50 }
            .max() ?? 0
        let recurrence = MemoryValidation.clampedUnitInterval(
            Double(events.count) / Double(max(1, configuration.recurrenceSaturationCount))
        )
        let newest = events.map(\.occurredAt).max() ?? now
        let daysOld = max(0, now.timeIntervalSince(newest) / 86_400)
        let recency = pow(0.5, daysOld / max(0.01, configuration.recencyHalfLifeDays))
        let sourceTypes = Set(events.map(\.sourceType))
        let diversity = MemoryValidation.clampedUnitInterval(Double(sourceTypes.count) / 3.0)

        return MemoryEvidenceScoreComponents(
            sourceReliability: sourceReliability * configuration.weights.sourceReliability,
            recurrence: recurrence * configuration.weights.recurrence,
            recency: recency * configuration.weights.recency,
            evidenceDiversity: diversity * configuration.weights.evidenceDiversity
        )
    }

    private func mostSensitive(from seeds: [CandidateSeed]) -> MemorySensitivity {
        seeds.map(\.sensitivity).max { lhs, rhs in
            sensitivityRank(lhs) < sensitivityRank(rhs)
        } ?? .low
    }

    private func sensitivityRank(_ sensitivity: MemorySensitivity) -> Int {
        switch sensitivity {
        case .low: return 0
        case .moderate: return 1
        case .high: return 2
        case .restricted: return 3
        }
    }

    private func normalizedKey(_ text: String) -> String {
        text.lowercased()
            .split(whereSeparator: { !$0.isLetter && !$0.isNumber })
            .prefix(8)
            .joined(separator: "_")
    }

    private func eventOrdering(
        lhs: (MemoryEvent, CandidateSeed),
        rhs: (MemoryEvent, CandidateSeed)
    ) -> Bool {
        if lhs.0.occurredAt != rhs.0.occurredAt {
            return lhs.0.occurredAt < rhs.0.occurredAt
        }
        return lhs.0.id.uuidString < rhs.0.id.uuidString
    }
}
