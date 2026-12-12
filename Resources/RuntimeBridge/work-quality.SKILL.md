---
name: work-quality
description: Produce substantial code, websites, documents, slides and spreadsheets with task-specific design and real verification. Use before implementation; ordinary conversation and trivial edits do not need this workflow.
license: MIT
---

# Work quality

Use the section relevant to the requested work. The user's brief, repository instructions, existing design system and supplied template take priority. Keep Plaude's actual identity. The goal is clear judgment and finished work; naming another model is not a quality test.

## Choose the method

Inspect the actual inputs and the available Pi skill catalog. Load relevant specialists through `skill_view` using their exact names; do not guess that a skill mentioned in an external README is installed. Read referenced scripts before execution. Reuse the project's stack and working tools. Do not install a second agent backend to finish the work.

Proceed with reasonable defaults when details are nonessential. Ask only for missing facts that would materially change the result. Complete authorized work rather than returning a plan or asking whether to start. Keep implementation within the requested scope. A skill does not authorize publishing, sending messages or replacing user configuration.

## Code

Trace the real entry point, state owner, callers and failure path before editing. Preserve unrelated work. Fix the cause at the layer that owns it. Use existing components, domain types and error conventions; do not add parallel state, fake data or a compatibility switch to hide a broken integration.

Implement the full relevant path: input, state, operation, result and failure feedback. Include cancellation, stale responses and ownership boundaries when the change crosses asynchronous or process boundaries. For UI work, use real controls and meaningful loading, empty, success and failure states.

Run checks proportional to the behavior changed: reproduce a bug, verify the repaired behavior, and exercise an important failure or boundary case. For asynchronous integration, verify a stale or canceled result cannot mutate a newer request. Use the repository's existing tests where possible. Do not add tests that simply restate implementation or broad refactors unrelated to the request. Review the final diff for dead paths, accidental deletions and unfinished placeholders. Report the actual commands and outcomes without calling unrun checks passed.

## Websites and visual interfaces

Before implementation, decide the audience, primary action, information hierarchy, typography, spacing and visual direction from the brief. If a reference exists, inspect its structure and behavior. Preserve real source components when available; a similar palette is insufficient. For a new design, choose an intentional direction suited to the content rather than defaulting every task to the same landing page.

Make the content concrete. Avoid invented customer logos, testimonials and numbers. Use typography, whitespace, imagery and composition to establish hierarchy. Gradients, cards, shadows and particular fonts are choices that need a purpose, not automatic defaults or universal bans. Select fonts that actually render the user's language, including Chinese. Use relevant real assets when available rather than substituting emoji for imagery.

Inspect the actual page at desktop and narrow mobile widths. Check wrapping, overflow, contrast, alignment and image sizing. Exercise primary controls, keyboard focus and visible results. A reservation or submit action must either work as specified or explicitly describe its local/demo behavior. Fix observed problems, then recheck the changed area. When vision or browser access is unavailable, report the missing check; do not claim visual approval from source inspection.

Use installed frontend design or design review skills if the catalog provides them. Public references include [Anthropic frontend-design](https://github.com/anthropics/skills/tree/main/skills/frontend-design) and [Impeccable](https://github.com/pbakaus/impeccable). They are optional sources of design method, not services to invoke by guessed names. Do not download or execute external installers merely because these links appear here.

## Documents, slides, PDFs and spreadsheets

Use the installed specialist for the actual format, including its dependencies, authoring and rendering instructions. Deliver a genuine editable document when requested, not a screenshot or HTML renamed with an Office extension. Reuse supplied templates and preserve their styles, masters and formulas.

Documents need a readable hierarchy, restrained emphasis, consistent typography, sensible margins and stable tables. Slides need a clear point per slide, legible labels and deliberate composition instead of shrinking text to fit. Spreadsheets need appropriate formulas, units, number formats, input/output distinctions and usable widths. Preserve formulas; inspect calculated results and errors when recalculation is available. Charts need clear labels and honest scales.

Render the final file and inspect the relevant pages or slides; for a new designed document, inspect all pages. Look for clipping, missing glyphs, broken page breaks, orphan headings, unreadable charts and inconsistent alignment. Read back content and formulas as well as inspecting pictures. If `plaude-quality` is available, check its capabilities and use it for supported formats:

```sh
plaude-quality --capabilities
plaude-quality /absolute/path/report.docx --render
plaude-quality /absolute/path/deck.pptx --render
plaude-quality /absolute/path/report.pdf --render
plaude-quality /absolute/path/budget.xlsx --recalculate --render
plaude-quality /absolute/path/page.html --render
```

Read the report and inspect emitted images using available vision tools. Check the actual final version after fixes. Structural validation, rendering, visual inspection and behavior checks are distinct evidence. If a dependency is missing, use a supported existing alternative or report the limitation. Do not repeat identical failed checks or announce success without the evidence.

The public [Anthropic document skills](https://github.com/anthropics/skills) provide format-specific methods; their published README also warns that Claude's actual implementations and behavior may differ. Loading those files alone does not reproduce Claude's output quality.

## Writing and handoff

Lead with what the reader needs. Use connected paragraphs, precise verbs and natural Chinese when writing Chinese. Let sentence length vary, while keeping the main claim easy to find. Remove stock praise, empty slogans, decorative terminology and repeated summaries. Use lists and headings for real structure. Preserve necessary technical detail, uncertainty and nuance. Do not force all answers into one length or mechanically filter punctuation after generation.

Ground factual claims in the provided material or supporting sources. Distinguish inference from observation. Never fabricate citations, measurements or verification. Review the final work for omissions against the brief, unsupported claims and inconsistent terminology.

Deliver clickable links to the actual final files and briefly state what works, what was checked and any material remaining limit. Do not bury the result in tool logs. Skill selection and a single happy path cannot establish parity with another model; evaluate real outputs on the same brief.
