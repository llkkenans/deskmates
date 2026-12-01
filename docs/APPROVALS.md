# Approvals: how they behave in practice

Observed on 2026-12-01 with Claude Code in its default ("manual") permission mode,
Deskmates hooks installed, the studio hidden (card under the menu bar icon).

## What happens when Claude asks for permission

- Claude Code fires `PermissionRequest`. The terminal **also** shows its own dialog
  ("Do you want to proceed? 1. Yes …") at the same time. Both stay open side by side.
- **Whichever answers first wins.**
  - Allow in Deskmates: the command runs and the terminal dialog goes away.
  - Deny in Deskmates: Claude shows "Denied by PermissionRequest hook" with the reason I typed,
    and tells me it did not run the command.
  - ⌥⌘Y / ⌥⌘N with the terminal focused: same as clicking Allow / Deny on the card.
  - Answering in the terminal: the command runs. The card clears when the next event arrives
    (`PostToolUse`, matched by tool name + input because `PermissionRequest` has no
    `tool_use_id`). The waiting helper is released with "no decision" and exits.
    Measured: the card cleared within 1 ms of `PostToolUse`.
- "Terminal" on the card brings the agent's terminal app to the front.

## When no card appears

Claude only fires `PermissionRequest` when it would ask. No card appears when:

- the session is in "accept edits" mode and the command is a simple file operation in the
  project (`touch`, `mkdir`, …);
- the session is in auto or bypass mode;
- the command matches an allow rule in settings.

Use Shift+Tab in Claude Code to return to the default mode.

## Safety rules (unchanged)

- Deskmates never answers on its own. Released requests get "none", which means the terminal
  dialog decides.
- If Deskmates is not running, crashes or times out, the helper prints nothing and exits 0;
  the terminal dialog works as usual.
- Allow has no keyboard shortcut on the card (Return in the reason field means Deny). For
  `rm`, `sudo`, `curl … | sh` and `git push --force`, Allow is shown in red, never prominent.

## Not yet verified

- Codex CLI (`/hooks` trust needed; Codex is not installed on the test Mac right now).
- Notifications while the studio is hidden (depends on the macOS permission answer).
