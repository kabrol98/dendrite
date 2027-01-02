/// Separates what the regulator does from what the small molecule does.
/// Content status: pending human review. Sources are in docs/operons-review.md.
public enum OperonLesson {
    public static let introduction = "An operon is a group of bacterial genes transcribed together. To name how one is controlled, answer two questions separately."
    public static let regulatorQuestion = "1. What does the regulator do on the DNA? A repressor blocks transcription: negative control. An activator helps it: positive control."
    public static let moleculeQuestion = "2. What does the small molecule do to transcription? If it turns transcription on, the operon is inducible. If it turns it off, the operon is repressible."
    public static let summary = "The regulator tells you negative or positive. The small molecule’s effect on transcription tells you inducible or repressible. Neither answer decides the other, so a repressor does not make an operon repressible."

    public static let steps = [
        classify(
            "lac", key: "negative_inducible",
            scenario: "The lac repressor sits on the operator and blocks transcription. When lactose is present, the cell turns some of it into allolactose. Allolactose binds the repressor, the repressor lets go of the operator, and transcription can start.\n\nThe lac operon also has an activator, CAP–cAMP. Leave that aside.",
            prompt: "How does this repressor control the operon?",
            hint: "Take one question at a time. What does the regulator do while it is on the DNA? Then, once allolactose arrives, is there more transcription or less?",
            negativeInducible: "Yes. The regulator is a repressor, so control is negative. Allolactose turns transcription on, so the operon is inducible. This is also called negative induction. CAP–cAMP adds positive control, so the lac operon as a whole has both.",
            negativeRepressible: "Not quite. Negative is right, because the regulator is a repressor. But “repressible” describes the small molecule’s effect, not the regulator. Allolactose stops the repressor from working. What does that do to transcription?",
            positiveInducible: "Not quite. Inducible is right, because allolactose turns transcription on. But genes turning on does not make control positive. That depends on the regulator, and this one blocks transcription while it is on the DNA.",
            positiveRepressible: "Not quite. Both parts are reversed. The regulator blocks transcription, and allolactose turns transcription on by removing that block."),
        classify(
            "trp", key: "negative_repressible",
            scenario: "The trp operon’s genes encode enzymes that make tryptophan. On its own, the trp repressor does not hold on to the operator, so the genes are transcribed. When tryptophan builds up, it binds the repressor. Together they bind the operator and block transcription.\n\nThe trp operon also has a second control, attenuation. Leave that aside.",
            prompt: "How does this repressor control the operon?",
            hint: "Compare transcription before and after tryptophan builds up. That answers the small molecule question. The regulator question is separate.",
            negativeInducible: "Not quite. Negative is right, because the regulator is a repressor. But a small molecule does not always disable a repressor. This repressor works only with tryptophan bound. What does that do to transcription?",
            negativeRepressible: "Yes. The regulator is a repressor, so control is negative. Tryptophan turns transcription off, so the operon is repressible. The lac operon has the same kind of regulator, but its small molecule has the opposite effect.",
            positiveInducible: "Not quite. Both parts are reversed. The regulator blocks transcription, and it does so only with tryptophan bound, so tryptophan turns the genes off.",
            positiveRepressible: "Not quite. Repressible is right, because tryptophan turns transcription off. But genes that start out on do not make control positive. That depends on the regulator, and this one blocks transcription while it is on the DNA."),
        classify(
            "mal", key: "positive_inducible",
            scenario: "MalT regulates several E. coli operons for using the sugar maltose. When the small sugar maltotriose binds MalT, MalT can bind DNA near the promoter and help RNA polymerase start transcription. Without maltotriose, MalT does not bind there, and there is little transcription.",
            prompt: "How does MalT control these operons?",
            hint: "What does MalT do to transcription while it is on the DNA: block it or help it? Then, what changes when maltotriose arrives?",
            negativeInducible: "Not quite. Inducible is right, because maltotriose turns transcription on. But an inducible operon does not have to have a repressor. Nothing is being unblocked here: MalT helps transcription while it is on the DNA.",
            negativeRepressible: "Not quite. Both parts are reversed. MalT helps transcription while it is on the DNA, and maltotriose lets it get there, so transcription goes up.",
            positiveInducible: "Yes. MalT is an activator, so control is positive. Maltotriose turns transcription on, so the operons are inducible. MalT and the lac repressor do opposite jobs, yet both take part in inducible systems. The two questions are independent.",
            positiveRepressible: "Not quite. Positive is right, because MalT helps transcription. But genes that start out off are not therefore repressible. Ask what maltotriose does: it lets MalT work. What does that do to transcription?"),
        classify(
            "activator_release", skill: "transfer", key: "positive_repressible",
            scenario: "This operon is invented. Its genes encode enzymes that make compound Z. Protein A sits on the DNA near the promoter and helps RNA polymerase start transcription. When Z builds up, it binds protein A, protein A falls off the DNA, and transcription nearly stops.",
            prompt: "How does protein A control this operon?",
            hint: "Protein A leaves the DNA, but that alone does not tell you what kind of regulator it is. What was it doing while it was there?",
            negativeInducible: "Not quite. Both parts are reversed. The regulator leaves the DNA, as the lac repressor does. But this one was helping transcription, so losing it turns the genes off.",
            negativeRepressible: "Not quite. Repressible is right, because Z turns transcription off. But protein A is not a repressor. Transcription stops because protein A’s help is lost, not because something blocks it.",
            positiveInducible: "Not quite. Positive is right, because protein A helps transcription. But an activator does not make an operon inducible. That depends on what Z does to transcription.",
            positiveRepressible: "Yes. Protein A is an activator, so control is positive. Z turns transcription off, so the operon is repressible. You have now seen all four combinations."),
        mutant(
            "inducer_blind", key: "never", molecule: "S",
            scenario: "This operon is also invented. Its only regulator, protein R, binds the operator and blocks transcription. In normal cells, compound S binds R and makes it let go, so the genes turn on.\n\nA mutation changes R so that it can no longer bind S. It still binds the operator normally.",
            prompt: "When are the genes actively transcribed in the mutant?",
            hint: "Follow R. Is it on the operator without S? When S arrives, can anything make R let go?",
            whenPresent: "Not quite. That describes normal cells. It depends on S binding R, and the mutant R cannot bind S.",
            never: "Yes. R holds the operator and never gets the signal to let go, so the genes stay off even when S is plentiful. A normally inducible operon can no longer be induced.",
            whenAbsent: "Not quite. Without S, R is on the operator and blocks transcription, just as in normal cells. Then ask what S can do if it cannot bind R.",
            always: "Not quite. The genes would always be on if R could not bind the operator. This mutation is different: R still binds the operator but no longer responds to S."),
        mutant(
            "corepressor_blind", key: "always", molecule: "V",
            scenario: "In a third invented operon, the genes encode enzymes that make vitamin V. The only regulator, protein Q, is a repressor that can bind the operator only when V is bound to it. Whenever Q is off the operator, the genes are transcribed.\n\nA mutation changes Q so that it can no longer bind V.",
            prompt: "When are the genes actively transcribed in the mutant?",
            hint: "Follow Q. What does it need before it can bind the operator? Can the mutant ever get it?",
            whenPresent: "Not quite. V does not turn these genes on, even in normal cells: it helps Q block them. The mutant Q cannot bind V at all, so V makes no difference.",
            never: "Not quite. That was the last operon, where the small molecule made the repressor let go. Here Q needs V before it can bind the operator. Can the mutant Q ever block the genes?",
            whenAbsent: "Not quite. That describes normal cells, where Q blocks the genes once V builds up. The mutant Q cannot bind V, so a high level of V changes nothing.",
            always: "Yes. Without V bound, Q cannot bind the operator, so nothing blocks the genes even when V is plentiful. In the last operon, the same kind of mutation kept the genes off. The difference is whether the small molecule stops the repressor or helps it."),
    ]

