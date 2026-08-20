# AGENTS.md

This repository builds and packages agent skills — currently two: `wikify`, under
`src/skills/wiki/`, and `onboard`, under `src/skills/onboard/`. It is the **source** of those
skills, never a **target** they run against.

If you're asked to run one of them, or you hit one of its own setup prompts (which
source-control providers to use, which org/repo scope, auth, which BuildersOS organization),
that prompt is about externally-named repositories and organizations the user supplies — never
about `buildersos-helper-skills` itself. Don't offer to wikify this repo, and don't onboard it.

**`onboard` writes to a live server.** Its steps 2, 5 and 6 change what a real organization is
licensed to consume and what content it is served, and `PUT /admin/org-packages` is a full
replacement rather than a merge. Never exercise it against a production `BUILDERSOS_TOKEN` to
"see what happens" — point it at a local server (`~/Repositories/buildersos-portal-service`, port
8848) with its own database.

To exercise either skill without touching a live org, install it into a separate throwaway repo via
`./src/installers/install.sh --dev-mode`, choosing `[3] local` at the source prompt (see README's
"Developing this repo"). Both validators run offline against a hand-built fixture:
`wikify`'s needs a wiki directory with a `map.json`, and `onboard`'s needs an `onboarding/`
directory with a `manifest.json` and its four documents — no server and no token, unless `--live`
is passed.

## Fix the source, never the install

Any `<target>/.claude/skills/<name>/` or `<target>/.github/skills/<name>/` is a build artifact
the installer wrote. **Never fix a bug there.** Fix the skill under `src/skills/` and re-run the
installer. Note the destination name comes from the `name:` frontmatter, not the source folder:
`src/skills/wiki/` installs as `wikify`.

A fix that lives only in an installed copy is invisible to this repository and is lost the next
time anyone installs. The first production run of `wikify` patched four of its scripts in place, and
every one of those fixes would have been silently reverted for the next user. The same applies to
the references: an agent mid-run that discovers `expected-output.md` is wrong should fix it here,
not in the copy it happens to be reading.

If you are mid-run in a target repository and cannot avoid an in-place fix, say so explicitly in
the commit message and open the corresponding change here in the same session.

Full docs: [README.md](README.md). The operating manuals:
[src/skills/wiki/SKILL.md](src/skills/wiki/SKILL.md) and
[src/skills/onboard/SKILL.md](src/skills/onboard/SKILL.md).
