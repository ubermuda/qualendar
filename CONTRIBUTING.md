# Contributing to Qualendar

To report a sync problem, include the calendar client, OS, Qualendar version and
the smallest sequence of steps that reproduces it. For a recurrence issue,
include a fictional event, the requested time window and the dates you expected.
Keep credentials, private calendars, subscription links and real invitation URLs
out of issues and logs. Report security concerns [privately](SECURITY.md).

## Working locally

1. Start a branch from main. Follow [the local setup](README.md#local-start)
   with an empty volume. Keep your production data separate.
2. Add a regression test for the behaviour you change. The Docker build runs
   unit tests, CalDAV HTTP tests, household flows and the legacy access importer.
3. Run the [relevant client and migration checks](README.md#build-and-verify).
   For UI work, read [the design guide](DESIGN.md), check desktop and mobile
   layouts, and test keyboard navigation and reduced motion.
4. In the pull request, explain the user-visible change, how you tested it
   and whether an operator needs to migrate data or change configuration.

Use Zig 0.15.2 and Node 24. Run `zig fmt` on edited Zig files and use the
repository's Prettier configuration for UI changes. Keep dependencies small
and update the bundled notices when adding browser libraries.

Contributions are welcome under the project's [AGPL-3.0-or-later](LICENSE)
license. No separate contributor agreement is required.
