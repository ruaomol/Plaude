# Plaude

[简体中文](README.md) · **English**

[![macOS 14+ · Apple silicon](docs/media/macos.svg)](https://github.com/ruaomol/Plaude/releases/latest) [![Pi included](docs/media/pi.svg)](docs/START.en.md)

Plaude brings a familiar Claude-style desktop to your Mac and lets you choose the model. Adjust a budget right in a chat, switch to Code to review a diff, or ask two Bot teammates to prepare release notes and a checklist.

**[Download for Mac](https://github.com/ruaomol/Plaude/releases/latest/download/Plaude.dmg)** · [Ask AI to build from source](#ask-ai-to-build-from-source) · [First-run guide](docs/START.en.md) · [Releases](https://github.com/ruaomol/Plaude/releases)

![Sample walkthrough showing a weekend budget slider, a fix for lost drafts, a test run and two teammates’ reports.](docs/media/demo-en.gif)

## Install on Mac

You need **Apple silicon and macOS 14 or later**. Plaude includes Pi, which connects to your model and runs tools. Bring your own model provider. No separate Pi or Claude installation is required.

1. Open [Plaude.dmg](https://github.com/ruaomol/Plaude/releases/latest/download/Plaude.dmg) and drag **Plaude** to Applications.
2. Open Plaude and choose **Use bundled Pi** → **Connect chat model** → **Add model**.
3. Enter your provider’s base URL, model ID and API key. Click **Save and connect**. For calls, choose **Set up later** if you prefer.

This preview uses a local development signature and has not been notarized by Apple. [SHA-256 checksum](https://github.com/ruaomol/Plaude/releases/latest/download/Plaude.dmg.sha256) · [Installation and model setup help](docs/START.en.md)

## Ask AI to build from source

Copy the entire block into an AI assistant that can run commands on your Mac. The build includes Pi. Keep your API key for the Plaude setup screen.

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

[Build it yourself](docs/DEVELOPMENT.en.md) · [First launch in three steps](docs/START.en.md)

## Try it out

| Task | Where to start |
| --- | --- |
| Compare two designs | Paste both screenshots into **Chat** and ask which change added an extra click. |
| Fix a bug | Open a project in **Code**. Ask for a failing test first, then review the patch. |
| Prepare a release | Ask one **Bot** teammate to summarize changes and another to check the install steps. Discuss their findings in a **Duet** channel. |
| Talk through a screen | Call **Clawd** and share a window. Switching back to text keeps the conversation and stops the microphone and continuous sharing. |

[Download the interactive tour in Chinese](https://github.com/ruaomol/Plaude/releases/latest/download/Plaude-Tour.zip). Unzip it and open `index.html`. The tour uses sample data and works without a model.

## The story behind Plaude

![Two friends holding a handmade orange Plaude doll](docs/media/plaude.png)

Take a familiar desktop and add Pi for model choice. Swap the C for a P and you get Plaude.

<details>
<summary>Read the six-panel comic in Chinese, with an English synopsis</summary>

![Plaude’s fictional origin story in six panels](docs/media/origin.png)

A blue-haired girl asks if she can chat in Chinese. When the call goes awry, she grabs a needle and thread and makes her own pocket-sized companion. The punchline? Nobody can ban a plush toy.

</details>

## Documentation and feedback

[User guide](docs/START.en.md) · [Development](docs/DEVELOPMENT.en.md) · [Report a bug or share an idea](https://github.com/ruaomol/Plaude/issues/new/choose) · [Resource credits](docs/SOURCES.md) · [Third-party notices](Resources/ThirdPartyNotices)

Plaude is an independent project with no affiliation to Anthropic. It uses Pi to connect to your chosen provider and does not read your Claude account or sessions. The project has no overall license yet. Third-party components retain their own notices.
