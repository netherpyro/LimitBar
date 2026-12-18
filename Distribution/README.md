# Installing LimitBar on another Mac

This package supports Apple Silicon Macs running macOS 14 or newer. It contains
the app and setup tools only. OAuth credentials, usage history, and other user
data are not included.

## Quick setup

1. Extract the archive and run the doctor:

   ```sh
   cd LimitBar-*-macOS-arm64
   ./doctor.sh
   ```

2. Copy the app into the user's Applications directory:

   ```sh
   mkdir -p "$HOME/Applications"
   ditto LimitBar.app "$HOME/Applications/LimitBar.app"
   codesign --verify --deep --strict "$HOME/Applications/LimitBar.app"
   ```

3. The app is signed but not notarized. First try opening it through Finder with
   Control-click → Open. If macOS still blocks it and the user confirms that the
   archive came from a trusted source, remove the quarantine attribute only from
   the installed copy:

   ```sh
   xattr -dr com.apple.quarantine "$HOME/Applications/LimitBar.app"
   open "$HOME/Applications/LimitBar.app"
   ```

   Do not disable Gatekeeper globally. If `codesign --verify` fails, stop and
   request a fresh archive.

## Claude

LimitBar does not read Claude credentials from macOS Keychain while polling. A
one-time import copies the selected account's OAuth credentials into a private
file with permissions set to `0600`.

For the main account:

```sh
claude auth login --claudeai
python3 install_claude_usage_credentials.py --profile main
```

For a separate Alt profile:

```sh
CLAUDE_CONFIG_DIR="$HOME/.claude-alt" claude auth login --claudeai
python3 install_claude_usage_credentials.py --profile alt
```

The import may trigger one macOS Keychain prompt. By default, it leaves the
original Keychain item intact so Claude CLI continues to work. Do not add
`--delete-keychain` unless Claude CLI has been configured with another login
method.

LimitBar reads the selected file from:

```text
~/Library/Application Support/LimitBar/Credentials/claude-main-usage-oauth.json
~/Library/Application Support/LimitBar/Credentials/claude-alt-usage-oauth.json
```

The file must be a regular file owned by the current user, not a symlink, with
permissions set to exactly `0600`. LimitBar refreshes expired access tokens with
the stored refresh token. If Anthropic revokes the OAuth session, repeat the login
and import steps.

If `claude` is not available, install the current Claude Code CLI through an
official distribution channel, then repeat this section. The macOS app does not
run on Linux; Linux credential storage is outside this package's qualification.

## Codex

LimitBar searches standard locations for Codex CLI and reads quota information
through the local `codex app-server` without invoking a model.

```sh
codex --version
codex login status
```

If Codex CLI or a Codex subscription is not available, the rest of the app still
works and the Codex section is shown as unavailable. Install and authenticate the
CLI later, then restart LimitBar or use Retry; the app does not need to be
reinstalled.

## Final verification

After installing Claude credentials, run:

```sh
./doctor.sh
open "$HOME/Applications/LimitBar.app"
```

Expected results:

- the app signature is valid;
- at least one Claude usage credential file is valid and has mode `0600`;
- normal LimitBar polling does not trigger Claude Keychain prompts;
- a missing Codex CLI affects only the Codex section.

The doctor does not print tokens, invoke models, modify Keychain, or install
dependencies.
