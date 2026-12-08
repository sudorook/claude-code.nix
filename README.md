# Claude Code on NixOS

A NixOS module that installs [Claude Code](https://code.claude.com/docs) with
language servers, formatters, linters, static analyzers and debuggers on its
`PATH`, plus a user configuration for `~/.claude` (settings, theme, and a local
LSP plugin).

Covers C, C++, CMake, Rust, Python, R, Bash, Lua, Nix, HTML/CSS, JSON,
JavaScript/TypeScript, Ruby, TOML, YAML, GitHub/GitLab CI and
Dockerfile/Containerfile.

Claude Code is configured to sign in with a Claude subscription (Pro/Max).

## Layout

| Path                           | Purpose                                                                                                                                                                          |
| ------------------------------ | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `default.nix`                  | NixOS module `programs.claude-code`; import the repo folder                                                                                                                      |
| `module/`                      | what the module installs:                                                                                                                                                        |
| `module/managed-settings.json` | security policy; installed as `/etc/claude-code/managed-settings.json`                                                                                                           |
| `module/ask-rules.json`        | commands that always ask; the launcher passes them per project                                                                                                                   |
| `module/*.sh`                  | the launcher scripts (`sandbox-guard.sh`, `project-sources.sh`, `settings-notice.sh`), `claude-approve` (`approve-settings.sh`), the language-server sandbox and the format hook |
| `config/`                      | everything that goes to `~/.claude/`, laid out the same way:                                                                                                                     |
| `config/settings.json`         | preferences and plugins                                                                                                                                                          |
| `config/CLAUDE.md`             | instructions for every session (commit style)                                                                                                                                    |
| `config/themes/nightfox.json`  | the Nightfox theme                                                                                                                                                               |
| `config/skills/`               | skills: `commit-dates`                                                                                                                                                           |
| `config/marketplace/`          | local plugin marketplace `local-plugins` with the `lsp-servers` plugin                                                                                                                  |
| `install.sh`                   | copies `config/` into `~/.claude`; `--reset` also removes what the repo doesn't ship                                                                                             |
| `docs/`                        | reference documentation, listed at the end of this page                                                                                                                          |
| `tests/`                       | checks for the sandboxes and the policy; run them in a normal terminal                                                                                                           |

## 1. Install the package (NixOS)

```nix
{
  imports = [ /path/to/claude-code ];
  programs.claude-code.enable = true;
}
```

Then rebuild (`sudo nixos-rebuild switch`) and check with `claude --version`.

`claude-code` is unfree; the module allows it for you. See
[Unfree license](docs/configuration.md#unfree-license) if the build still refuses.

## 2. Deploy the user configuration

**Rebuild first.** The permission rules are in the managed policy and the
launcher that `nixos-rebuild` installs, not in `settings.json`. `settings.json` repeats only the
`sandbox` block, so that booting an older NixOS generation without the policy
file doesn't leave Claude unsandboxed. Keep the two blocks in step.

In your own terminal (Claude's Bash can't write to `~/.claude`):

```sh
./install.sh                    # add and update the files listed above
./install.sh --reset            # also move out config the repo doesn't ship
./install.sh --reset --dry-run  # only show what a reset would change
```

Every file the script replaces or removes goes to `~/.claude-backups/<date-time>/`
first. It never touches credentials, transcripts, memory, history, plugin caches,
skills synced from your claude.ai account (`skills/synced/`), hidden files such
as `skills/.trash`, `approved-settings` or `allowed-domains.json`. `--reset` moves out user-level
`settings.local.json`, `keybindings.json`, and any `commands`,
`agents`, `hooks`, `output-styles`, `rules`, `workflows`, `routines`, skills or
marketplace files the repo doesn't have. Restart Claude afterwards.

The files are copied, not symlinked from the Nix store, because Claude Code
writes to `~/.claude/settings.json` itself (`/model`, `/config`, "don't ask
again" permission answers, plugin installs). Treat `config/` as the
reference: `./install.sh --dry-run` shows what has drifted, and a change you want to
keep goes into the repo first. The marketplace path in `settings.json` is set to
your home folder on install.

Skills in `config/skills/` are invoked by name. `/commit-dates <start> [workday] [max N/day]`
sets the author and committer dates of the commits Claude makes for the rest
of the session; `/commit-dates off` stops it.

## 3. First run

1. Run `claude` and sign in with your Claude subscription account.
   `forceLoginMethod: "claudeai"` hides the Console/API-key login. Check the
   account with `/status`.
2. Install the LSP plugins. `enabledPlugins` in `settings.json` only declares
   them:

   ```sh
   claude plugin install clangd-lsp@claude-plugins-official
   claude plugin install pyright-lsp@claude-plugins-official
   claude plugin install rust-analyzer-lsp@claude-plugins-official
   claude plugin install lua-lsp@claude-plugins-official
   claude plugin install typescript-lsp@claude-plugins-official
   claude plugin install ruby-lsp@claude-plugins-official
   claude plugin install lsp-servers@local-plugins
   ```

   If `claude-plugins-official` is reported missing, run
   `claude plugin marketplace add anthropics/claude-plugins-official` first.

3. Start a new session and open `/plugin` and check the **Errors** tab. It
   should be empty.

## Everyday use

- **Per-project settings**: a project's network sites (`"@rust"`, `"@npm"`, …)
  and allow rules go in its `.claude/settings.local.json`. Run `claude-approve`
  there in your own terminal, then restart Claude. See [Third-party
  projects](docs/third-party-projects.md#approving-a-projects-settings) and
  [Sandboxing](docs/sandbox.md#allowing-sites-in-a-project).
- **Sessions start in plan mode** (`permissions.defaultMode: "plan"`). Claude
  reads and explores but doesn't edit. It writes its plan to `.plans/` in the
  project (`plansDirectory`) and asks for approval. When you approve, you choose
  whether edits are auto-accepted or reviewed one by one. `Shift+Tab` cycles
  permission modes at any time. To start in normal mode instead:
  `claude --permission-mode default`. Since 2.1.283, Claude Code's built-in
  default is auto mode, and it asks once whether to change your default to auto.
  Decline to keep starting in plan mode.
- **Exploration** is handled by Claude Code's built-in subagents (Explore,
  Plan). There are no custom agents.
- Useful commands: `/model`, `/effort`, `/context`, `/compact`, `/permissions`,
  `/plugin`, `/theme`, `/config`, `/doctor`. You can also run `claude doctor`
  from the shell.
- Add `.plans/` to your global gitignore if you don't want plans committed.

### What a change needs

| You change                                                                                                                                                    | Then                                             |
| ------------------------------------------------------------------------------------------------------------------------------------------------------------- | ------------------------------------------------ |
| Anything in `module/` (policy, ask rules, launcher scripts, proxy), the module's options (`tools`, `networkPresets`, `openNetwork`, …), Claude Code's version | `sudo nixos-rebuild switch`, then restart Claude |
| Anything in `config/` (`settings.json`, `CLAUDE.md`, themes, skills, the marketplace)                                                                         | `./install.sh`, then restart Claude              |
| `~/.claude/allowed-domains.json`, a project's `.claude/settings*.json` or `CLAUDE.md`, `claude-approve` or `claude-approve --revoke`                          | restart Claude in that project                   |
| `/model`, `/theme`, `/color`, `/permissions`, a "don't ask again" answer                                                                                      | nothing: it applies at once                      |

Project settings are checked only when Claude starts. Claude Code may pick up
a change made during a session (an edit, a `git pull`) without that check, so
restart Claude after one.

## More documentation

| Page                                                 | Contents                                                                                                          |
| ---------------------------------------------------- | ----------------------------------------------------------------------------------------------------------------- |
| [Third-party projects](docs/third-party-projects.md) | **Read before opening code you don't trust**: what a repository can configure, and what the sandboxes don't cover |
| [Configuration](docs/configuration.md)               | module options, bundled tools, what the wrapper does                                                              |
| [Permissions](docs/permissions.md)                   | what is allowed, denied or asked; formatting on edit                                                              |
| [Sandboxing](docs/sandbox.md)                        | what Bash can reach, and how to allow package downloads                                                           |
| [Language servers](docs/language-servers.md)         | which servers run, their sandbox, adding one                                                                      |
| [Troubleshooting](docs/troubleshooting.md)           | known errors and fixes                                                                                            |
