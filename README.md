<img src="Icon/AppIcon.png" width="128" alt="">

# Agent Suitcase

Run your work and personal Claude and ChatGPT apps at the same time on one Mac.

Each suitcase is one account or role, such as work. It holds Claude, ChatGPT, or both. Each app has its own login, memory, and settings.

**[Download for Mac](https://github.com/gianfrancopiana/agent-suitcase/releases/latest/download/Agent-Suitcase.dmg)** (macOS 14 or later)

Do the setup in the window, or select "Copy prompt" and let Claude Code or Codex do it.

> Unofficial. Anthropic and OpenAI do not make, support, or endorse it.

## Know before you start

- A background item sends each login to the right Claude app. If macOS opens an app with the wrong account, it quits the app and opens it correctly. Text that you did not send can be lost. It is on while you have an app that you added, and it goes away when you remove the last one.
- A second ChatGPT needs the ChatGPT app with Codex. OpenAI does not document this use, so an update can break it.
- Suitcases are not a security boundary. An agent in one can read the files of another if its permissions allow it.
- Do not use this tool to avoid usage limits or to share an account.

## Command

The app contains the `suitcase` command. To use it, add this line to `~/.zshrc`:

```bash
alias suitcase="'/Applications/Agent Suitcase.app/Contents/Helpers/suitcase'"
```

For example, `suitcase run work claude` starts Claude Code with your work account. `suitcase --help` shows the rest.

## Uninstall

1. If your agents manage your suitcases, run `suitcase skill uninstall`.
2. In the window, remove each suitcase that you added. If you added an app next to an original app, run `suitcase remove <suitcase> --app <app>` for it. This also removes the background item, and keeps your data.
3. Move the app to the Trash.

## Build

With Xcode 26 or later, run `Scripts/build-app.sh`. This build does not update itself.

## License

[MIT](LICENSE). It does not cover the Claude and ChatGPT logos in `site`, which belong to Anthropic and OpenAI, or the Geist font, which has [its own license](site/font/LICENSE.txt).
