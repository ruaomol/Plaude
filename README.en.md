# Plaude

[简体中文](README.md) · **English**

Plaude is an AI assistant for Mac. Use your own model to chat, write code, or talk through a shared window.

<p>
<a href="https://github.com/ruaomol/Plaude/releases/latest/download/Plaude.dmg"><img src="docs/media/buttons/download-en.png" width="130" height="36" alt="Install on Mac"></a>
<a href="#ask-ai-to-build-from-source"><img src="docs/media/buttons/source-en.png" width="109" height="36" alt="Build with AI"></a>
<a href="docs/START.en.md"><img src="docs/media/buttons/guide-en.png" width="124" height="36" alt="First-run guide"></a>
</p>

For **Apple silicon Macs on macOS 14 or later**. Some voice features require macOS 26.

## Mac app walkthrough

![Sample walkthrough showing a weekend budget slider, a fix for lost drafts, a test run and two teammates’ reports.](docs/media/demo-en.gif)

## Official website

<p align="center">
  <strong>Scroll from the hero to the footer</strong><br>
  See the interactive demo, mode transitions, and Pi skills. Open the live site to try them yourself.
</p>

<p align="center">
  <a href="https://ruaomol.github.io/Plaude/"><strong>Visit the website ↗</strong></a>&nbsp;&nbsp; · &nbsp;&nbsp;<a href="https://github.com/ruaomol/Plaude/releases/latest/download/Plaude-Web.zip">Download the offline demo</a>
</p>

<p align="center">
  <a href="https://ruaomol.github.io/Plaude/"><img src="docs/media/official-site-scroll.webp" width="672" alt="A recording of the Plaude website scrolling from hero to footer"></a>
</p>

## Install on Mac

Pi comes with the app. Bring your own model provider.

1. Open [Plaude.dmg](https://github.com/ruaomol/Plaude/releases/latest/download/Plaude.dmg) and drag **Plaude** to Applications.
2. Open Plaude and choose **Use bundled Pi** → **Connect chat model** → **Add model**.
3. Enter your provider’s base URL, model ID and API key. Click **Save and connect**. For calls, choose **Set up later** if you prefer.

[SHA-256 checksum](https://github.com/ruaomol/Plaude/releases/latest/download/Plaude.dmg.sha256) · [Installation and model setup help](docs/START.en.md)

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

[Build it yourself](docs/DEVELOPMENT.en.md) · [First launch in three steps](docs/START.en.md)

## Try it out

| Task | Where to start |
| --- | --- |
| Compare two designs | Paste both screenshots into **Chat** and ask which change added an extra click. |
| Fix a bug | Open a project in **Code**. Ask for a failing test first, then review the patch. |
| Prepare a release | Ask one **Bot** teammate to summarize changes and another to check the install steps. Discuss their findings in a **Duet** channel. |
| Talk through a screen | Call **Clawd** and share a window. Switching back to text keeps the conversation and stops the microphone and continuous sharing. |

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

Plaude is an independent, non-commercial learning project. It is not affiliated with Anthropic. It uses Pi to connect to your chosen provider and does not read your Claude account or sessions. The project has no overall license yet. Third-party components retain their own notices.
