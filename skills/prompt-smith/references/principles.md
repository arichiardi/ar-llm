# Annotated principles

Why each rule works, and when it backfires. Sources at the bottom.

## Positive framing
Models comply better with an instruction describing the target behaviour than with a prohibition, because a negation still installs the concept ("don't think of an elephant"). Pair a positive instruction with at most one hard prohibition where the failure mode is dangerous (never delete files, never invent citations).

Backfire: with safety-relevant or irreversible actions, explicit "NEVER do X" lines are the norm in shipped prompts precisely because they are cheap insurance. Keep both there.

## Explain the why
An attached reason lets the model generalize the constraint to neighbouring cases instead of obeying it literally in one narrow spot. Reasoned instructions survive paraphrase pressure better.

Cost: tokens. Use reasons for rules that could be over-applied; skip them for obvious ones.

## Style leakage
The prompt is the closest stylistic model in context. A bullet-heavy prompt yields a bullet-heavy answer; a rambling one yields hedged prose. Deliberately write the prompt in the shape you want back.

## Long inputs first, question last
Retrieval quality degrades across the middle of long contexts, and an ask buried above a giant document gets weaker attention. `awesome-copilot`'s skill cites roughly a 30% improvement from this ordering on long-context tasks; treat the magnitude as unverified but the direction as worth having. For chat UIs where the user pastes content after asking, say so in the prompt instead ("the document follows below").

## XML/section tags
Tags give the model addressable structure: it can tell evidence from instruction from example, which matters once a prompt mixes three kinds of material. On trivial prompts they add ceremony and cost adherence — no tags on a haiku request.

Nesting depth beyond two levels confuses smaller models; flatten instead.

## Role assignment
A role narrows the distribution over tone, vocabulary and defaults. It is worth one line, not a paragraph, and only when the persona changes output — "you are a terse senior reviewer" changes it; "you are a helpful assistant" does not.

## Examples
For format, tone, and structure, 2–4 worked examples outperform paragraphs of description, because format is hard to state and easy to imitate. Make them diverse enough that the model does not latch onto one shape. Skip when the task is exploratory and examples would collapse its range.

Two-example minimum if examples contradict any stated rule; contradictions get resolved arbitrarily and usually against the rule.

## Literal scope and imperative verbs
Generalization is not silent. "Apply this to every section", "check all four files". And "Could you suggest improvements?" reliably produces suggestions rather than edits — use "Edit X to Y".

## Grounding pass
Ask for `<quotes>` extraction, then answering strictly from those quotes. This turns an unfaithful-summary problem into an easier retrieval-then-compose problem, and gives you something to audit when an answer looks wrong.

## One reasoning nudge
Depth allocation is responsive to a closing signal. Place it last, alone. Multiple thinking directives scattered through the prompt compete and dilute each other.

## Self-check
Appending "re-read your answer against the criteria above before finishing" catches a meaningful share of errors on code, math and factual claims. Do not expect it to catch everything; expect it to be free.

## Constraints at both ends
Restating the one constraint that matters most at the top and again at the end exploits primacy and recency. Only ever do this once — repeating five rules reads as noise and weakens all of them.

---

Provenance: distilled from the prompt-optimizer, prompt-builder, and prompt-engineer materials in awesome-copilot; the placeholder and conversational-filler bans independently appear in the RooCode enhance-prompt.
