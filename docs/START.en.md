# Your first conversation in Plaude

[Back to Plaude](../README.en.md) · [简体中文](START.md)

**New to Pi?** Choose **Use bundled Pi**. Pi is the program inside Plaude that connects to models and runs tools. You can skip the terminal and a separate Pi installation. To chat, you will need access to a model provider or a local model server.

## Install Plaude

1. Open **Apple menu → About This Mac**. The download is for Apple silicon and macOS 14 or later. Some speech features need macOS 26.
2. [Download Plaude.dmg](https://github.com/ruaomol/Plaude/releases/latest/download/Plaude.dmg). Double-click it, then drag Plaude onto Applications. Save your work and quit any earlier version before updating.
3. Launch Plaude from Applications. If an assistant already built it from source, go straight to setup.

The preview uses a local development signature and has not been notarized by Apple. If macOS blocks it, check the source of the download. You can also [ask an assistant to build from source](../README.en.md#ask-ai-to-build-from-source) while keeping system security settings intact.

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

1. **Welcome to Plaude**. Choose **Use bundled Pi**. If Pi is ready, choose **Use Pi**.
2. **Start chatting**. Click **Connect chat model**, then **Add model**. Enter the details below.
3. **Talk to Clawd**. Choose **Set up later** to start with text. You can choose a separate model for calls.

## Add your model

Open your provider’s developer console. Find the API documentation, model list and API key settings. A local model server also works.

<img src="media/model-en.png" width="448" alt="Add model dialog with protocol, base URL, model ID and API key fields">

| Field | What to enter |
| --- | --- |
| Protocol | Pick **OpenAI compatible** for Chat Completions, **Responses** for the Responses API, or **Anthropic** for the Messages API. |
| Base URL | Paste the provider’s API base URL, including `https://`. The gray text in Plaude is an example. |
| Model ID | Copy the exact ID from the provider’s model list. Keep the original capitalization and hyphens. |
| API Key | Create a key in your provider’s console. Paste it directly into Plaude. Only local endpoints can leave this blank. Keep keys out of chats and issues. |

Click **Save and connect** and select the model under **Chat**. Send “Introduce yourself in one sentence” and check for a reply. Your provider may charge for model usage.

## Using the workspace

- **Chat** accepts screenshots and files. Press Return to send or Shift-Return for a new line.
- **Code** works in the folder you choose. Review the proposed command and the working directory before approving it.
- **Bot** lets you create teammates and delegate work in group conversations. **Duet** keeps a conversation and its voice call together in a channel.
- **Clawd** can switch between text and voice. Select a window to share it. Switching back to text stops the microphone and continuous sharing. Screenshots and tool results can be sent to your model provider.

## Troubleshooting

- **GitHub shows 404**. Sign in with an account that can access the repository. Open [Releases](https://github.com/ruaomol/Plaude/releases/latest) and select Plaude.dmg under Assets.
- **Only “Installation guide” appears**. Plaude could not find the bundled Pi. Use the app from the DMG above or [build with Pi included](DEVELOPMENT.en.md).
- **No API key yet**. Choose **Skip this step** and configure a provider later. You can also [download the interactive tour in Chinese](https://github.com/ruaomol/Plaude/releases/latest/download/Plaude-Tour.zip), unzip it and open `index.html`.
- **No response after setup**. Check the protocol, base URL and model ID, and verify that your key can use this model. Keep screenshots with private information, `models.json` and `auth.json` out of [bug reports](https://github.com/ruaomol/Plaude/issues/new/choose).
