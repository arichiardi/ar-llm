# Adjustments for self-hosted / small models

Applies when the target is a GGUF or open-weight model under roughly 20B parameters served through llama.cpp / llama-swap / VLLM, as opposed to a frontier API. Heuristics: verify on your own models, keep what survives.

## Fewer, flatter constraints
Small instruction-followers juggle maybe three simultaneous behavioural demands before drops start. Collapse "no preamble, no postamble, no bullets, no headings, be concise" into one sentence about the shape you want. Cut anything you would not notice missing.

## Constraints at both ends
Repeat the single critical rule verbatim as the final line. Weak models lose mid-context instructions far more often than strong ones.

## Shorter beats cleverer
Every added clause competes for attention. Aim under ~400 words unless the task genuinely needs more. If the prompt grows past that, the task probably wants splitting into two calls.

## Show the schema, don't describe it
One concrete example of the expected output beats a paragraph of format specification — and small models default to markdown fences and headers otherwise. State "reply with plain text lines, nothing else" plus an example line.

## Structure matters more than prose style
Numbered sections or simple tags outperform flowing narrative, but limit nesting to one level and avoid deep indentation; hierarchical markup is a common failure surface locally.

## Split system vs user message deliberately
Persona, standing rules and voice in `system`; the variable payload in `user`. Two reasons: it stabilizes the prefix for KV-cache reuse across calls, and chat templates that re-render the system block each turn make drift less likely than burying rules in a long user turn.

## Sampling notes
Adherence failures look like temperature failures and vice versa. Set low temperature for extraction/classification/format-bound outputs; leave higher temperature for creative drafts. Judge a rewrite by consistency across ~5 runs, never one.

## When the model ignores the prompt entirely
Order to check: (1) chat template mismatch — the model expects its own system format; (2) prompt longer than the effective context window you allocated (`-c` / `-ngl` interplay); (3) tool-schema bloat crowding the instruction. Rewording is usually the fourth cause, not the first.

## Testing loop
Before adopting a rewrite: run old vs new prompt against 3 real cases, same seed/temperature, compare. Cheaper than trusting any doctrine, including this file.
