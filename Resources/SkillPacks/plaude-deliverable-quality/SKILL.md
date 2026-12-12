---
name: plaude-deliverable-quality
description: Deliver polished HTML, spreadsheets, documents, slides and PDFs with real read-back and rendering evidence.
author: Plaude
version: 1.0.0
---

# Production and verification workflow

Honor the user's brief, language, existing brand, template and reference images. Before building, choose a coherent typographic hierarchy, spacing scale, color palette and content structure suitable for the actual subject. Do not paste one visual theme into unrelated work. Use realistic brief-specific content. No fake features, dead buttons, placeholder metrics or unsupported factual claims.

Create actual deliverable files in the selected workspace. Prefer an existing project stack. A small HTML deliverable should be self-contained and responsive; use the frontend design skill and local UI/UX database. For complex React artifacts, consult plaude-web-artifacts-builder; read its scripts before running them. Never install packages globally outside the independent Plaude runtime.

Office dependencies are in the independent runtime's `quality/venv/bin/python`; use that interpreter for the xlsx, docx, powerpoint and pdf skill scripts instead of assuming the agent's own Python has those libraries. The command `plaude-quality --capabilities` reports real availability.

Before delivery, run:

```
plaude-quality /absolute/path/to/report.xlsx --recalculate --render
plaude-quality /absolute/path/to/document.docx --render
plaude-quality /absolute/path/to/deck.pptx --render
plaude-quality /absolute/path/to/report.pdf --render
plaude-quality /absolute/path/to/page.html --render
```

These checks use LibreOffice for real Office rendering/recalculation, Chromium for HTML desktop/mobile rendering, and PyMuPDF for PDF page images. Reopen Office files to inspect content and formulas. Excel formulas must remain formulas with valid calculated caches; reject #REF!, #VALUE!, #DIV/0! and other errors. Add readable number formats, units, frozen headers for long sheets and sensible column widths. For documents and slides, check page breaks, hierarchy, table widths, slide bounds and text fit.

Read the JSON report. Fix actual errors and run the check again. Inspect the emitted PNGs with the available image/vision tool: structural checks alone cannot establish that typography, alignment, contrast or prose are good. Check both desktop and mobile HTML; test meaningful controls and visible feedback. If a renderer or vision capability is unavailable, state precisely which checks were completed and which remain unverified. Never claim visual review from a successful file save.

Copy should be specific, clear and natural in the user's language. Put the reader's need first. Replace vague claims, ornamental jargon, repetitive transitions and generic slogans with concrete details. Keep a consistent voice; do a final pass for unsupported facts, repetition, punctuation, heading hierarchy and empty calls to action.

Deliver a clickable link to each final file with a concise description. Keep intermediate specs and QA images out of the final deliverable list unless requested. Report material verification limits honestly. Skills improve process; do not promise that any model is indistinguishable from another model.

Use descriptive Markdown link text for a deliverable, such as `[查看报告](</absolute/path/report.md>)`, rather than displaying the absolute path as inline code. Lead with the result in natural paragraphs. The desktop supplies file cards and an activity summary; the final answer should not repeat the tool log. For researched claims, link the actual supporting pages inline or in a short 来源 list. A source list is evidence for the reader, not a claim that every fact has been verified. Do not replace those links with a blanket statement such as “引用校验通过”. Follow the user's requested length and format.
