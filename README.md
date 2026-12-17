# Tvia

[日本語で読む](README.ja.md) · [Apple app](apps/apple/README.md) · [CLI setup](#install-the-cli) · [CI](https://github.com/nhosoya/tvia/actions/workflows/ci.yml)

Control a Fire TV from an iPhone, iPad, Mac or terminal. Tvia includes a SwiftUI remote and a Go CLI that share a Go core. Neither requires a companion app on the TV.

| Start here | What you can do | Connection |
|---|---|---|
| [Apple remote](#apple-remote) | Navigate with the D-pad, adjust volume, control playback and launch apps | Built-in ADB client with optional PIN-paired HTTPS |
| [`firetv` CLI](#install-the-cli) | Send keys, run sequences and inspect the screen or playback state as JSON | External `adb` on the computer |

The experimental Apple app currently accepts only the **Panasonic VIERA TV-55Z95A** (model code `AFTTOR001`), tested on Fire OS 8. The CLI can target other Fire TV devices. Key handling, app availability and screen capture vary by model.

## Apple remote

1. [Build Tvia in Xcode](apps/apple/README.md#ビルド) for macOS 14+, iOS 17+ or iPadOS 17+. Connect the device and TV to the same trusted LAN.
2. Enable ADB debugging on the TV. Let Tvia find it via Bonjour or enter its private IPv4 address. Compare the ADB fingerprints before approving the connection. **The app still needs ADB** to verify the TV model and read state. It runs its own client, so you can use your phone without a Mac relay.
3. Choose **… → HTTPSを登録** (Pair over HTTPS) and enter the four-digit PIN shown on the TV. Each device saves its token and the TV certificate fingerprint in Keychain.

**接続済み · HTTPS** means Tvia prefers HTTPS for navigation, directional holds, volume up/down, mute, play/pause, rewind, fast-forward and eight streaming app shortcuts. Power, exact volume, Stop, channel selection and VIERA recording controls still use ADB.

**接続済み · ADB** means ADB is available and HTTPS is inactive. Tvia can reconnect with saved credentials. If the service is unreachable, Tvia uses DIAL to start it automatically only after ADB confirms the TV is awake. It never repeats an uncertain key press over ADB. See [pairing and recovery](apps/apple/README.md#httpsリモコン).

The HTTPS API is unofficial. Mac and iPhone tests confirmed PIN pairing, reuse after restart and left/right navigation. Other HTTPS controls and automatic recovery still need hardware checks. See the [test notes](docs/devices.md#httpsリモコン) and the [standalone Go experiment](cmd/dialpoc/README.md).

## Install the CLI

The `firetv` command is a single Go binary. It uses ADB for all TV operations, even if you paired the Apple app. You can develop the CLI without Xcode.

**You need `adb` on your computer to control the TV or read its state.** `go install` does not install `adb`. You can use `firetv --help` and preview sequences with `--dry-run` without it.

Run `adb version` to check whether it's installed. If the command is missing, install [Android SDK Platform-Tools](https://developer.android.com/tools/releases/platform-tools). On macOS with Homebrew, run the following command.

```sh
brew install --cask android-platform-tools
```

With [Go](go.mod) installed, run this command to install or update the CLI.

```sh
go install github.com/nhosoya/tvia/cmd/firetv@latest
```

Add your Go binary directory to PATH and run `firetv --help` to check the installation.

## Connect to your TV

1. Enable ADB debugging on a Fire TV you own. Connect the computer and TV to the same trusted network.
2. Replace the placeholder below with the TV's private IPv4 address and ADB port. Approve the computer on the TV if prompted, then rerun `firetv connect`.

```sh
export FIRETV_TARGET='<TV_IP>:5555'
firetv connect
firetv app
```

The CLI checks the connection before each command and never scans the network. Use `--target` to override the target for one invocation. Set `FIRETV_ADB` to an executable path to override the default lookup in `/opt/homebrew/bin/adb` and PATH.

## Check the current state

| Command | Result |
|---|---|
| `firetv app` | Foreground package and activity. Use this for quick checks. |
| `firetv apps` | Installed packages and supported launch aliases |
| `firetv media` | Active media sessions. A video title may appear in `description`. |
| `firetv status` | Foreground app and its media sessions |
| `firetv observe` | UI data for an agent, with a temporary PNG when needed |
| `firetv overview` | Status plus power, volume and the app alias when known |
| `firetv focus` / `firetv ui` | Focused element or visible UI labels and selection |
| `firetv screenshot` / `firetv inspect` | Temporary PNG path and status. Inspect also collects UI data. |

UI and image capture can take several seconds. Use `--timings` to see the cost of individual ADB calls. For example, with [jq](https://jqlang.org/) installed, try `firetv overview --timings | jq '{power, package, volume, elapsed_ms}'`.

**Panasonic VIERA** supports additional observations. `firetv broadcast` reads a transient program banner and may return `null`. `firetv ui` can read visible recording rows. Live TV and recordings may return empty screenshots. In that case, check `ui` and `image_error` in the inspect result.

### Observe a screen with an AI agent

```sh
firetv observe --timings
```

Check `observation.method`. For `ui`, read `observation.ui`. For `screenshot`, open the local PNG at `observation.image.path` with a vision-capable agent. The CLI does not perform OCR or upload images. Delete the file after use. Use `firetv ui` if screenshots must never be taken.

A solid-color PNG produces `image_error: uniform_image`. For an unlabeled button, `focus.text_source: descendant` indicates that its label came from a child element. Stop on `standby`, `unavailable`, or an ambiguous selection. End the sequence at `observe` if an agent needs to decide what happens next. The CLI will otherwise continue automatically after a successful step.

## Send commands

The following examples change the TV screen. Run them individually when the TV is available.

```sh
firetv home --after app
firetv launch youtube --wait 2 --after status
```

### Launch apps and open links

Use `firetv launch ALIAS` with `youtube`, `netflix`, `primevideo`, `tver`, `unext`, `disneyplus`, `myviera`, `hulu`, `abema`, `silk`, `nordvpn`, `recordings` or `live`. The same aliases work with `wait-app` and `assert-app`. Availability depends on the device.

Check whether the installed app handles a link without opening it. These sample IDs are placeholders.

```sh
firetv resolve youtube:abcDEF_1-23
firetv resolve netflix:12345678
firetv resolve netflix:watch:12345678
```

Replace `resolve` with `open` and use a real ID to send the link. **YouTube and Netflix watch links may start playback.** A Netflix title link targets the details page. A matching handler cannot guarantee that the app will load a specific video. Profile selection or sign-in may still be required.

Use `firetv playback 'youtube:Example title'` to [estimate playback](docs/commands.md#youtubeの再生推定) without sending input. It returns `likely_playing` or `unknown`. The command has only been tested with synthetic data.

### Run a sequence

```sh
firetv sequence home right:3 --after focus --dry-run
```

This validates the entire sequence and prints four planned steps, Home followed by three Right presses. It works without ADB or a target. Remove `--dry-run` only when you intend to control the TV.

These examples send commands to the TV.

```sh
firetv sequence launch:youtube wait-app:youtube wait:1 --after focus
firetv sequence right:2 left --interval 0.3 --after ui
```

Use a space for a single command's argument and a colon inside a sequence. `wait-app` checks the foreground package. It cannot tell when the app has finished loading. Use `--after none` to skip the final observation.

### Check a condition before acting

`wait-*` polls until a match. `assert-*` checks once and stops the sequence on a mismatch. Both support app aliases (`app`), UI labels (`text`), focused labels (`focus`) and focused resource IDs (`focus-id`). Labels match exactly. Use `--timeout` to bound each condition, including ADB time.

```sh
firetv sequence launch:recordings wait-app:recordings wait-text:録画一覧 assert-focus-id:rec_list_focus --dry-run
```

This VIERA example waits for the recording list label and checks its focus ID. Check `steps` for `matched`, `attempts` and the last observation. Use labels reported by `firetv ui`. During testing, YouTube exposed no labels, so text conditions timed out.

## Automate safely

- Read JSON from stdout. Exit code `0` means success, `1` means execution or observation failed, and `2` means invalid syntax. Syntax errors go to stderr.
- Check `delivery` separately from `ok`. A key can be sent even if the following observation fails. On timeout or `unknown` delivery, read the current state before deciding whether to retry.
- Sequences stop at the first error. Earlier actions remain in effect. Read `steps` and either `final` or the one-based `final_step` reference. End a sequence before a decision that depends on what is selected.
- Keep target addresses, viewing data and screenshots private. Delete temporary images when finished.

## Development

```sh
git clone https://github.com/nhosoya/tvia.git
cd tvia
go build -o bin/firetv ./cmd/firetv
./bin/firetv --help
```

[Go modules](go.mod), mise and CI share the Go version declared in `go.mod`. From the repository root, review [mise.toml](mise.toml) before trusting it.

```sh
mise trust
mise install
mise exec -- go build -o bin/firetv ./cmd/firetv
```

With Go on PATH, run the offline checks. Tests use a fake ADB and synthetic fixtures.

```sh
gofmt -l .
go mod tidy -diff
go vet ./...
go test ./...
```

Keep argument parsing and output in `cmd/firetv`, device operations in `internal/firetv`, and VIERA-specific parsing in `panasonic.go`. Update tests and documentation when changing commands.

[CI](.github/workflows/ci.yml) tests Linux and macOS, builds the CLI and checks its dry-run JSON. Linux also runs `go test -race -cover ./...`. [Dependabot](.github/dependabot.yml) checks Go modules and GitHub Actions weekly. When changing an action, run [gh actions-lock](https://github.com/github/gh-actions-lock) and `gh actions-lock --verify`, then commit the workflow and lockfile together.

### Additional documentation in Japanese

[Command reference](docs/commands.md) · [Remote key mapping](docs/remote.md) · [Device tests and benchmarks](docs/devices.md) · [Roadmap](docs/roadmap.md) · [Agent instructions](AGENTS.md)
