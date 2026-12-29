# Before / after

## 1. Vague brief, chat surface, nothing supplied by the user (Case B)

**Before**
> summarize this meeting for me

**After**
```
Summarize the team meeting I will paste in my next message.

Audience: two engineers who were absent and one manager who only reads the first screen.

Produce, in this order:
1. Decision(s) reached, one line each. State "no decision" where none was made rather than implying one.
2. Action items as `owner — task — date`, using only names and dates actually spoken.
3. Open questions raised and left unanswered.
4. Anything that contradicts what was said earlier in the meeting.

Quote exact wording whenever a commitment or date is reported, so I can trust it without replaying the recording. If the transcript is unclear or cut off, say what is missing instead of reconstructing it. Transcription artifacts in the text are expected; do not comment on them.

Think through the transcript carefully before answering.
```
What changed: an audience with consequences, an ordered output shape, honest-absence rules, verbatim grounding on the risky part, tolerance for messy input, one closing depth nudge. No brackets to fill — the follow-up turn supplies the content.

## 2. Draft containing a placeholder (Rule 1 violation)

**Before**
> You are a senior editor. Rewrite [TEXT] in a [TONE] voice, keep it under [N] words.

**After**
```
You are a senior copy editor. Rewrite the piece I paste next so it reads as confident plain English: short sentences, active voice, no adverbs hedging the claim.

Keep it under 180 words and preserve every factual detail exactly as written — numbers, names, dates, product terms. Where a sentence can be cut without losing information, cut it.

Return only the rewritten text. No explanation, no title, no quotation marks.

Ask me for the text before you rewrite anything.
```
Placeholders became either a concrete value or a mechanism for obtaining it. Where the original needed three fills, this needs one follow-up paste.

## 3. Same task, API surface, self-hosted model (system/user split)

`system`:
```
You rewrite dictated notes into clean task entries. Reply with plain text lines only, no markdown, no preamble, no commentary. One line per task, starting with a verb. Preserve numbers, times and proper nouns exactly as spoken. If a line cannot be resolved into a task, output it unchanged prefixed with "? ".
```
`user`: `uh so tomorrow needs to pick up miguel at four thirty then call the accountant back about the invoice they sent monday I think it was tuesday actually`

Why split: the system half is stateless and identical across calls, so it stays prefix-cache friendly, and a small model holds a short rule list better when the rules are not competing with payload. Note the flat constraint set and the single output example implied by the format line — see local-models.md.

## 4. Long-document Q&A (grounding + ordering)

Arrangement, not a finished deliverable — the requester pastes their real policy above the instruction:

```
<context>
<document>
EXPENSE POLICY v4
Section 6 Reimbursement eligibility. Contractor on-site work is reimbursable when the
statement of work names the site and the month. Invoices submitted after the close of the
following month are not reimbursable without written pre-approval from the engagement lead.
</document>
</context>

Read the policy document above. First extract into <quotes> every passage relevant to whether
a contractor's invoice for on-site work in November is reimbursable, quoting verbatim and naming
the section for each. Then answer using only those quotes. If the quotes do not settle it, answer
"the policy does not address this" and name the closest relevant passage. Do not infer a rule the
text does not state.
```

Ordering: long material on top, the ask beneath it. Two-stage extract-then-answer produces something
auditable when a conclusion looks wrong.
