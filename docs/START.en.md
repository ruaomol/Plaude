# Your first conversation in Plaude

[Back to Plaude](../README.en.md) · [简体中文](START.md)

Install Plaude, connect a chat model, and send a message. You can set up calls later.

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

## Follow the three setup screens

<p>
  <img src="media/setup-pi-en.png" width="32%" alt="Step one, choose Use bundled Pi">
  <img src="media/setup-chat-en.png" width="32%" alt="Step two, connect a chat model">
  <img src="media/setup-call-en.png" width="32%" alt="Step three, set up calls now or later">
</p>

1. **Choose Use bundled Pi.** It comes with Plaude. If the button says **Use Pi**, choose that.
2. **Click Connect chat model → Add model.** Fill in the four fields below.
3. **Choose Set up later** if you only want to chat for now. You can pick a separate model for calls later.

## Add your model

Find these four details in your model provider’s dashboard. You can also use a local model server.

<img src="media/model-en.png" width="448" alt="Add model dialog with protocol, base URL, model ID and API key fields">

| Field | What to enter |
| --- | --- |
| Protocol | Pick **OpenAI compatible** for Chat Completions, **Responses** for the Responses API, or **Anthropic** for the Messages API. |
| Base URL | Paste the API address from your provider. The gray text is only an example. |
| Model ID | Copy it directly from your provider’s model list. |
| API Key | Create a key with your provider and paste it into Plaude. Leave it blank only for a local endpoint. Don’t share it. |

Click **Save and connect**, choose the new model in **Chat**, and send **Hello**. If it replies, you’re connected.

[See what Chat, Code, Bot, and calls can do](USER_GUIDE.md) · [Desktop control and permissions](NATIVE_COMPUTER_USE.md)

## Troubleshooting

- **GitHub shows 404**. Sign in with an account that can access the repository. Open [Releases](https://github.com/ruaomol/Plaude/releases/latest) and select Plaude.dmg under Assets.
- **Only “Installation guide” appears**. Plaude could not find the bundled Pi. Use the app from the DMG above or [build with Pi included](DEVELOPMENT.en.md).
- **No API key yet**. Choose **Skip this step** and configure a provider later. You can also [download the interactive tour in Chinese](https://github.com/ruaomol/Plaude/releases/latest/download/Plaude-Tour.zip), unzip it and open `index.html`.
- **No response after setup**. Check the protocol, base URL and model ID, and verify that your key can use this model. Keep screenshots with private information, `models.json` and `auth.json` out of [bug reports](https://github.com/ruaomol/Plaude/issues/new/choose).
