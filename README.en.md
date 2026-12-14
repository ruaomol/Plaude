<p align="center">
  <a href="https://ruaomol.github.io/Plaude/"><img src="docs/media/overview.png" width="100%" alt="Plaude for Mac · Reviewing a fix for missing drafts and running tests in Code"></a>
</p>

<p align="center"><strong>Write, code and work with AI teammates on your Mac, using models you choose.</strong></p>

<p align="center">
  <a href="https://github.com/ruaomol/Plaude/releases/download/v0.2.0/Plaude.dmg"><img src="docs/media/buttons/download-en.png" width="144" height="40" alt="Get for Mac"></a>
  <a href="https://ruaomol.github.io/Plaude/work.html"><img src="docs/media/buttons/web-en.png" width="144" height="40" alt="Try the demo"></a>
</p>

<p align="center">
  <a href="README.md">简体中文</a>　·　<a href="https://ruaomol.github.io/Plaude/">Website</a>　·　<a href="https://ruaomol.github.io/Plaude/design.html">Watch the film</a>　·　<a href="https://github.com/ruaomol/Plaude/releases/tag/v0.2.0">v0.2.0 release notes</a>
</p>

## Try Plaude in your browser

The interactive demos are in Chinese and use sample data. You can explore them without an account or an API key. To try them offline, [download the ZIP](https://github.com/ruaomol/Plaude/releases/download/v0.2.0/Plaude-Web.zip), unzip it and open `index.html`.

| [Ask Cuet](https://ruaomol.github.io/Plaude/cuet.html#frame) | [Hand it to Duet](https://ruaomol.github.io/Plaude/duet.html) |
| :--- | :--- |
| [![Cuet highlights a rider looking out over a herd](docs/media/cuet.png)](https://ruaomol.github.io/Plaude/cuet.html#frame) | [![A Duet channel with messages, tasks and documents](docs/media/duet.png)](https://ruaomol.github.io/Plaude/duet.html) |
| Circle the rider and ask what he’s looking at. Or select a sentence in an email and ask Cuet to draft a reply. | Click “体验 Duet” to switch channels, check on background tasks and open the travel notes your team prepared. |

- **[Chat](https://ruaomol.github.io/Plaude/work.html#chat)** · Plan a weekend with ¥500. Adjust the food budget to see how much you can spend on activities.
- **[Code](https://ruaomol.github.io/Plaude/work.html#code)** · A draft disappears when you switch conversations. Review the proposed fix line by line, then run the tests.
- **[Bot](https://ruaomol.github.io/Plaude/work.html#bot)** · Ask one teammate to write release notes and another to check the launch steps. Follow both in the group chat.
- **[Skills](https://ruaomol.github.io/Plaude/skills.html#trial)** · Turn meeting notes into a weekly report or expenses into a spreadsheet.

## Install on Mac

**Apple silicon · macOS 14 or later.** Some voice features require macOS 26. The DMG includes Pi 1.6.1 and uses a local development signature. Apple has not notarized it. [Download the SHA-256 checksum](https://github.com/ruaomol/Plaude/releases/download/v0.2.0/Plaude.dmg.sha256)

1. Open [Plaude.dmg](https://github.com/ruaomol/Plaude/releases/download/v0.2.0/Plaude.dmg) and drag **Plaude** into Applications. If you’re upgrading, save your work and quit the older version first.
2. Open Plaude and click **Connect a chat model**. Choose a provider, enter the model ID and API key, then click **Save and connect**. If you run Ollama locally, select it from the list.
3. In **Meet Cuet**, keep **Use chat model**, choose another model or set up a separate API. Click **Get started** and send a message to check the connection.

With global shortcuts enabled, select text and press `⌥ Space` or double-press the right `⌘` key to open Cuet. You can choose a separate model for voice calls.

<p>
  <a href="docs/START.en.md"><img src="docs/media/buttons/guide-en.png" width="124" height="36" alt="First-run guide"></a>
  <a href="#ask-ai-to-build-from-source"><img src="docs/media/buttons/source-en.png" width="109" height="36" alt="Build with AI"></a>
</p>

## Ask AI to build from source

<details>
<summary>Copy these instructions into an assistant that can run commands on your Mac</summary>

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

</details>

To build it yourself, follow the [developer guide](docs/DEVELOPMENT.en.md). Enter your API key only in Plaude on your Mac.

## Docs and feedback

<p>
  <a href="docs/USER_GUIDE.md"><img src="docs/media/buttons/user-guide-en.png" width="107" height="36" alt="User guide"></a>
  <a href="https://github.com/ruaomol/Plaude/issues/new/choose"><img src="docs/media/buttons/feedback-en.png" width="132" height="36" alt="Report an issue"></a>
  <a href="CONTRIBUTING.md"><img src="docs/media/buttons/contribute-en.png" width="109" height="36" alt="Contribute"></a>
</p>

[Desktop control and permissions](docs/NATIVE_COMPUTER_USE.md) · [FAQ](https://ruaomol.github.io/Plaude/resources.html) · [All docs](docs/README.md)

Plaude is an independent, non-commercial learning project unaffiliated with Anthropic. It does not read your Claude account or conversations. There is no project-wide license yet. See the [resource credits](docs/SOURCES.md), [third-party notices](Resources/ThirdPartyNotices) and [publication checklist](PUBLIC-REVIEW.md).
