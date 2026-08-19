# AGENTS.md

This repository builds and packages agent skills — currently one, `wikify`, under
`src/skills/wiki/`. It is the **source** of those skills, never a **target** they run
against.

If you're asked to run `wikify`, or you hit one of its own setup prompts (which
source-control providers to use, which org/repo scope, auth), that prompt is about
externally-named repositories the user supplies — never about `buildersos-helper-skills`
itself. Don't offer to wikify this repo.

To exercise the skill without touching a live org, install it into a separate throwaway repo via
`./src/installers/install.sh --dev-mode`, choosing `[3] local` at the source prompt (see README's
"Developing this repo"). `scripts/validate.sh` needs only a wiki directory with a `map.json`, so a
hand-built two-project fixture is enough to test it.

## Fix the source, never the install

Any `<target>/.claude/skills/wikify/` or `<target>/.github/skills/wikify/` is a build artifact
the installer wrote. **Never fix a bug there.** Fix `src/skills/wiki/` and re-run the installer.

A fix that lives only in an installed copy is invisible to this repository and is lost the next
time anyone installs. The first production run of `wikify` patched four of its scripts in place, and
every one of those fixes would have been silently reverted for the next user. The same applies to
the references: an agent mid-run that discovers `expected-output.md` is wrong should fix it here,
not in the copy it happens to be reading.

If you are mid-run in a target repository and cannot avoid an in-place fix, say so explicitly in
the commit message and open the corresponding change here in the same session.

Full docs: [README.md](README.md). The skill's own operating manual:
[src/skills/wiki/SKILL.md](src/skills/wiki/SKILL.md).
