<p align="center">
  <a href="https://ruaomol.github.io/Plaude/"><picture>
    <source media="(prefers-reduced-motion: reduce)" srcset="docs/media/title-still.webp">
    <img src="docs/media/title.webp" width="100%" alt="Plaude for Mac · Rice, rain on a paper umbrella, ink and tea fields">
  </picture></a>
</p>

<p align="center"><strong>Write, code and work with AI teammates on your Mac using models you choose.</strong></p>

<p align="center">
  <a href="https://github.com/ruaomol/Plaude/releases/download/v0.2.1/Plaude.dmg"><img src="docs/media/buttons/mac-en.png" width="118" height="38" alt="Get for Mac"></a>
  <a href="https://ruaomol.github.io/Plaude/work.html"><img src="docs/media/buttons/explore-en.png" width="94" height="38" alt="Try it"></a>
  <a href="https://ruaomol.github.io/Plaude/design.html"><img src="docs/media/buttons/watch-en.png" width="94" height="38" alt="Play film"></a>
</p>

<p align="center"><sub>Apple silicon　·　macOS 14+　·　<a href="https://github.com/ruaomol/Plaude/releases/tag/v0.2.1">v0.2.1</a>　·　<a href="README.md">简体中文</a></sub></p>

<p align="center">
  <a href="https://ruaomol.github.io/Plaude/work.html#code"><picture>
    <source media="(prefers-reduced-motion: reduce)" srcset="docs/media/overview-en.png">
    <img src="docs/media/desktop-en.webp" width="100%" alt="Try Chat, Code and Bot in the desktop demo">
  </picture></a>
</p>

<p align="center">Review a diff in Code, run the tests, then ask a Bot teammate to draft release notes.</p>

<p align="center">
  <a href="https://ruaomol.github.io/Plaude/cuet.html"><picture>
    <source media="(prefers-reduced-motion: reduce)" srcset="docs/media/cuet-still-en.png">
    <img src="docs/media/cuet-en.webp" width="100%" alt="Try Cuet on a selection or an image. Here a shadow puppet is in focus.">
  </picture></a>
</p>

<p align="center">Press <kbd>⌥ Space</kbd> to ask Cuet about selected text or a detail on your screen.</p>

<p align="center">
  <a href="https://ruaomol.github.io/Plaude/duet.html"><picture>
    <source media="(prefers-reduced-motion: reduce)" srcset="docs/media/duet-still-en.png">
    <img src="docs/media/duet-en.webp" width="100%" alt="Try Duet and follow a background task through to the finished itinerary">
  </picture></a>
</p>

<p align="center">Let Duet plan the trip in the background. Return to the channel to refine the itinerary.</p>

---

<p align="center">
  <a href="docs/START.en.md"><img src="docs/media/buttons/setup-en.png" width="98" height="38" alt="Setup"></a>
  <a href="docs/DEVELOPMENT.en.md"><img src="docs/media/buttons/build-en.png" width="106" height="38" alt="Build"></a>
  <a href="https://github.com/ruaomol/Plaude/issues/new/choose"><img src="docs/media/buttons/issue-en.png" width="98" height="38" alt="Feedback"></a>
</p>

<details>
<summary><strong>Install Plaude and connect your first model</strong></summary>

Plaude runs on Apple silicon with macOS 14 or later. Some voice features require macOS 26. The package includes Pi 1.6.1 and uses a local development signature. Apple has not notarized it.

1. Download [Plaude.dmg](https://github.com/ruaomol/Plaude/releases/download/v0.2.1/Plaude.dmg) and its [SHA-256 checksum](https://github.com/ruaomol/Plaude/releases/download/v0.2.1/Plaude.dmg.sha256). Follow the [setup guide](docs/START.en.md) to verify the file. Quit any older version and drag Plaude into Applications.
2. Click **Connect a chat model**. Choose a provider, enter your model ID and API key, then click **Save and connect**. If you run Ollama locally, select it from the list.
3. In **Meet Cuet**, keep **Use chat model**, pick a different model or set up a separate API. Enable shortcuts to use `⌥ Space` or double-press the right `⌘` key. Click **Get started** and send a message.

[User guide](docs/USER_GUIDE.md) · [Desktop control and permissions](docs/NATIVE_COMPUTER_USE.md)

</details>

<details>
<summary><strong>Can I try Plaude without an API key?</strong></summary>

Yes. The [website](https://ruaomol.github.io/Plaude/) has interactive examples in Chinese. Try [planning a weekend budget](https://ruaomol.github.io/Plaude/work.html#chat), [briefing a team](https://ruaomol.github.io/Plaude/work.html#bot) or [turning notes into documents](https://ruaomol.github.io/Plaude/skills.html#trial) without an account.

To try the demos offline, [download the ZIP](https://github.com/ruaomol/Plaude/releases/download/v0.2.1/Plaude-Web.zip), unzip it and open `index.html`.

</details>

<details>
<summary><a name="ask-ai-to-build-from-source"></a><strong>Ask AI to build from source</strong></summary>

Copy these instructions into an assistant that can run commands on your Mac. Enter your API key only in Plaude.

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

<details>
<summary><strong>Contributing and credits</strong></summary>

[Contribute](CONTRIBUTING.md) · [Documentation](docs/README.md) · [Credits](docs/SOURCES.md) · [Third-party notices](Resources/ThirdPartyNotices) · [Publication checklist](PUBLIC-REVIEW.md)

Plaude is an independent, non-commercial learning project unaffiliated with Anthropic. It does not read your Claude account or conversations. There is no project-wide license yet. Third-party materials retain their respective terms.

</details>
