# gemini-cli-installer

> A proper native installer for Google's Gemini CLI — no npm required.

A single-script installer and self-updating wrapper for the [Google Gemini CLI](https://github.com/google-gemini/gemini-cli) on Linux and macOS.

## Quick Install

```sh
curl -fsSL https://raw.githubusercontent.com/welidev/gemini-cli-installer/main/gemini-installer.sh | sh
```

That's it. One line, zero dependencies beyond `curl`, `jq`, and a JavaScript runtime.

## What It Does

- **Fetches** the latest Gemini CLI release from GitHub
- **Detects** the best available JS runtime (Bun preferred for ~2x faster startup, Node.js as fallback)
- **Installs** `gemini-real.js` to `/usr/local/bin` (falls back to `~/.local/bin` if not writable)
- **Wraps** the real bundle so it can check for updates on every run
- **Updates** itself — configurable as automatic, prompted, or never

## Runtime Support

The installer supports two JavaScript runtimes:

| Runtime | Startup | Notes |
|---------|---------|-------|
| **Bun** (preferred) | ~3-5s | ~2x faster startup; auto-detected if installed |
| **Node.js** (>=20) | ~5-11s | Reliable fallback; required minimum version 20 |

If neither is found, the installer aborts with tailored install instructions for your system's package manager.

You can force a specific runtime with the `GEMINI_RUNTIME` environment variable:

```sh
GEMINI_RUNTIME=node gemini
```

## Usage

```sh
# Install or update
./gemini-installer.sh install [--force] [--yes]

# Uninstall
./gemini-installer.sh uninstall [--yes]

# Show help
./gemini-installer.sh --help
```

### Options

| Flag | Description |
|------|-------------|
| `--force`, `-f` | Re-install even if already up to date |
| `--yes`, `-y` | Skip confirmation prompts |
| `--help`, `-h` | Show usage information |

## Configuration

After installation a config file is created at `/etc/gemini-wrapper/config` (system-wide) or `~/.config/gemini-wrapper/config` (per-user). You can also set these via environment variables:

| Variable | Values | Default | Description |
|----------|--------|---------|-------------|
| `INSTALL_DIR` | any path | `/usr/local/bin` | Where to place the files |
| `GEMINI_RUNTIME` | `bun` \| `node` | auto-detect | JavaScript runtime to use |
| `GEMINI_UPDATE_MODE` | `auto` \| `prompt` \| `never` | `prompt` | How updates are handled |
| `GEMINI_UPDATE_INTERVAL` | `always` \| `<N><unit>` | `24h` | How often to check for updates |

Interval examples: `30m`, `12h`, `7d`, `1w`, `always`.

## Requirements

- Linux or macOS
- `bun` or `node` (>= 20)
- `curl` or `wget`
- `jq`
- `sudo` (only if installing to a privileged directory)

## License

MIT
