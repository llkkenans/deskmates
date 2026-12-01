# Installing Deskmates

Deskmates is not notarized (it is signed "ad-hoc", without a paid Apple developer account).
macOS therefore blocks it the first time. You only need to allow it once.

## 1. Copy the app

1. Open `Deskmates-<version>.dmg`.
2. Drag **Deskmates** onto **Applications**.
3. Eject the disk image.

Run Deskmates from `/Applications`. "Launch at login" and the hook helper expect it there.

## 2. Allow it once (macOS 15 and later)

On macOS 15+ Control-click > Open no longer skips this check. Use System Settings:

1. Double-click **Deskmates** in Applications. macOS says it cannot verify the app.
   Click **Done** (not "Move to Trash").
2. Open **System Settings > Privacy & Security**.
3. Scroll to **Security**. Next to the message that Deskmates was blocked, click **Open Anyway**.
4. Confirm with your password or Touch ID, then click **Open Anyway** once more.

From then on Deskmates opens normally. After an update you may need to do this again.

## 3. First run

- The Deskmates face appears in the menu bar (no Dock icon unless you turn it on in Settings).
- Open **Settings > Agents** and click **Install Hooks…** for Claude Code and/or Codex.
  You see the exact change to `~/.claude/settings.json` / `~/.codex/hooks.json` before
  anything is written, and a backup is kept.
- Codex only: run `/hooks` in Codex once and trust the Deskmates hooks.
- Restart running agent sessions so they pick up the hooks.

## Permissions Deskmates may ask for

| When | Prompt | Why |
|---|---|---|
| First approval while the studio is hidden | Notifications | To tell you an agent is waiting. Optional. |
| Turning on Launch at login | "Login Item Added" notice | macOS reports new login items. |

Deskmates never needs Accessibility, Screen Recording, Full Disk Access or Keychain access.

## Uninstall

1. Settings > Agents > **Remove…** for each agent (removes only Deskmates' hook entries).
2. Quit Deskmates and drag it to the Trash.
3. Optional: delete `~/Library/Application Support/Deskmates` (stats, characters, helper).
