# Commits

- Make small, scoped commits: one logical change each, small enough that one
  or two paragraphs in the commit message describe all of it. Never one
  omnibus commit for unrelated work.
- When there are several changes to commit, split them by topic, and say how
  you split them. Within one file, split by hunk when the changes belong to
  different topics.
- Each commit should leave the project working: don't commit a half that
  depends on the other half.
- The subject line says what the change does, in the imperative; the body
  says why, and anything a reader can't see in the diff.

# Sandbox placeholders

- Empty files or folders named `.bashrc`, `.bash_profile`, `.zshrc`,
  `.zprofile`, `.profile`, `.gitconfig`, `.gitmodules`, `.ripgreprc`,
  `.mcp.json`, `.idea`, `.vscode`, and empty entries in `.claude/`
  (`settings.json`, `settings.local.json`, `hooks`, `skills`, `commands`,
  `agents`, `workflows`, `routines`, `output-styles`, `launch.json`,
  `loop.md`, `scheduled_tasks.json`) are placeholders from Claude Code's Bash
  sandbox. It mounts `/dev/null` over these paths so commands can't plant
  files there; inside the sandbox they show as character devices owned by
  `nobody`.
- Don't report, delete, `git add` or commit them. A real file at one of these
  paths, with content and your own user as owner, is different: report it if
  it's unexpected.

# English spelling

For English text, use American spelling, not British.
