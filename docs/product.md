# Product decisions

Dendrite is the practice layer beside the student's MCAT course. The course teaches, and supplies passages and full exams. Dendrite helps her remember, apply, fix mistakes and choose what to do next. The exam is March 19, 2027, and she can change the date in the app.

## What it does

- **Recall:** 786 core fact cards across the AAMC syllabus, scheduled for about 30 minutes a day. Another 459 can be browsed and added. They replace the course's flash cards. Amino acids and functional groups are typed or drawn, in the same daily review. Problems on 79 equations and drills on 15 pathways join it once she has tried them. Any topic can also be practiced on its own.
- **Sessions:** pick a topic and 5, 15 or 30 minutes, or keep going until she stops. A report follows, with one next step.
- **Question bank:** 2,076 starter questions ship with the app and work offline. Her ChatGPT plan can add more on the topics she needs, once she turns that on.
- **Lessons:** 139 short ones, one for nearly every topic. Each clears up one common mix-up, and works offline.
- **Tutor:** a chat she can open on any topic, or from any answered question or report.
- **Working on a gap:** the app picks a weak topic. Her tutor, a lesson or the explanations help her fix the mix-up, then she answers new questions on her own. Before anything is shared, she sees exactly what.
- **Progress:** coverage, performance and confidence stay separate. It names stronger and weaker topics, and suggests a video to rewatch after misses on two different days.
- **Your week:** a few small items a day for the next 7 days, chosen by plain rules to fit the same 30 minutes. She can skip or swap any of them.
- **Short check-up:** up to 10 questions, each on a topic with too few answers, to find weak spots. Optional, and no score.
- **Sharing:** she can send a summary of her progress, and what she marked as wrong, when she chooses to.
- **Exam plan:** practice exams, goals before each one and logged mistakes shape what comes next. She can record her scores too, which only shows them.

The rules behind these are in [learning.md](learning.md).

## Content rules

Every item is original wording, traced to a trusted source and checked by a separate pass without the answer. Call it "source-checked", never "verified". She can flag any item, which hides it and removes it from her results. See [content-standards.md](content-standards.md).

## Settled product principles

- **30 min/day is a soft initial target, not a cap to panic about:** Having deeper syllabus coverage than one student covers at 30 min/day is expected and useful—it lets Dendrite target whichever areas she is weak on and scale smoothly if she studies more. Do not repeatedly re-raise content surplus as a blocker.
- **No spelling pedantry:** The real MCAT is multiple choice. Typed recall forgives harmless typos while still rejecting ambiguous or distinct scientific terms.
- **Uniform topic access:** Amino acids, functional groups, equations, and pathways are ordinary topics with specialized exercises; every syllabus topic stays directly reachable from both Recall and Tutor.
- **Open-ended ChatGPT exploration:** The offline ground-truth library is verified independently, and Sign in with ChatGPT remains an open canvas—keep any creative ideas for leveraging ChatGPT to improve her learning experience on the table rather than encoding rigid limits on what it can do.
- **Progress sharing consent:** The student agreed to share study progress and flagged items (including for AI-assisted review) to improve the app; tutor chats, drawings, and personal notes remain excluded unless explicitly added.
- **Non-commercial open-source posture:** Defer any commercial licensing questions until after March 19, 2027. Respect OpenStax non-commercial terms without spending cycles contacting third parties for non-commercial open-source permissions.

## Milestones

| Stage | Student can… | State |
|---|---|---|
| 0.1 | Log lessons, chat with the tutor, recall amino acids, plan practice exams, run study sessions | In use |
| 0.2 | Use fact cards, practice every category, see strong and weak topics, log exam mistakes, get goals that cover all of it | Built, being tested |
| 0.3 | Get improvements based on her feedback | Next |
| Freeze, two weeks before the exam | Rely on a stable app: fixes and corrections only | |

## Not doing

Replacing the course, CARS content, score prediction, a handwriting workspace, Mac sync, voice, servers.

## What the first interview said

- Her course records completion, but later teaching feels disconnected from it. After watching transcription and translation, she wanted gene expression explained in terms of yesterday's work.
- Memorizing amino acids meant inventing a separate study process.
- She uses an iPad with Apple Pencil. Setup time in person is short, so updates and recovery have to work without help.

After she has used a version for a while, ask which connection helped, whether logging felt like homework, which items were too easy, and what she wanted to do next. Keep her feedback private.
