---
name: plaude-artifact-design
description: Apply the Claude Duet, Cowork, and Tag visual standard when authoring or visually redesigning HTML pages, UI, Word reports or other formatted Plaude deliverables. Not for ordinary chat, plain data conversion, content-only edits, or replacing a supplied template.
author: Plaude
version: 1.1.0
---

# Plaude artifact design

**Reference of record:** [Duet](https://claude.com/product/claude-duet), [Cowork](https://claude.com/product/cowork), and [Tag](https://claude.com/product/tag). Match their design decisions, not their brand, text, images, or layout pixel-for-pixel. A supplied brand guide or document template wins. The following are Plaude acceptance rules derived from the pages, not official Anthropic tokens.

| Reference | Borrow | Where it belongs |
| --- | --- | --- |
| Duet · hero and “Start each day a step ahead” | Editorial headline and quiet canvas; the actual app, illustration or demonstration has room to breathe. State changes advance a story rather than decorating it. | Landing pages, product walkthroughs, title and summary pages. |
| Cowork · “Core capabilities” and the role examples | Organize a complex story into clear capabilities and examples. Show real work or the resulting file instead of repeating generic feature cards. | Workflow UIs, reports, longer explainers and actual deliverables. |
| Tag · “How it works” and its thread demonstration | Keep the thread, actor, action and outcome legible in a compact demonstration. Use emphasis and accent sparingly to direct attention. | Collaboration UI, progress states, status summaries and actionable callouts. |

## Make the first draft

1. Choose the nearest reference and one secondary reference only if useful. Before building, identify audience, primary next action, and the one thing each page or section should emphasize. Use real content. A specific user brief beats any default.
2. Set a restrained type scale and a spacing rhythm. Headings may be editorial; controls, labels, body and tables must be readable, including CJK. Use one accent role, a neutral baseline, and hierarchy before adding borders. Do not add gradient glows, decorative stats, uniform card grids or ornament merely to imitate a brand.
3. **HTML or UI:** Use the bundled `frontend-design` skill for execution if available; this file defines the visual target. Anchor the first view around one headline and one real demonstration or action, not competing buttons. Repeat a layout only when the content repeats. Where interactive, implement key focus, hover and the useful empty/loading/error states. Motion must be interruptible, avoid layout jumps, and respect reduced motion.
4. **Word / formatted document:** Use the bundled `docx` skill for authoring when available. Translate the references into editorial hierarchy, not UI cards: editable native text, named paragraph/list/table styles, clear margins and paragraph rhythm, and a restrained cover only if the document warrants one. Use a decision or summary early, avoid orphan headings, repeat long table headers, and avoid awkward rows or pages. No branding assets from the reference sites.

## Deliver first; keep review bounded

1. Write the real deliverable first. Once it opens or passes structural checks, mention its path and that visual checks are optional/pending if needed. Do not withhold a usable first version while polishing. Keep one deliverable, not many experimental files.
2. **Web:** If an installed renderer is available, use one pass to inspect desktop and narrow views (1440 px / 390 px as defaults). Review hierarchy, wrapping, overflow, focus and the primary action. Fix only the largest specific issue, then recheck that change once. Do not iterate decorative polish or generate albums of intermediate screenshots.
3. **Word:** Use the installed renderer once for all pages. Check hierarchy, glyph fallback, clipping, tables and pagination; fix the biggest defect, then rerender once when needed. Keep it editable. Don't claim visual review without looking at rendered pages.
4. **Stop rule:** At most one initial render pass and one targeted recheck unless the user asks for a separate design pass. If the first render fails or the renderer is not immediately available, stop visual checking, deliver the usable file, and state what is unverified. No repeated shell probes, browser/package installs, screenshots of the desktop, visible browser windows, or starting servers just to satisfy this checklist.
