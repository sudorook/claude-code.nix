# What a repository can configure

A repository can ship its own `.claude/` settings, hooks, skills, agents,
plugins and MCP servers. Two layers limit them:

1. **The managed policy** outranks every other settings file and belongs to root.
   It blocks hooks, permission rules and skill `allowed-tools` from anywhere
   else, plugins from unknown marketplaces, and every MCP server that runs a
   local command. Only MCP servers on Anthropic's domains are allowed; add your
   own to `allowedMcpServers`.
2. **A check before launch** (`project-sources.sh`) covers what the policy
   can't override. `apiKeyHelper` and similar settings run commands outside the
   sandbox, `env` can set `PATH` or `BASH_ENV`, and `sandbox` lists merge. If a
   project sets anything except a few harmless keys, Claude starts with
   `--setting-sources user`: none of the project's settings, skills, commands,
   agents or `CLAUDE.md` load, and the session opens with a warning. To load a
   project you have reviewed anyway:
   `claude --setting-sources user,project,local`.

**This is separate from trusting a folder.** Claude Code's trust dialog asks once
per folder whether to open the project at all, and remembers the answer. The two
layers above apply to trusted folders too. `--setting-sources` lifts only the
second layer, for that one session; the managed policy always applies. To make a
project's permission rule or hook take effect, add it to
`managed-settings.json` and rebuild. To allow network sites in a project, list
them in `~/.claude/allowed-domains.json` (see
[Sandboxing](sandbox.md#allowing-sites-in-a-project)), not in the project.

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
