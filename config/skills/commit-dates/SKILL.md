---
name: commit-dates
description: Set author and committer dates on new commits to a schedule the user gives, past or future.
disable-model-invocation: true
argument-hint: <start time> [workday] [max N/day] | off
---

Commit date request: $ARGUMENTS

If the request is "off", stop setting dates: make later commits normally and
say so.

Otherwise, until the user says to stop, give every commit you make in this
session a timestamp from this schedule:

- Set both dates on the commit command itself, never with `export`:
  `GIT_AUTHOR_DATE='2025-03-03T09:14:00-05:00' GIT_COMMITTER_DATE='2025-03-03T09:14:00-05:00' git commit ...`
  Use the local time zone (`date +%z`) unless the user names one.
- The first commit gets the start time the user gave. Each later one is 20-90
  minutes after the previous one, in uneven steps (not round numbers, not equal
  gaps). Dates may be in the past or the future.
- Keep the new commits in order: each one later than the one before. If the
  start time is earlier than the latest existing commit
  (`git log -1 --format=%cI`), say so and ask before committing.
- "workday": only Monday-Friday, 09:00-17:30. A commit that would fall outside
  that moves to the next workday, 09:00-09:45.
- "max N/day": after N commits on one day, move to the next day (the next
  workday, if "workday" was given).
- Other stipulations in the request override these defaults.

Before the first commit, list the planned timestamps for the commits you
expect to make. Afterwards, show them with
`git log --format='%h %ad %cd %s' --date=iso` for the new commits.