    private static func classify(
        _ id: String, skill: String = "mechanism", key: String, scenario: String, prompt: String, hint: String,
        negativeInducible: String, negativeRepressible: String, positiveInducible: String, positiveRepressible: String
    ) -> LessonStep {
        LessonStep("lesson.operons." + id, skill: skill, key: key, scenario: scenario, prompt: prompt, options: [
            ("positive_inducible", "Positive control, inducible", positiveInducible),
            ("negative_repressible", "Negative control, repressible", negativeRepressible),
            ("negative_inducible", "Negative control, inducible", negativeInducible),
            ("positive_repressible", "Positive control, repressible", positiveRepressible),
        ], hint: hint)
    }

    private static func mutant(
        _ id: String, key: String, molecule: String, scenario: String, prompt: String, hint: String,
        whenPresent: String, never: String, whenAbsent: String, always: String
    ) -> LessonStep {
        LessonStep("lesson.operons." + id, skill: "transfer", key: key, scenario: scenario, prompt: prompt, options: [
            ("when_present", "Only when \(molecule) is present", whenPresent),
            ("never", "Never, with or without \(molecule)", never),
            ("when_absent", "Only when \(molecule) is absent", whenAbsent),
            ("always", "Always, with or without \(molecule)", always),
        ], hint: hint)
    }
}
