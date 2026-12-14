# Build Plaude on a Mac

[Back to Plaude](../README.en.md) · [简体中文](DEVELOPMENT.md)

For a first install, use an Apple silicon Mac, Git, Swift with a recent macOS SDK that includes the macOS 26 speech APIs, Python 3.11 or later, Node.js 22.19 or later and npm. The app targets macOS 14. Building requires network access for npm packages and the pinned Pi binary.

## Build with Pi included

Use a new directory. A private checkout requires an account with access. If the repository is already cloned, skip the first two lines and run the last command from its root.

```sh
git clone https://github.com/ruaomol/Plaude.git
cd Plaude
PLAUDE_BUNDLE_PI=1 bash Scripts/build-app.sh release
```

The [build script](../Scripts/build-app.sh) installs missing npm dependencies, checks pinned assets, compiles the native app and packages the WebKit UI. [Pi preparation](../Scripts/prepare-public-pi.py) downloads and verifies the CLI and its license. A global Pi installation is unnecessary. The build creates a local signing identity outside the checkout and reuses it across builds. Keep the signing directory private.

## Verify and install

```sh
python3 Scripts/check-public-tree.py --bundle
codesign --verify --strict --deep dist/Plaude.app
swift Scripts/check-packaged-launch.swift --public --require-bundled-pi
```

The launch check runs with temporary settings and exits its own process. If Plaude is already open, save your work and quit normally before retrying. After the checks pass, copy `dist/Plaude.app` to your Applications folder and [connect a model](START.en.md). Keep any previous installation intact until you decide to replace it.

For development with an existing Pi executable, omit `PLAUDE_BUNDLE_PI=1` and `--require-bundled-pi`. Choose **Choose existing Pi** when prompted.

## Website and repository home

Start at the repository root to run the website tests.

```sh
cd Tests/Website
npm ci
npx playwright install chromium webkit
npm test
```

The README media ships with the repo. To refresh the demos, install the WebP tools for `img2webp` and run `node readme.mjs` and `node readme.mjs --en` here. Review the buttons and both animated and still images. The English previews use [readme.en.json](../Tests/Website/readme.en.json). The title film has a separate [renderer](../Tests/Website/readme-film.mjs) that needs `cwebp`, `webpmux` and the original landscape footage. The repo includes the finished loop and still.

Publish only the contents of `Web/Website` at the root of both the `gh-pages` branch and the offline ZIP. Match the download and checksum links to the version in [Info.plist](../Resources/Info.plist).

## Find your way around

| Area | Start here |
| --- | --- |
| Native UI and app state | [Sources/Plaude](../Sources/Plaude) |
| Model configuration and Pi integration | [Sources/PiKit](../Sources/PiKit) |
| Desktop renderer and separate product site | [ChatSurface](../Web/ChatSurface) · [Website](../Web/Website) |
| Runtime and pinned inputs | [Runtime](../Runtime) · [Resources](../Resources) |
| Packaging and tests | [Scripts](../Scripts) · [Tests](../Tests) |

Describe the workflow, changes and verification in pull requests. Include redacted screenshots for UI changes. Keep credentials, user data, local signing material and generated packages out of Git. Check the [release checklist](../PUBLIC-REVIEW.md) before distribution.
