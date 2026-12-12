---
name: ego-browser
description: Use the installed Ego browser (ego-lite) for browser tasks through its native CLI and live version-matched usage guide.
---

# Ego browser

Use Pi' native terminal tool to run `ego-browser skill` before browser work.
Read the complete output through `[ego-browser:skill] end of guide`. If output
is truncated, save it in the current task's temporary directory and read it in
parts. If the CLI reports a documentation path, read that exact file. Follow
the installed guide; do not guess browser APIs or import Playwright.

The executable is already on the application runtime PATH. It is a CLI rather
than a separately named Pi tool. This skill's native catalog name is
`plaude-desktop:ego-browser`; no tool search or other skill name is required.

Use the guide's task-space ownership, handoff, permission and completion
behavior. Keep existing user tabs and browser state protected. Pi' native
computer_use/browser tools and approvals retain their existing policy.
