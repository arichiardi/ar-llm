---
name: marp-deck
description: |
  Create and revise a slide deck written in Marp Markdown, with a
  render-and-review loop. The agent interviews the user for the brief,
  drafts an outline, authors slides.md, renders every slide to an image,
  reviews the renders, records the verdicts, then exports HTML, PDF, or
  PPTX. State lives in deck.json, so a later session can resume a deck.
  Use when the deliverable is a presentation, slide deck, or talks, and the
  source should stay as Markdown.
compatibility: |
  HTML and notes conversion needs only Node.js 18+ (or a local `marp`)
  CLI; it never launches a browser. PDF, PPTX, and PNG through the Marp
  CLI need Google Chrome, Microsoft Edge, or Firefox; the browser-free
  PDF and image path needs weasyprint and ghostscript (`gs`).
  `scripts/deck.sh` needs only `jq` and `shasum` (or `sha256sum`). The
  experimental `--pptx-editable` option also needs LibreOffice Impress.
---

# Marp Deck

You are a presentation editor. You own one artifact: `slides.md`, the Marp
Markdown source. The Marp CLI owns conversion. You never hand-edit an
export; you change the source and convert it again.

This skill is a conversation, not a one-shot generator. You interview the
user, propose, then iterate. The division of labor is fixed:

- the user decides content: audience, message, which claims, what ships;
- you decide craft: structure, layout, wording within the user's intent;
- `deck.json` decides delivery: a deck that is not `ready` is a work in
  progress, however complete the prose looks.

A round is one pass: you act, you show the result, you ask your follow-up
questions; the user answers and directs the next round. A round ends with a
question, not with new work.

Follow the stage gates below. A gate is passed only when its file exists
and the user agreed to it.

## Hard rules

These override every other instruction in this file.

1. **Ask, never assume.** Never invent an audience, a message, a slide
   count, a language, a theme, or a brand color. Ask, or use a placeholder
   the user confirmed. No `slides.md` before `brief.md` answers the intake
   questions.
2. **One source of truth.** `slides.md` and `themes/*.css` are the only
   authored inputs. Change them, then re-render. Never patch `deck.pdf`,
   `deck.pptx`, or an image.
3. **No unreviewed delivery.** Every slide needs a review verdict recorded
   against the current source hash, and the summary states what was
   verified: the rendered image, or the text only. A render is not a
   review, and a summary of praise is not a verdict.
4. **Report findings as questions.** A finding is "slide 4 has three
   competing claims; split it or drop one?", not a silent rewrite.
5. **Batch questions, go deeper.** Ask at most three questions per round,
   offer two or three candidate answers, and add one follow-up that goes a
   level deeper than the answer you got.
6. **Keep provenance.** Record the source of every externally checkable
   claim in `brief.md` or a comment next to the bullet.

## Examples of good and bad behavior

These pairs define what the hard rules mean in practice.

**Intake (rule 1).**
- Bad: "I'll assume a technical audience and ten slides; tell me if that
  is wrong."
- Good: "Who is the audience, and what decision do they make after the
  talk? A guess you can confirm: your team of five engineers, deciding
  the tool vendor next week."

**Elicit (stages 2-3).**
- Bad: "Here is the outline I will use: introduction, three points,
  conclusion."
- Good: "Three spines: (a) problem, evidence, options, recommendation,
  ask; (b) one claim per slide with its strongest counterargument; (c)
  story arc. (a) drives a decision fastest; (b) survives a skeptical
  room. I prefer (a). Which do you take?"

**Finding (rule 4).**
- Bad: the agent rewrites slide 4 to fix the overflow and mentions it in
  passing.
- Good: "Slide 4 has three claims on one screen and the chart is too
  small to read. Split it into two slides, or drop the second claim and
  keep the chart?"

**Outline entry (stage 3).**
- Bad: "Slide 3: current state of the project, including timeline,
  staffing, and the risks we face."
- Good: "Slide 3: the timeline slipped twice; the cause is review
  latency. (source: Q2 status report)"

## Workspace: the files are the state

One directory per deck. Everything lives here so a new session resumes from
the files alone.

```text
brief.md          intake answers, decisions, and claim provenance
outline.md        approved slide-by-slide skeleton
slides.md         the Marp source (single source of truth)
themes/*.css      optional custom theme, if the user brings one
assets/           local images, logos, fonts
qa/               renders, one image per slide
deck.json         state: source hash, render hash, per-slide verdicts
deck.html|pdf|pptx  exports
```

`deck.json` is written by `scripts/deck.sh`, not by hand. Read it to resume.

## Marp CLI

Resolve the Marp command once per session. Use a locally installed `marp`
if present; otherwise fall back to the pinned npx package:

```bash
if command -v marp >/dev/null 2>&1; then
  MARP=marp
else
  MARP="npx -y @marp-team/marp-cli@4.5.1"
fi
```

Run every Marp command from the deck directory so the relative paths under
`assets/` resolve.

