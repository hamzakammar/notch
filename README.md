# Notch

A personal fork of [boring.notch](https://github.com/TheBoredTeam/boring.notch) that adds a **per-app volume mixer** to the notch and the menu bar.

[Watch the demo video](demo/mixer-demo.mp4)

![Notch mixer](demo/mixer-demo-poster.png)

## What it adds

- **Mixer tab in the notch.** Turn each app's volume up or down, or mute it, on its own.
- **Mixer in the menu bar.** The same controls under the slider icon.
- **Only apps making sound.** An app shows up while it plays and leaves a few seconds after it stops.
- Everything else from boring.notch: music controls, calendar, file shelf and HUD replacement.

## Download

1. Download `Notch.zip` from the [latest release](https://github.com/shamsharoon/notch/releases/latest).
2. Unzip it and drag **Notch** into your Applications folder.
3. Open Notch. macOS says it can't verify the developer, because this app isn't signed with a paid Apple developer account. Click **Done**.
4. Open **System Settings → Privacy & Security**, scroll down, and click **Open Anyway** next to Notch. You only do this once.
5. The first time you move a mixer slider, macOS asks for **System Audio Recording** permission. Allow it. Notch only changes each app's volume. It never records, saves or sends your audio.

Needs macOS 14.2 or newer. Works on Apple-chip and Intel Macs.

If you already run boring.notch, quit it first so the two don't fight over the notch.

## Build it yourself

Open `boringNotch.xcodeproj` in Xcode and run the `boringNotch` scheme. The personal features are off the upstream files as much as possible: new code is in `boringNotch/Personal/`, and that folder is its own synchronized group in the Xcode project.

## Personal features

Build and install without opening Xcode. Xcode has to be installed, and it can stay closed. If `xcodebuild` says only the Command Line Tools are selected, point it at Xcode once:

```bash
sudo xcode-select -s /Applications/Xcode.app
```

Then, from this repo:

```bash
./scripts/install-personal.sh
```

That builds the Release app and signs it with a self-signed `Notch Personal Local` certificate in the login keychain, so Accessibility keeps trusting the same designated requirement across rebuilds. The XPC helper is signed first, then the app. If the certificate cannot be created, the script falls back to an ad-hoc signature and says so. It quits a running Notch and copies `Notch.app` to `/Applications` (or `~/Applications` if that folder is not writable). After a `git pull`, run the same command again. Add `--login` to register a login item:

```bash
./scripts/install-personal.sh --login
```

If System Settings still lists Notch as allowed but the HUD does not replace, clear the stale grant. The bundle id is `local.notch`. `AXIsProcessTrusted()` runs in the XPC helper, `local.notch.XPCHelper`:

```bash
./scripts/install-personal.sh --reset-accessibility
```

Notch has no Dock icon. Open Settings or Quit from the menu bar slider, or right-click the notch. Settings still comes to the front.

Each feature has a switch under **Settings → Personal**. The **Today** tab holds the detail. The closed notch stays its normal width. A short status can sit in that footprint, and only in the last few minutes before a prayer or while a prayer window is closing. It does not grow into the menu bar.

The open notch shows one prayer: `Asr in 28m`, or `Asr 2:29 · free at 3:10` when the first free gap of at least 10 minutes starts after the adhan. Shorter gaps are skipped. Those times are stored in `~/Library/Application Support/Notch/prayer-slots.json` and drive the countdown. The full day is under Settings → Personal, not on the notch. One **Prayed** button appears while that prayer's window is open. At the time to pray, and again if **Prayed** was not tapped before the window closes, the notch pulses and opens briefly. There is no sound. Focus does not pause or end. The closed notch stays its normal width.

### Agent status and context

Notch reads a local file and a loopback endpoint. Neither leaves the Mac.

- File: `~/Library/Application Support/Notch/agents.json`
- `POST http://127.0.0.1:17341/v1/agent` with one agent, or `POST /v1/status` with `{"agents":[...]}`. `GET /v1/status` returns the current list. The port is in Settings. The listener is bound to loopback.

An agent record looks like this:

```json
{
  "id": "claude:abc123",
  "name": "Claude Code",
  "state": "working",
  "summary": "Read MixerView.swift",
  "updatedAt": "2026-11-30T23:00:00Z",
  "context": [
    {"kind": "file", "label": "/path/MixerView.swift"},
    {"kind": "search", "label": "NotchViews"},
    {"kind": "tool", "label": "Read"},
    {"kind": "source", "label": "https://example.com"}
  ]
}
```

`state` is `working`, `waiting` (input or approval), or `done`. Notch notifies on a change to `waiting` or `done`. Opening the notch shows that agent's context. Shell commands are not stored, only the tool name, so a command that contains a secret is not written into the file.

On launch, Notch copies `notch-agent-hook.py` to `~/Library/Application Support/Notch/`. Point the hooks at that copy. The script reads the event JSON on stdin, updates the file, and POSTs to the loopback port. It prints nothing on stdout.

Claude Code, in `~/.claude/settings.json` (add these next to any hooks you already have):

```json
{
  "hooks": {
    "UserPromptSubmit": [
      {"hooks": [{"type": "command", "command": "python3 \"$HOME/Library/Application Support/Notch/notch-agent-hook.py\" --agent claude --name \"Claude Code\" --state working"}]}
    ],
    "PreToolUse": [
      {"hooks": [{"type": "command", "command": "python3 \"$HOME/Library/Application Support/Notch/notch-agent-hook.py\" --agent claude --name \"Claude Code\" --state working"}]}
    ],
    "Notification": [
      {"hooks": [{"type": "command", "command": "python3 \"$HOME/Library/Application Support/Notch/notch-agent-hook.py\" --agent claude --name \"Claude Code\" --state waiting"}]}
    ],
    "Stop": [
      {"hooks": [{"type": "command", "command": "python3 \"$HOME/Library/Application Support/Notch/notch-agent-hook.py\" --agent claude --name \"Claude Code\" --state done"}]}
    ]
  }
}
```

`Notification` is Claude Code's "needs you" event (permission or input). `Stop` is the turn finishing. Hook names follow [Claude Code's hook guide](https://code.claude.com/docs/en/hooks-guide).

Cursor, in `~/.cursor/hooks.json` (this file is not read by cloud agents; those only see a project's `.cursor/hooks.json`):

```json
{
  "version": 1,
  "hooks": {
    "beforeSubmitPrompt": [
      {"command": "python3 \"/Users/YOU/Library/Application Support/Notch/notch-agent-hook.py\" --agent cursor --name \"Cursor\" --state working"}
    ],
    "preToolUse": [
      {"command": "python3 \"/Users/YOU/Library/Application Support/Notch/notch-agent-hook.py\" --agent cursor --name \"Cursor\" --state working"}
    ],
    "beforeReadFile": [
      {"command": "python3 \"/Users/YOU/Library/Application Support/Notch/notch-agent-hook.py\" --agent cursor --name \"Cursor\" --state working"}
    ],
    "stop": [
      {"command": "python3 \"/Users/YOU/Library/Application Support/Notch/notch-agent-hook.py\" --agent cursor --name \"Cursor\" --state done"}
    ]
  }
}
```

Cursor's documented hooks do not include a separate "waiting for approval" event. `stop` is done, and the tool hooks are working. To mark Cursor as waiting, POST `state: "waiting"` yourself, or add the same command on a hook you know fires for that prompt. Hook names follow [Cursor's hook docs](https://cursor.com/docs/hooks).

Any other local agent can POST the same JSON. Replace `YOU` with your home directory. Two sessions stay separate because the hook appends the session id to the agent id.

### Prayer times

Default location is Kitchener-Waterloo, latitude `43.4516`, longitude `-80.4925`, calculation method ISNA (Aladhan method id 2). Times come from:

`https://api.aladhan.com/v1/calendar/<year>/<month>?latitude=…&longitude=…&method=2`

That URL was checked on 2026-11-30. The city lookup `timingsByCity?city=Kitchener&country=Canada` returned a placeholder latitude (`8.8888888`) the same day, so the app sends coordinates and does not use the city name. The month is saved under `~/Library/Application Support/Notch/prayer-cache.json` and reused offline. Turn on **Use manual times** to ignore the API and type Fajr, Dhuhr, Asr, Maghrib and Isha (`HH:mm`). Those times repeat every day.

**Jumu'ah** is a Friday reminder, separate from Dhuhr. `13:30` in Settings is a placeholder, not a masjid's published time. Set the time and how many minutes before you want the notification.

### HQ deadline

The notch shows the **first task** from HQ's Today view: title and deadline. The Today tab also shows that task's `next_action`, and the next block or event when the same response includes one.

HQ's server defaults to `https://hq.hamzaammar.ca`. Notch calls `GET /api/views/today` and sends `Authorization: Bearer` with the key you save in **Settings → Personal**. The key goes to the login Keychain (`local.notch` / `hq-api-key`), with no keychain access group. It is not written into settings or the repo. If the Keychain refuses the save, Notch writes the same key to `~/Library/Application Support/Notch/hq-api-key` (mode 0600) and the status line shows the Keychain's OSStatus code and message. Save the key, then **Check now**. The line under that button, and the Today tab, say what happened: missing key, rejected key, or the task.

`/api/views/today` returns `{date, tasks, blocks, events}`. Tasks are in your order and include `id`, `title`, `status`, `priority`, `deadline`, `next_action`, and `progress`. `deadline` may be null. The last good task is cached in `hq-today.json` when a later request fails. Change **HQ server** only if the server moves. The path stays `/api/views/today`.

### Focus and the site blocker

The moon button in the open notch, and **Start focus** on the Today tab, run a timer (25 minutes unless you change it). While it runs, the helper blocks the domains in Settings for the whole Mac, not one browser.

The first time, macOS asks for an administrator password. That installs `local.notch.focus`, a launch daemon. The password dialog is the system one (`do shell script … with administrator privileges`). Cancelling it blocks nothing. After that, start and stop do not ask again.

This personal build turns the App Sandbox **off**. A sandboxed app cannot run that password dialog, so the helper never installed and focus did nothing. Quit any sandboxed copy and run this build. If the dialog still does not appear, Settings shows the AppleScript error and this command (the script path is the one Notch copied out of the app):

```bash
sudo python3 "$HOME/Library/Application Support/Notch/notch-focus-helper.py" install --user "$USER"
python3 "$HOME/Library/Application Support/Notch/notch-focus-helper.py" status
```

`status` needs no root. It prints whether the token, the launch daemon plist, the hosts block, and the helper on `127.0.0.1:17342` are in place. **Check focus helper** in Settings runs the same check. The build copies both scripts into the app with a Run Script phase, so Xcode does not try to compile the Python. That phase lists the two scripts as inputs and the copies inside the app as outputs, which is what Xcode's script sandbox allows.

The helper (`boringNotch/Personal/notch-focus-helper.py`):

- listens only on `127.0.0.1:17342`, and checks a token in `~/Library/Application Support/Notch/focus-token` (mode 0600, not in git)
- adds a marked block to `/etc/hosts` (`# BEGIN notch-focus` … `# END notch-focus`) and removes only that block
- resolves the names with DNS (not `/etc/hosts`, so a previous block cannot poison the lookup) and loads a pf anchor `com.apple/notch.focus`. `pfctl -E` turns the packet filter on if it was off, and `pfctl -X` drops that reference when focus ends, so a filter that was already on stays on
- does not rewrite the rest of `/etc/pf.conf`. It uses the stock `anchor "com.apple/*"` line. If that line is missing, names are still added to `/etc/hosts` and pf is skipped
- watches Notch's pid and clears the block within a couple of seconds if the app crashes or is force-quit
- clears again on the next launch, and when the daemon itself starts and the pid is gone (including after a reboot)

**End focus**, **Quit**, or a crash all remove the block. Quitting also puts back any app volumes focus had muted. If the app is killed, those volumes are restored the next time it launches, before the mixer starts. Shared CDN addresses can affect other sites that use the same IPs; that limit is inherent in blocking by address.

**Remove focus blocker…** in Settings asks for the password once and uninstalls the daemon, the token, and any leftover block.

One domain per line. Wildcards are not accepted. The starting list is Instagram, LinkedIn, and X/Twitter, including the common hosts (`instagram.com`, `cdninstagram.com`, `linkedin.com`, `licdn.com`, `twitter.com`, `x.com`, `t.co`, `twimg.com`, and the `www` / `mobile` names).

**Mute apps while focusing** takes bundle IDs, one per line (for example `com.tinyspeck.slackmacgap`). Focus mutes them through the existing mixer and restores the previous volume when focus ends.

### What was tested, and what was not

Tested on this Linux checkout, without Xcode:

- `python3 boringNotch/Personal/notch-focus-helper.py self-test` checks domain rejection (newlines, wildcards, single labels), hosts-block insert and exact removal, private-address rejection, pf rule text, a crafted DNS packet, and a live lookup of `example.com`.
- `python3 boringNotch/Personal/notch-agent-hook.py --self-test` checks that a Read event stores the file, a shell command's text is not stored, and a later `done` event keeps the context.

Not tested, because this machine cannot build or run the macOS app:

- The Xcode build, the notch UI, notifications, the Aladhan call from the app, Keychain access, the administrator password dialog, `/etc/hosts`, `pfctl`, and the launch daemon.
- Ear checks for the mixer, including mute-during-focus.

On your Mac:

```bash
python3 boringNotch/Personal/notch-focus-helper.py self-test
python3 boringNotch/Personal/notch-agent-hook.py --self-test
swiftc boringNotch/Personal/PrayerMath.swift boringNotch/Personal/HQTaskParse.swift \
  boringNotch/Personal/PrayerPlan.swift boringNotch/Personal/AgentFeed.swift \
  boringNotch/Personal/FocusRules.swift boringNotch/Personal/LocalSecretFile.swift \
  scripts/personal-logic-tests.swift -o /tmp/personal-logic-tests && /tmp/personal-logic-tests
```

Then install with `./scripts/install-personal.sh` (full Xcode, which can stay closed) and run that new app, not an older sandboxed one. In **Settings → Personal**, save the HQ key and press **Check now**: the line should name the first Today task, or say the key was rejected. Press **Start focus**: macOS should ask for your password, then Instagram, LinkedIn, and X should fail to load. **End focus** should bring them back. `python3 "$HOME/Library/Application Support/Notch/notch-focus-helper.py" status` should say the helper is running while focus is on, and that the block is not active after it ends. Force-quit once during focus and confirm the sites unblock within a few seconds.

## Credit and license

Built on [boring.notch](https://github.com/TheBoredTeam/boring.notch) by TheBoredTeam and its contributors. The original README is in [docs/UPSTREAM-README.md](docs/UPSTREAM-README.md).

Licensed under GPL-3.0, the same as boring.notch. See [LICENSE](LICENSE).
