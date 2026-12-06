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
