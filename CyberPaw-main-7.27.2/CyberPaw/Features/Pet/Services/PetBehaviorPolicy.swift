import Foundation

struct PetPersonalityContext: Equatable {
    var name: String
    var dna: PetDNA
}

struct PetBehaviorPolicy {
    let context: PetPersonalityContext

    func tapResponse() -> String {
        let name = context.name
        if context.dna.playfulness >= 0.7 {
            return "\(name) does a tiny victory wiggle. Ready to make progress together?"
        }
        if context.dna.warmth >= 0.7 {
            return "\(name) is right here with you. One gentle step is enough to begin."
        }
        if context.dna.firmness >= 0.7 {
            return "\(name) is ready. Pick the next task and let’s get moving."
        }
        return "\(name) is listening. What small win should we chase next?"
    }

    func introduction() -> String {
        if context.dna.firmness >= 0.7 {
            return "I’m \(context.name). I’ll keep us honest, focused, and moving—without wasting your attention."
        }
        if context.dna.energy >= 0.7 {
            return "I’m \(context.name)! I’ll bring the energy, celebrate every win, and make study time feel lighter."
        }
        if context.dna.warmth >= 0.7 {
            return "I’m \(context.name). I’ll stay beside you, encourage you gently, and help difficult days feel manageable."
        }
        return "I’m \(context.name), your adaptable productivity companion. We’ll find a rhythm that works for you."
    }

    func completionMessage(taskTitle: String?) -> String {
        let task = taskTitle.map { " on \"\($0)\"" } ?? ""
        if context.dna.playfulness >= 0.7 {
            return "That was brilliant\(task)! \(context.name) is doing a celebratory bounce."
        }
        if context.dna.firmness >= 0.7 {
            return "Completed\(task). Strong execution—let’s protect that momentum."
        }
        return "You did it\(task). \(context.name) noticed the effort, and it matters."
    }

    func generalResponse(prefix: String) -> String {
        if context.dna.firmness >= 0.7 {
            return "\(prefix) Choose one concrete next action and start with ten focused minutes."
        }
        if context.dna.energy >= 0.7 {
            return "\(prefix) Let’s turn the next task into a quick win!"
        }
        return "\(prefix) We can take this one calm, manageable step at a time."
    }
}
