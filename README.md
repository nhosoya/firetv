# firetv-cli

[日本語で読む](README.ja.md) · [CI](https://github.com/nhosoya/firetv-cli/actions/workflows/ci.yml)

Control a Fire TV from your terminal over Android Debug Bridge (ADB). Check which app is open, send remote keys, or run a sequence and inspect the result. Commands return JSON for shell scripts and AI agents.

The CLI is a single Go binary that calls `adb`. It requires no companion app on the TV. Hardware testing has focused on the Panasonic VIERA TV-55Z95A with Fire OS 8. Other devices may handle keys, app launches, or screenshots differently.

## Install

### Use a prebuilt binary

Sign in to GitHub and open the [CI runs for main](https://github.com/nhosoya/firetv-cli/actions/workflows/ci.yml?query=branch%3Amain+event%3Apush). Choose the latest run with a successful Ubuntu job. Download **firetv-binaries** under **Artifacts**, unzip it, and open a terminal in the extracted directory. You don't need Go or Git.

Alternatively, use the authenticated GitHub CLI. Replace `RUN_ID` with the number after `/runs/` in the run URL.

```sh
gh run download RUN_ID -R nhosoya/firetv-cli -n firetv-binaries -D firetv-binaries
cd firetv-binaries
```

Verify that all checksums pass before installing. The example uses an Apple Silicon Mac. Substitute the filename for your system in the `install` command. On Linux you can also run `sha256sum -c SHA256SUMS` to verify the files.

| System (`uname -sm`) | File |
|---|---|
| macOS (`Darwin arm64`) | `firetv-darwin-arm64` |
| macOS (`Darwin x86_64`) | `firetv-darwin-amd64` |
| Linux (`Linux x86_64`) | `firetv-linux-amd64` |
| Linux (`Linux aarch64`) | `firetv-linux-arm64` |

```sh
shasum -a 256 -c SHA256SUMS
mkdir -p "$HOME/.local/bin"
install -m 755 firetv-darwin-arm64 "$HOME/.local/bin/firetv"
export PATH="$HOME/.local/bin:$PATH"
firetv --help
```

Add the `export` line to your shell profile to keep the command on PATH. CI artifacts expire. The macOS binaries are not notarized by Apple. If macOS blocks execution, build from source.

### Build from source

With Git and [Go](go.mod) installed, build from source on macOS or Linux.

```sh
git clone https://github.com/nhosoya/firetv-cli.git
cd firetv-cli
go build -o bin/firetv ./cmd/firetv
export PATH="$PWD/bin:$PATH"
firetv --help
```

The PATH change lasts for this shell. For a persistent install, run `go install ./cmd/firetv` and add your Go binary directory to PATH. If you use mise, see [Development](#development).

## Connect to your TV

1. Install [Android SDK Platform-Tools](https://developer.android.com/tools/releases/platform-tools). On macOS with Homebrew, run `brew install --cask android-platform-tools`.
2. Enable ADB debugging on a Fire TV you own. Connect the computer and TV to the same trusted network.
3. Replace the placeholder below with the TV's private IPv4 address and ADB port. Approve the computer on the TV if prompted, then rerun `firetv connect`.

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
| `firetv overview` | Status plus power, volume and the app alias when known |
| `firetv focus` / `firetv ui` | Focused element or visible UI labels and selection |
| `firetv screenshot` / `firetv inspect` | Temporary PNG path and status. Inspect also collects UI data. |

UI and image capture can take several seconds. Use `--timings` to see the cost of individual ADB calls. For example, with [jq](https://jqlang.org/) installed, try `firetv overview --timings | jq '{power, package, volume, elapsed_ms}'`.

**Panasonic VIERA** supports additional observations. `firetv broadcast` reads a transient program banner and may return `null`. `firetv ui` can read visible recording rows. Live TV and recordings may return empty screenshots. In that case, check `ui` and `image_error` in the inspect result.

## Send commands

The following examples change the TV screen. Run them individually when the TV is available.

```sh
firetv home --after app
firetv launch youtube --wait 2 --after status
```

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

## Automate safely

- Read JSON from stdout. Exit code `0` means success, `1` means execution or observation failed, and `2` means invalid syntax. Syntax errors go to stderr.
- Check `delivery` separately from `ok`. A key can be sent even if the following observation fails. On timeout or `unknown` delivery, read the current state before deciding whether to retry.
- Sequences stop at the first error. Earlier actions remain in effect. Read `steps` and either `final` or the one-based `final_step` reference. End a sequence before a decision that depends on what is selected.
- Keep target addresses, viewing data and screenshots private. Delete temporary images when finished.

## Development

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
