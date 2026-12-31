---
name: suitcase
description: Manage Agent Suitcase, the `suitcase` command that runs separate Claude and ChatGPT app instances for work and personal accounts on one Mac. Use when the user wants to add an account or a second Claude or ChatGPT app, use a different account with `claude` or `codex` in the terminal, or check, open, rename or remove a suitcase or profile, change its icon, choose what it shares (skills, CLAUDE.md, settings), or find out why a profile looks wrong, opens the wrong account, or misses a skill.
---

# Agent Suitcase

Each suitcase is one account or role, such as work. It holds Claude, ChatGPT, or both. Each app has its own login, chats and memory. Use the `suitcase` command for every change. Do not edit its registry, its links or the launcher apps by hand.

If the shell does not find `suitcase`, use the full path of the one in the app: `"/Applications/Agent Suitcase.app/Contents/Helpers/suitcase"`. The app can also be in `~/Applications`. If it is in neither folder, find it with `mdfind 'kMDItemCFBundleIdentifier == "com.agentsuitcase.app"'`.

## Before you change something

1. Run `suitcase status --json` to get the ID, label and health of each suitcase.
2. If the user did not name a suitcase clearly, ask which one they mean.
3. Run the command with `--dry-run` if it has that flag, and tell the user what will change.
4. Make the change only if the user asked for it. A finding from `doctor` is not a request.
5. Run `suitcase status` again and report the result.

For the exact options, run `suitcase <command> --help`.

## Tasks

| The user wants to | Command |
| --- | --- |
| See if everything is healthy | `suitcase status` |
| Know what is wrong | `suitcase doctor` |
| Repair missing or broken links | `suitcase doctor --fix --dry-run`, then `suitcase doctor --fix` |
| Register instances that already exist | `suitcase adopt --dry-run`, then `suitcase adopt --yes` |
| Create a suitcase for one more account | `suitcase add "Second Job" --dry-run`, then `suitcase add "Second Job"` |
| Create it with shared items or a color | `suitcase add "Second Job" --share skills --color green` |
| Add ChatGPT to a suitcase, or create one with it | `suitcase add "Second Job" --app chatgpt` |
| Move the default ChatGPT app to another suitcase | `suitcase adopt --chatgpt personal --dry-run`, then with `--yes` |
| Bring back a suitcase that was removed | `suitcase add "Second Job" --reuse-data` |
| Open a suitcase | `suitcase open personal`, or `suitcase open personal chatgpt` for one app |
| Use Claude Code in the terminal with a suitcase | `suitcase run personal claude`, or `suitcase run personal claude --continue` |
| Use Codex in the terminal with a suitcase | `suitcase run personal codex` |
| Change its name | `suitcase rename personal "Home"` |
| Put a color behind the original logo | `suitcase icon work --color blue` |
| Use any other color | `suitcase icon work --color "#7C3AED"` |
| Make the icon dark | `suitcase icon work --dark`, or `suitcase icon work --dark --color green` for a green logo |
| Change its icon to a picture | `suitcase icon work ~/Pictures/me.png` |
| Share an item with the default suitcase | `suitcase rule work skills shared`, then `suitcase doctor --fix` |
| Keep an item separate | `suitcase rule work CLAUDE.md separate` |
| Update old launchers or make a deleted one again, if `doctor` reports it | `suitcase refresh --dry-run`, then `suitcase refresh` |
| Keep the correct data after a restart, or send each login to the correct Claude app | `suitcase watch on --dry-run`, then `suitcase watch on` |
| Remove a suitcase and keep its data | `suitcase remove work --dry-run`, then `suitcase remove work --yes` |
| Undo `suitcase adopt` for a suitcase, without a change to its apps or data | `suitcase forget work --dry-run`, then `suitcase forget work` |
| Remove one app from a suitcase | `suitcase remove work --app chatgpt --dry-run`, then with `--yes` |

To change the icon of one app only, add `--app claude` or `--app chatgpt` to `suitcase icon`.

## After you create a suitcase

`suitcase adopt` cannot know which account the default ChatGPT app has. If it says `(assumed)`, ask the user which suitcase is correct.

`suitcase add` shares nothing by default. Use `--share` only for the items that the user names.

The user must sign in. You cannot do it for them. Tell the user to do these steps:

1. Run `suitcase open <id>`, or open `Claude <Label>` or `ChatGPT <Label>` in `~/Applications`.
2. Before they approve the login, check the email address in the browser.
3. If the watch is on and two Claude apps are open, select the correct app in the dialog "Which Claude app gets this login?". Without the watch, quit the other instances of the app before you sign in.
4. Later, always open the suitcase with its launcher. The icon of the open app in the Dock can start it with the wrong data.

## In the terminal

`claude` and `codex` use their default folders, even if a different suitcase is open. If the shell sets `CLAUDE_CONFIG_DIR` or `CODEX_HOME`, they use that folder. `suitcase run <id>` always selects the named suitcase. It starts an interactive session, so tell the user to run it in their own terminal. Do not start it yourself, unless the user asks you to. Claude Code does not use the login of the Claude app, so the user must sign in the first time. Codex uses the login of the ChatGPT app.

## Rules

- `doctor --fix` repairs every suitcase, not only one. Show the user the full `--dry-run` list first.
- `suitcase watch on` installs a background item that starts at each login. Tell the user before you run it. Run it again after an update of `suitcase`.
- `status` and `doctor` exit with code 1 if they find a problem. That is a result, not a failure of the command.
- `--yes` skips the question that protects the user. Use it only after the user agrees to the exact change in chat.
- `suitcase remove --delete-data` also moves the chats, memory, settings and the login of the app to the Trash. The login of Claude Code normally stays in the macOS Keychain. The user can run `/logout` in Claude Code first. Use it only if the user asks to delete the data. Name the folders first.
- You possibly run inside one of these suitcases. Do not quit an app or remove a suitcase that is open. Ask the user to quit it.
- Only items of Claude Code can be shared.
- Sharing is a choice. A different CLAUDE.md or different settings in each suitcase is normal. Do not suggest that the user must share.
- If `doctor` says that files differ, show the difference and ask which version to keep. Do not choose for the user.
- The `separate` rule does not remove a link. If `doctor` says "Still linked", tell the user. Replace the link with a copy only if they agree.
- If a dry run or `doctor` says that a suitcase cannot open conversations, stop and tell the user before you change something.
- Do not read, copy or move login tokens between suitcases.
- Do not switch accounts to get around a usage limit.