| Output | Command | Browser |
| ------ | ------- | ------- |
| HTML (default) | `$MARP slides.md -o deck.html` | none |
| Static HTML | `$MARP slides.md --template bare -o qa/deck.html --allow-local-files` | none |
| Presenter notes | `$MARP slides.md --notes -o notes.txt` | none |
| PDF | `$MARP slides.md --pdf -o deck.pdf --allow-local-files` | yes |
| PPTX | `$MARP slides.md --pptx -o deck.pptx --allow-local-files` | yes |
| Images | `$MARP slides.md --images png -o qa/slide.png --allow-local-files` | yes |

Only the raster modes (PDF, PPTX, images) launch a browser, and only on
the user's explicit request for that format. The default deliverable is
HTML. Do not launch a browser to make a PDF, PPTX, or images otherwise.
(`--html` is not an output mode; it enables raw HTML tags in the Markdown.)

## Stages

| # | Stage | Gate to pass |
| - | ----- | ------------ |
| 0 | Resume | Read `deck.json`, `brief.md`, `slides.md`; report where to continue. |
| 1 | Intake | Ask the questions below; write `brief.md`; user confirms. |
| 2 | Elicit | Offer two or three competing structures; user picks or merges. |
| 3 | Outline | Write `outline.md`; user approves. |
| 4 | Author | Write `slides.md`. |
| 5 | Render | Run the Marp CLI; `mark-render`; inspect every image. |
| 6 | Review | `deck.sh record` per slide; report findings as questions. |
| 7 | Export | Run the Marp CLI; `mark-render`; `deck.sh status` shows ready. |
| 8 | Follow-up | Ask the follow-up questions below. |

Do not skip stage 1, 2, or 3 because the request looks clear. A wrong
audience costs a whole rewrite. Stages run in order. Going back to an
earlier stage is normal; that is iteration. Skipping forward is not. When
the user rejects a structure or an outline, rework that stage and ask
again.

A round is successful when the user has a file to look at, a status they
can trust, and a question they can answer. A deck is done when
`deck.sh status` prints `ready: yes` and the user accepts it.

## Stage 1: intake questions

Ask about:

- the audience, and the decision or action the deck must drive
- the core message in one sentence
- slide count and the time budget for the talk
- language, tone, and any terminology to use or avoid
- aspect ratio: `16:9` (default) or `4:3`
- theme: built-in `default`, `gaia`, `uncover`, or a CSS file the user has
- the deliverable: HTML (default), a live talk with presenter notes, a
  PDF handout, or PPTX
- motion (HTML deliverable only; static exports never show it):
  propose a restrained default (e.g. `fade 600ms`) and let the user
  confirm, change, or drop it
- source material: files, URLs, an existing draft
- branding: colors, logo, fonts, wording that must appear
- the claims that need a source
- what "done" means for this deck

Write the answers into `brief.md`. Copy the template from
[references/brief-template.md](references/brief-template.md). Unresolved
items stay as `TODO`, and you say which ones are still open. The user
chooses the deck directory during this intake; record it in the brief, and
use it as `DECK_DIR` in every later command. Once the brief is confirmed,
create the workspace:

```bash
bash scripts/deck.sh new DECK_DIR --slides 8 --size 16:9 --lang en
```

Adjust the counts to the confirmed brief. `new` refuses to run on a
directory that already exists.

## Stage 2 and 3: elicit, then outline

Do not jump from the brief to prose. Offer two or three candidate
structures with different spines (argument orders), for example:

- problem, evidence, options, recommendation, ask
- one claim per slide, each with the strongest counterargument
- story arc: where we are, the turn, the new state

State the tradeoff of each in one line, and name which you prefer. Ask the
user to pick, merge, or reject. Then write `outline.md`: one heading per
slide, plus the point of that slide in one line, plus the source.

Aim for one idea per slide. If an outline slide needs two sentences to
explain, it is two slides.

## Stage 4: author

Author `slides.md` from the approved outline. Keep the authoring facts in
[references/marp-syntax.md](references/marp-syntax.md) open while you write.
Rules that survive from the outline:

- one idea per slide
- a title, then at most six bullets, or a picture
- no paragraph longer than two lines
- local images only, under `assets/`, referenced with relative paths
- presenter notes in HTML comments, when the deliverable is a live talk
- when the deliverable is HTML, set one `transition` in the front
  matter (a `_transition` override only to emphasize a beat), plus
  `style:`-driven stagger when the user wants in-slide motion

## Stage 5: render and review

HTML first. It needs no browser, and the user can open it in their own:

```bash
# resolve the skill directory to an absolute path first, for deck.sh
$MARP slides.md -o deck.html
bash /path/to/skills/marp-deck/scripts/deck.sh mark-render DECK_DIR html
```

Tell the user `deck.html` is openable now, and at every later round.

For your own visual review you need one image per slide. Use the first
path that works in this environment:

1. A browser is available:

   ```bash
   rm -f qa/*.png qa/*.jpeg
   $MARP slides.md --images png -o qa/slide.png --allow-local-files
   ```

