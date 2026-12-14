# Your first conversation in Plaude

[Back to Plaude](../README.en.md) · [简体中文](START.md)

Install Plaude, connect a chat model, and send a message. Cuet follows your chat model by default and can be customized anytime.

## Install Plaude

You’ll need an Apple silicon Mac with macOS 14 or later. Some voice features require macOS 26.

1. [Download Plaude.dmg](https://github.com/ruaomol/Plaude/releases/latest/download/Plaude.dmg).
2. Open the DMG, drag **Plaude** into Applications, and open it from there. Quit the old version first if you’re updating.

Apple hasn’t notarized this installer. If macOS blocks it, check where you downloaded it from or [ask AI to build it from source](../README.en.md#ask-ai-to-build-from-source).

<details>
<summary>How do I verify my download?</summary>

Put both Plaude.dmg and [Plaude.dmg.sha256](https://github.com/ruaomol/Plaude/releases/latest/download/Plaude.dmg.sha256) from the same release in Downloads. Keep the filenames as shown. Run this in Terminal.

```sh
cd ~/Downloads && shasum -a 256 -c Plaude.dmg.sha256
```

`Plaude.dmg: OK` means the file matches the published checksum. If verification fails, stop and download both files again from the [release page](https://github.com/ruaomol/Plaude/releases/latest).

</details>

## Connect a chat model

Plaude starts the bundled Pi automatically. Click **Connect a chat model**. If you already have models, pick one from the list. On a fresh install the form opens right away.

<p>
  <img src="media/setup-chat-en.png" width="38%" alt="Welcome to Plaude with the Connect a chat model button">
  <img src="media/model-en.png" width="56%" alt="Add model dialog with provider, model ID and API key">
</p>

1. Choose **Anthropic**, **OpenAI**, **DeepSeek**, **OpenRouter**, **Gemini** or **Ollama**. Each preset fills in the protocol and base URL.
2. Paste the exact **Model ID** from your provider and your **API Key**. The gray model name is an example. Only a local service can use a blank key.
3. Click **Save and connect**. After Pi loads the model, Plaude opens **Meet Cuet**. Send a message in Chat after setup to check that your provider accepts the key and model.

**Custom endpoints** show all fields immediately. For a preset, open **Advanced options** to change the protocol, base URL or image support. Remote connections require HTTPS. Changing the provider or address clears the key in the form.

## Set up Cuet

<img src="media/setup-cuet-en.png" width="340" alt="Meet Cuet with shortcut, model and separate API controls">

Keep **Use chat model** or choose a dedicated Pi model. **Separate API** takes an OpenAI-compatible Chat Completions endpoint. Pi saves custom keys in the local `models.json` file. Cuet saves its separate API key in the macOS Keychain.

Click **Get started**. With shortcuts enabled, press `⌥ Space` or double-press right `⌘` to open Cuet. Reopen setup in **Settings → System**. Voice calls in Duet and Bot have a separate **Voice** model.

[See what Chat, Code, Bot, and calls can do](USER_GUIDE.md) · [Desktop control and permissions](NATIVE_COMPUTER_USE.md)

## Troubleshooting

- **GitHub shows 404**. Sign in with an account that can access the repository. Open [Releases](https://github.com/ruaomol/Plaude/releases/latest) and select Plaude.dmg under Assets.
- **Pi is missing**. Plaude could not find the bundled Pi. Use the app from the DMG above or [build with Pi included](DEVELOPMENT.en.md).
- **No API key yet**. Choose **Set up later** and configure a provider later. You can also [download the interactive tour in Chinese](https://github.com/ruaomol/Plaude/releases/download/v0.1.0/Plaude-Tour.zip), unzip it and open `index.html`.
- **No response after setup**. Check the protocol, base URL and model ID, and verify that your key can use this model. Keep screenshots with private information, `models.json` and `auth.json` out of [bug reports](https://github.com/ruaomol/Plaude/issues/new/choose).
