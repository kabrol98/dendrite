import DendriteCore
import Foundation

let newYork = TimeZone(identifier: "America/New_York")!
let tokyo = TimeZone(identifier: "Asia/Tokyo")!
let london = TimeZone(identifier: "Europe/London")!
let kolkata = TimeZone(identifier: "Asia/Kolkata")!

func moment(_ iso: String, in zone: TimeZone = newYork) -> StudyMoment {
    StudyMoment(try! Date(iso, strategy: .iso8601), in: zone)
}

/// Minute `minute` after noon in New York on a December 2026 day.
func noon(_ day: Int, _ minute: Int = 0) -> StudyMoment {
    moment(String(format: "2026-12-%02dT17:%02d:00Z", day, minute))
}

let right = AttemptResponse.answered(optionID: "yes", isCorrect: true, assistance: .none)
let wrong = AttemptResponse.answered(optionID: "no", isCorrect: false, assistance: .none)
let hinted = AttemptResponse.answered(optionID: "yes", isCorrect: true, assistance: .hint)
let afterReveal = AttemptResponse.answered(optionID: "yes", isCorrect: true, assistance: .afterReveal)

func exposure(_ id: String, _ topic: String, _ at: StudyMoment) -> StudyObservation {
    StudyObservation(id: id, topicID: topic, source: .studentLog, occurred: at, body: .exposure)
}

func attempt(
    _ id: String, topic: String = "amino_acids", item: String = "q", card: String? = nil,
    _ response: AttemptResponse, _ at: StudyMoment, confidence: Confidence? = nil, corrects: String? = nil
) -> StudyObservation {
    StudyObservation(
        id: id, topicID: topic, source: .practice, occurred: at,
        body: .attempt(Attempt(
            itemID: item, cardID: card, skill: "recall", format: "choice", response: response,
            confidence: confidence)),
        corrects: corrects)
}

let sampleCurriculum = Curriculum(
    topics: [
        Topic(id: "gene_regulation", aliases: ["gene expression"], sectionTags: ["BB"]),
        Topic(id: "transcription"), Topic(id: "translation"), Topic(id: "amino_acids"),
    ],
    edges: [
        TopicEdge(from: "gene_regulation", predicate: "can_control", to: "transcription"),
        TopicEdge(from: "gene_regulation", predicate: "can_control", to: "translation"),
        TopicEdge(from: "translation", predicate: "uses", to: "amino_acids"),
    ])

let sampleCards = ["f", "r", "x", "y", "z"].map {
    ReviewCard(id: $0, topicID: "amino_acids", direction: $0 == "r" ? .reverse : .forward, skill: "one_letter_code")
}