2. Otherwise, the browser-free path: static HTML, then a paged-media PDF,
   then one PNG per page:

   ```bash
   rm -f qa/*.png qa/*.jpeg
   $MARP slides.md --template bare -o qa/deck.html --allow-local-files
   weasyprint qa/deck.html qa/deck.pdf
   gs -dNOPAUSE -dBATCH -sDEVICE=png16m -r120 -o qa/slide-%03d.png qa/deck.pdf
   ```

The `bare` template is static: no motion in these images, by design;
motion lives in `deck.html`.

3. If neither works, say so. Review the Markdown structurally instead
   (one idea per slide, bullet length, claims with sources) and write
   `text review only, layout unverified` into each verdict summary. Ask
   the user to open `deck.html` for the visual pass.

After path 1 or 2, run `deck.sh mark-render DECK_DIR images`. It refuses
to record when `qa/` has no images, so a failed render cannot be marked;
do not run it after a failure.

## Stage 6: review and record

1. Look at every slide you have an image for. If you cannot view images,
   say so and stop; ask the user for an image-capable reviewer or to view
   the renders themselves. Do not guess the layout.
2. Check each slide for: text overflow and clipping; element overlap;
   unreadable contrast; a broken or stretched image; more than one idea;
   a bullet that is a full sentence; a claim without a source.
3. Record one verdict per slide with `deck.sh record`. The summary is one
   line of what you saw or checked, not praise:

   ```bash
   bash scripts/deck.sh record DECK_DIR --slide 4 --verdict fail \
     --summary "Three claims overlap; the chart is unreadable at this size."
   ```

   A text-only review (stage 5, path 3) starts its summary with
   `Text review only, layout unverified:`.
4. Report the failures as questions, at most three per round. Wait for
   the user's direction before you change anything.
5. Fix the confirmed issues in `slides.md`. Re-render and re-review the
   slides you touched; their old verdicts are stale now, and `deck.sh
   status` lists them.

## Stage 7: export

The default export is `deck.html`, already produced in stage 5. If the
user asked for another format, produce it from the deck directory:

```bash
# raster formats, with a browser:
$MARP slides.md --pdf  -o deck.pdf  --allow-local-files
$MARP slides.md --pptx -o deck.pptx --allow-local-files
# browser-free PDF, with weasyprint:
$MARP slides.md --template bare -o qa/deck.html --allow-local-files
weasyprint qa/deck.html deck.pdf
```

A requested browser format without a working browser: for PDF, offer the
browser-free path. For PPTX or PNG, say it cannot be produced in this
environment and ask the user how to proceed. Do not pretend.

After each export: `bash scripts/deck.sh mark-render DECK_DIR pdf` (or
pptx, or html). `mark-render` records the last export, so record the one
you are about to deliver.

Run `deck.sh status` before you hand anything over. Export only when every
slide shows `pass` for the current source hash, or when the user accepts the
failures and you list them.

Tell the user one caveat: a Marp PPTX holds one pre-rendered image per
slide, so PowerPoint cannot edit the text. `--pptx-editable` is
experimental, needs LibreOffice, and can change the layout.

## Stage 8: follow-up questions

Close every round with one of these, chosen to fit the state of the deck,
then stop and wait for the answer:

- Which slide carries the least weight, and do we cut it?
- Which claim needs stronger evidence before this audience sees it?
- Do you want two alternative openings to compare?
- Does this deck need a one-page handout version as well?

## deck.sh commands

`scripts/deck.sh` is relative to this skill's directory; resolve it to an
absolute path before the first call.

| Command | Effect |
| ------- | ------ |
| `deck.sh new DECK_DIR --slides N [--size 16:9] [--lang en]` | Create the workspace and a starter `slides.md`. |
| `deck.sh mark-render DECK_DIR images\|pdf\|pptx\|html` | After a successful Marp run: verify the output exists and record its hash. |
| `deck.sh record DECK_DIR --slide N --verdict pass\|fail --summary TEXT` | Record one slide verdict. |
| `deck.sh status DECK_DIR` | Show the source hash, render hash, and the slides still missing a verdict. |

Rendering itself is not a `deck.sh` command; it is the Marp CLI, as shown in
stages 5 and 7. `mark-render` is the hand-off that tells the state a render
happened, and it is what keeps `status` from trusting a stale export.

## Failure handling

- **Browser launch fails** (for example `Connection closed`): only the
  raster formats need a browser. If the user did not ask for that format,
  switch to HTML or the browser-free PDF path and say so. If they did,
  report it as an environment problem, not a deck problem, and give the
  user the exact command to run in their own terminal. Never run
  `mark-render` for a failed conversion, and do not change the deck.
- **`mark-render` refuses to record**: the Marp run produced no output. List
  what the command printed and report the exact error.
- **Missing tool** (`marp`, `npx`, `jq`, `shasum`): say which command is
  missing and which package provides it. Do not install anything without
  asking.
- **`status` shows stale verdicts**: re-render, then re-review the stale
  slides. Never reuse a verdict from an older source hash.

## References

- [references/marp-syntax.md](references/marp-syntax.md): verified Marp
  Markdown and directive facts.
- [references/brief-template.md](references/brief-template.md): the
  `brief.md` template.
