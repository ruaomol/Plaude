# Plaude

[简体中文](README.md) · **English**　 ·　[Website](https://ruaomol.github.io/Plaude/)　 ·　[Release notes](https://github.com/ruaomol/Plaude/releases/latest)

Use your own models on Mac. Ask **Cuet** about a selection in any app, review changes in **Code**, or talk through a task with teammates in **Bot** and **Duet**.

<p>
<a href="https://github.com/ruaomol/Plaude/releases/latest/download/Plaude.dmg"><img src="docs/media/buttons/download-en.png" width="130" height="36" alt="Install on Mac"></a>
<a href="#ask-ai-to-build-from-source"><img src="docs/media/buttons/source-en.png" width="109" height="36" alt="Build with AI"></a>
<a href="docs/START.en.md"><img src="docs/media/buttons/guide-en.png" width="124" height="36" alt="First-run guide"></a>
</p>

**Apple silicon · macOS 14 or later.** Some voice features require macOS 26. The DMG includes Pi and uses a local signature. Apple has not notarized it.

[![Plaude Horizon, a farmer walking across the mirrored terraces at sunset](docs/media/horizon.jpg)](https://ruaomol.github.io/Plaude/assets/horizon.mp4?release=bf9fa71)

[Watch *Horizon* · 24 seconds](https://ruaomol.github.io/Plaude/assets/horizon.mp4?release=bf9fa71)　 ·　[Try the browser demo in Chinese](https://ruaomol.github.io/Plaude/)

## Install on Mac

1. Open [Plaude.dmg](https://github.com/ruaomol/Plaude/releases/latest/download/Plaude.dmg) and drag **Plaude** into Applications.
2. Click **Connect a chat model**. Choose a provider, enter the model ID and API key, then click **Save and connect**. For a local model, choose Ollama or a custom endpoint.
3. **Cuet** follows your chat model by default. Pick a dedicated model or a separate API if you prefer, then click **Get started**.

[Verify your download](https://github.com/ruaomol/Plaude/releases/latest/download/Plaude.dmg.sha256)　 ·　[Setup screenshots and troubleshooting](docs/START.en.md)

## Try it on a project

| In | Try this |
| --- | --- |
| Cuet | Select a paragraph and press `⌥ Space` or double-press right `⌘`. Ask for a shorter version that keeps the dates. |
| Chat | Paste two screenshots and ask which design requires an extra click. Use a model with image input. |
| Code | Choose the project folder. Ask for a failing test, review the proposed fix, then run the test again. |
| Bot | Ask one teammate to draft release notes and another to check the installation steps. |
| Duet | Open a channel for the release, talk through the remaining questions and return to the written record. |

## Ask AI to build from source

Want to install from source? Copy this into an AI assistant that can run commands on your Mac. Enter your API key only in Plaude.

```text
Install Plaude from source on this Mac. Run the steps and report the result.
Clone https://github.com/ruaomol/Plaude.git into a new directory.
Read docs/DEVELOPMENT.en.md. Check Apple silicon, macOS, Swift and the SDK,
Python 3.11+, Node.js 22.19+ and npm. Help install missing tools and let
me handle any system approvals. Run this from the repository root.
PLAUDE_BUNDLE_PI=1 bash Scripts/build-app.sh release
This installs project dependencies and bundles Pi. Do not use a DMG
or install Pi globally. After the build, run both checks.
python3 Scripts/check-public-tree.py --bundle
swift Scripts/check-packaged-launch.swift --public --require-bundled-pi
If both pass, copy dist/Plaude.app to ~/Applications, open it and guide
me through setup. Keep existing installations, settings and drafts intact.
Never force-quit an app. I will enter my API key in Plaude myself.
```

[Build it yourself](docs/DEVELOPMENT.en.md) · [First-run guide](docs/START.en.md)

## Docs and feedback

<p>
  <a href="docs/USER_GUIDE.md"><img src="docs/media/buttons/user-guide-en.png" width="107" height="36" alt="User guide"></a>
  <a href="https://github.com/ruaomol/Plaude/issues/new/choose"><img src="docs/media/buttons/feedback-en.png" width="132" height="36" alt="Report an issue"></a>
  <a href="CONTRIBUTING.md"><img src="docs/media/buttons/contribute-en.png" width="109" height="36" alt="Contribute"></a>
</p>

[Desktop control and permissions](docs/NATIVE_COMPUTER_USE.md)　·　[All docs](docs/README.md)

Plaude is an independent, non-commercial learning project unaffiliated with Anthropic. Plaude does not read your Claude account or conversations.

There is no overall project license yet. See [resource credits](docs/SOURCES.md), [third-party notices](Resources/ThirdPartyNotices), and the [publication checklist](PUBLIC-REVIEW.md).
