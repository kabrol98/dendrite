import DendriteAppCore
import DendriteCore
import Foundation

extension StarterBank {
    /// Two sums that nobody could mistake for study material, on the first two ideas. Only in the tests, so they never ship.
    static func demoMistakes(_ ideas: [StudyIdea]) throws -> [WorkedMistake] {
        let sums: [[String: Any]] = [
            ["name": "add_first", "problem": "Demo: what is 2 + 3 × 4?", "wrong_step": 2,
             "steps": ["The sum has a plus and a times.", "Going from the left, 2 + 3 = 5.", "Then 5 × 4 = 20."],
             "why": "Multiplying comes before adding, so 3 × 4 has to be worked out first.", "fixed_steps": ["The sum has a plus and a times.", "Multiply first: 3 × 4 = 12.", "Then 2 + 12 = 14."],
             "question": ["prompt": "Demo: what is 1 + 5 × 2?", "options": ["12", "11", "10", "8"], "key": 1, "explanation": "5 × 2 = 10, and 1 + 10 = 11. This is a made-up question for testing the app."]],
            ["name": "carry", "problem": "Demo: what is 17 + 25?", "wrong_step": 3,
             "steps": ["Add the ones: 7 + 5 = 12.", "Write 2 and carry 1.", "Add the tens: 1 + 2 = 3.", "So the answer is 32."],
             "why": "The 1 that was carried is a ten too, so the tens are 1 + 2 + 1.", "fixed_steps": ["Add the ones: 7 + 5 = 12.", "Write 2 and carry 1.", "Add the tens: 1 + 2 + 1 = 4.", "So the answer is 42."],
             "question": ["prompt": "Demo: what is 38 + 14?", "options": ["42", "412", "52", "54"], "key": 2, "explanation": "8 + 4 = 12, and 3 + 1 + 1 = 5 tens. This is a made-up question for testing the app."]],
        ]
        let files = try zip(sums, ideas).map { sum, idea in
            var record = sum.filter { $0.key != "name" }
            (record["id"], record["topic"], record["idea"]) = ("wm.\(idea.topicID).\(sum["name"] as? String ?? "")", idea.topicID, idea.id)
            record["sources"] = [["url": "https://openstax.org/books/made-up/pages/1-sums", "claim": "Made up."]]
            return try JSONSerialization.data(withJSONObject: [record])
        }
        return try WorkedMistakes(syllabus: .bundled(), ideas: ideas, files: files).all
    }
}
