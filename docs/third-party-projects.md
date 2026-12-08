# What a repository can configure

A repository can ship its own `.claude/` settings, hooks, skills, agents,
plugins and MCP servers. Two layers limit them:

1. **The managed policy** outranks every other settings file and belongs to root.
   It blocks hooks and skill `allowed-tools` from anywhere else, keeps its deny
   rules above every other file, plugins from unknown marketplaces, and every MCP server that runs a
   local command. Only MCP servers on Anthropic's domains are allowed; add your
   own to `allowedMcpServers`.
2. **A check before launch** (`project-sources.sh`) covers what the policy
   can't override. `apiKeyHelper` and similar settings run commands outside the
   sandbox, `env` can set `PATH` or `BASH_ENV`, `sandbox` lists merge, and
   `permissions.allow` rules apply. If a project sets anything except a few
   harmless keys (ask and deny rules among them), Claude starts with
   `--setting-sources user`: none of the project's settings, skills, commands,
   agents or `CLAUDE.md` load, and the session opens with a warning. To load a
   project you've reviewed, approve its files (below), or start one session
   with `claude --setting-sources user,project,local`.

## Approving a project's settings

`claude-approve`, installed next to `claude`, works like `direnv allow`. Run it in
the project, in your own terminal:

1. It shows each of the project's `.claude/settings.json` and
   `settings.local.json`, in this folder and the folders above it.
2. You approve them all, or none.
3. Restart Claude in the project. The approved files load, and the session
   opens with "Approved with claude-approve: …".

An approval covers one whole file, as it was shown: its path and a SHA-256 of
its settings go in `~/.claude/approved-settings`. There's no approving single
settings. Any change to the settings, from a `git pull` or an edit, cancels the
approval, and the project is rejected again until you re-run `claude-approve`.
Two kinds of change don't count: reformatting, and added `Bash(...)` allow
rules that match no ask rule, which Claude Code writes there for each "don't
ask again" (see [Per-project rules](permissions.md#per-project-rules)).
`claude-approve --revoke` removes the approvals for the project's files.

What an approved file can and can't do:

- **Sandbox settings apply.** Network sites in `sandbox.network.allowedDomains`
  work too: Claude Code ignores a project's own sites while `strictAllowlist` is
  on, so the launcher passes them in itself. A `"*"` there opens the project to
  every site (see [Opening a project to every
  site](sandbox.md#opening-a-project-to-every-site)); `claude-approve` warns
  about it before you approve.
- **Some keys can never be approved,** because they run commands outside the
  sandbox or weaken it. `claude-approve` refuses a file that sets one:
  - `env`
  - `apiKeyHelper`, `otelHeadersHelper`, and the AWS and GCP credential
    helpers (`awsAuthRefresh`, `awsCredentialExport`, `gcpAuthRefresh`)
  - `statusLine`, `subagentStatusLine`, `fileSuggestion`
  - `sandbox.excludedCommands`, `sandbox.enableWeakerNestedSandbox`
  - any `sandbox.network` setting other than `allowedDomains`
- **Permission rules apply,** and an allow rule that matches an ask rule
  exactly stops that prompt in the project (see [Per-project
  rules](permissions.md#per-project-rules)). Rules that reach beyond the
  project can't be approved. The policy's deny rules always win.
- **Hooks still have no effect.** The managed policy accepts them only from
  itself.
- **Claude can't approve anything.** Its Bash commands can't write to
  `~/.claude`, `claude-approve` answers only on a real terminal, and the policy
  denies Claude's file tools the approval list and your user settings, where an
  allow rule would apply in every project.

**This is separate from trusting a folder.** Claude Code's trust dialog asks once
per folder whether to open the project at all, and remembers the answer. The two
layers above apply to trusted folders too. `--setting-sources` lifts only the
second layer, for that one session; the managed policy always applies. To make a
project's hook take effect, add it to `module/managed-settings.json` and rebuild. A
permission rule takes effect once you approve the project's file. To allow network sites without adding a
file to the project, list them in `~/.claude/allowed-domains.json` (see
[Sandboxing](sandbox.md#allowing-sites-in-a-project)).

**Claude's file tools** (Read, Edit, Write) run outside the sandbox, so the policy
confines them separately: they can't read or write outside the project, in any
mode, and no allow rule lifts that. `/nix/store` is readable. To open another
folder for one session, start with `claude --add-dir <path>`, which also allows
writing there. `/add-dir` during a session doesn't work for the file tools.

The read block is `blockFileToolReadsOutsideWorkingDirectories`, set by
`sandbox-guard.sh`. Don't use `blockReadsOutsideWorkingDirectories` instead: it
also asks about every shell command it can't fully check. The setting is marked
internal, so an update could remove it; `tests/policy-test.sh` checks for that.

**Third-party code: what no sandbox here covers.**

- Anything you run yourself: `npm install`, `make`, `cargo build`, `direnv allow`,
  or opening the project in an editor with its own language servers.
- Projects unpacked from an archive that includes a `.git` folder. Its config can
  run commands whenever anything calls git. Use `git clone`, which never copies it.

Other projects load normally. The check runs only at launch, so settings that
change during a session (`git pull` elsewhere, `/cd`) are not checked again.

`tests/policy-test.sh` starts Claude in hostile repositories and checks that
nothing escapes. Run it in a normal terminal after changing the policy or
updating Claude Code. It can't cover `statusLine`, which only runs interactively.
