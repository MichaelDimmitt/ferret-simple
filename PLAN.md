# ferret-simple — build plan

**For the agent implementing this.** Read this file, then `SPIRIT.md`. Build
in milestone order. Do not start M1 before M0 runs.

---

## What this is

**A bash script that takes a picture of the system, names the gaps, and hands
both to a model. Plus a folder of reference cards the model can consult.**

```sh
curl -sL <url>/ferret.sh | sh        # picture of the machine, in seconds
./ferret.sh --skill dns             # + the DNS reference card
```

Nothing to install. No runtime, no compile step, no dependency. One `sh`
script you can read in a sitting.

### The bet

**Deterministic measurement, model-driven judgment.**

The script measures and reports. It does not diagnose, plan, rank by cleverness,
or fix. A model reads the output and does those, because a model adapts to
machines the author never saw and code does not.

This divides the work along the line where each side is strong. Every time you
are tempted to add logic to the script, ask: *could a model reading the output
do this better?* Usually yes. Then it does not go in the script.

### Why it exists

The predecessor (`../project-ferret`) built a 3,124-line Go engine plus a JSON
manifest, a validation layer, a taint DAG, and a redaction subsystem, requiring
a **261 MB Go toolchain** — to run shell commands and compare strings. Its own
shell fallback answers in ~0.13s; the compiled engine answers in ~0.9s. Both are
below human perception.

261 MB of prerequisite to save 0.7 seconds nobody can feel.

The engine is good code. It is the wrong weight class. A tool that needs a large
install to answer a fast question does not get installed, and an uninstalled
tool's test coverage is irrelevant.

Full evidence: `reference/REASSESSMENT.md`.

---

### Layout when done

```
ferret.sh            the whole tool
checks/              the checks, as data sh reads natively (M1)
skills/              reference cards for the model (M3)
reference/           background for whoever builds it — consult, don't absorb
PLAN.md  SPIRIT.md   what to build; what it is for
README.md            one page (M4)
```

`reference/` is for the builder; `skills/` is for the model using the tool at
runtime. They stay separate — see `reference/README.md`.

---

## The three things that matter

Everything below is in service of these. If a decision does not serve one, it is
probably bloat.

1. **A picture of the system.** What is here, what version, what is
   shadowing what.
2. **The gaps, named.** What is missing or wrong — and equally, **what could
   not be checked**, which is not the same as fine.
3. **A reference the model can call.** `skills/` holds deep knowledge on
   narrow topics. The script does not need to know about DNS; it needs to be
   able to hand over the DNS card when DNS looks wrong.

---

## Invariants

Violating one is a failed milestone, not a tradeoff.

- **POSIX `sh`. No bash, no jq, no python, no compiled anything.** It runs on
  the machine that has nothing, which is the machine it is for. Test with
  `dash`, not just `sh` — on macOS `/bin/sh` is bash in disguise and will hide
  bashisms.
- **Read-only. Always.** No install, fetch, write, config change, or service
  start. Not behind a flag. The fixing half is the model's, gated on a human.
- **Never read a secret.** Not to hash it, not to redact it, not in passing.
  Test that a file *exists* and what its permissions are; never open it.
  `grep -c '_authToken'` (a count) is fine; `grep '_authToken=...'` (includes
  the value) is not. One character apart. This binds the implementing agent
  directly, not only the code.
- **UNKNOWN is never GO.** "Could not check" and "checked, fine" are different
  answers and must never render alike. A silent omission is a false green.
- **Every finding names the command that produced it.** The reader must be
  able to re-run it by hand and see the same thing.
- **No false positives.** A wrong finding is worse than a missing check: it
  gets the tool ignored, and an ignored tool has failed completely rather than
  partially. If a check cannot be confirmed correct, do not ship it.
- **Fast enough not to think about.** Target well under a second for the core
  pass. Anything slow is opt-in behind a flag.

---

## M0 — One script that reports

The whole product in embryo. Everything after is more checks and better output.

- [x] `ferret.sh`, POSIX sh, runs with no arguments and prints a report
- [x] Findings carry: **state, title, detail, the command that produced it**,
      and a remedy when there is one
- [x] Four states — `GO` / `NO-GO` / `UNKNOWN` / `N/A` — with distinct markers
      that survive a pipe, a CI log, and a colourblind reader. Never colour
      alone
- [x] Sections ordered by severity: blockers, then unknowns, then warnings,
      then a passed count
- [x] Exit codes: `0` clean · `1` blocker · `2` unknowns present · `3` the
      script itself could not run. **2 is never collapsed into 0**
- [x] `--help`

**Start from `../project-ferret/ferret/bootstrap.sh`.** It already does most of
this correctly in 373 lines of POSIX sh — findings accumulation, severity
sections, the state markers, the exit codes. Copy it, then strip the parts that
reference the Go engine (`manifest_total`, the "runner unavailable" framing, the
"install a Go toolchain" footer). Do not rewrite from scratch; that file has a
defect record behind it.

One bug it fixed, worth not reintroducing: it printed `VERDICT UNKNOWN` while
exiting 1, so a human and a CI job read the same run differently. **The headline
and the exit code must agree.**

**Exit:** runs on a machine with nothing installed and prints something true.
Runs under `dash`. Reports at least clock, disk, and PATH.

**Done.** Reports clock, disk, inodes, arch, libc, PATH. Verified under both
`dash` and `sh` with byte-identical output, and in a normalised `env -i`
environment. Every value cross-checked by hand against the same commands run
independently. Exit/headline pact tested on all three reachable branches:
GO/0, UNKNOWN/2 (with `curl` removed from `PATH`), bad-flag/3.

**Where M0 diverged from this section, and why:**

1. **A clean run is `GO` and exits 0.** `bootstrap.sh` could never say GO,
   because it was a fallback that had left most of a JSON manifest unread and
   could not claim what it had not checked. Here the script *is* the checks,
   so there is no unread remainder and a clean run can honestly say so. This
   is what makes exit 0 reachable at all, as this milestone requires.
2. **No `remedy` field, and no severity ranking beyond the four states.** See
   below — this one is a correction to how the whole tool was being built.
3. **Sections ordered by severity were built, then removed.** This bullet is
   left in the checklist above as met, because it was; the renderer that met
   it is gone for the reason in the next section.

### The reader is a model, and that trimmed the script

Stated separately because it changed a decision already made, and because it
is the single most load-bearing thing about this tool's output.

The output exists to be read by a model that will then decide what to do for
a specific user on a specific machine. Anything in the report that is
*judgment rather than measurement* is therefore both redundant and harmful:
redundant because the model redoes it with more context, harmful because a
confident-looking string invites deference instead of reasoning.

What that removed:

- **The `remedy` field, entirely.** Every remedy was a guess written without
  knowing the machine or the user's goal — the macOS `sntp` line fired on
  Linux, "fix your shell rc" could not say which rc. Remediation is already
  in the *Explicitly not building* table; a canned remedy string was that
  same thing smuggled in one line at a time.
- **`WARN`, and with it the whole severity question.** The plan was to
  re-derive every ported severity against "does this stop work right now?"
  That question has no single answer: duplicate `PATH` entries matter when
  the user asks why the wrong binary wins and are irrelevant otherwise. So
  the script no longer answers it. `probe_path` reports
  `entries=40 unique=30 duplicated=10` and stops. **When the manifest's
  severity encodes a workflow judgment rather than a broken machine, the
  finding is reported as a measurement and the severity is dropped** — that
  is the rule M1 ports under.
- **Severity sections, glyphs, and column padding.** Grouping by severity is
  ranking. Glyphs restated the state word. Padding was alignment for eyes,
  and it let a long title shift every column after it.

What that *kept*, and why it is not the same thing:

- **`NO-GO` still exists**, for the narrow set where the measurement itself
  says the machine is unusable — no disk, clock skew breaking TLS. Not a
  taste call about a workflow.
- **`UNKNOWN` is now the load-bearing state.** A model reading a report
  cannot otherwise distinguish "checked, fine" from "silently skipped". Every
  other distinction in this output it can re-derive; that one it cannot.
- **Raw values alongside the prose** (`skew_s=0 threshold_s=300`). The model
  should not have to parse English back into integers the script already had,
  and stating the threshold lets it weigh a near-miss itself.

**Consequence for M4.** That milestone says "the output is an interface for a
model." Most of it is now already true, but it should be read as the place
where this renderer is revisited, not where `--prompt` is bolted onto the
M0 one.

Two defects were found by running it rather than by testing it, in the spirit
of `reference/LESSONS.md`, and both are recorded at their sites in the script:

- The record separator was `|`, inherited from `bootstrap.sh`. Adding the
  required *command* field broke it immediately — the first probe carrying a
  pipeline split into extra fields and rendered `grep -i ^date:` as that
  finding's remedy. The separator is now a tab.
- `bootstrap.sh` read the inode percentage from a hardcoded column 8, which
  is the macOS layout. Linux `df -Pi` puts `IUse%` at column 5, so the check
  silently reported UNKNOWN on Linux — doing nothing on half its target
  platforms while looking fine. The column is now located from the header,
  verified against both real macOS output and the GNU spelling.

---

## M1 — The picture

The checks. This is the substance of the tool.

**Port from `../project-ferret/manifest/*.json`** — 34 checks, each already run
against a real machine and confirmed by hand. Take the *probe*, the
*expectation*, and especially the `notes`, which carry the reasoning and
several shipped-defect post-mortems. Translate JSON to shell; do not re-derive
the judgment.

**Do not port `severity` wholesale.** Per M0's "the reader is a model" note:
a manifest severity that says *this machine is unusable* (no disk, clock skew
breaking TLS, mid-rebase) ports as `NO-GO`. A severity that encodes a
*workflow judgment* — dirty tree, duplicate `PATH`, more than one lockfile —
does not port at all; the check reports its measurement with the raw numbers
and lets the model weigh it. When in doubt, report the measurement: the
script cannot know what the user is trying to do, and guessing is how a tool
earns an exit 1 on a healthy machine and stops being run.

- [ ] **Layer 0 — the box.** Clock skew vs network time, disk free, inodes,
      arch, libc flavour (glibc vs musl)
- [ ] **Layer 2 — network and trust.** Proxy vars *including lowercase/uppercase
      disagreement*, CA bundle variables pointing at unreadable files, registry
      reachability
- [ ] **Layer 3 — shell.** PATH duplicates, tool shadowing (how many distinct
      installs of node/python/etc.), whether tools survive a **clean
      environment** (`env -i`) — the `.zshrc` trap where your terminal works
      and CI does not
- [ ] **Layer 4 — runtime vs pin.** `.nvmrc` / `.node-version` / `engines` /
      `packageManager` / `.tool-versions` against what actually resolves.
      Version manager conflicts
- [x] **Layer 5 — package manager.** Lockfile count (>1 is a finding), lockfile
      vs PM version, `.npmrc` registry and `ignore-scripts` **without opening
      auth lines**, `node_modules` vs lockfile agreement
- [x] **Layer 6 — git.** Repo or not, mid-rebase/merge/cherry-pick/bisect,
      dirty tree, shallow clone, `safe.directory` / dubious ownership

**Three lessons from the predecessor, each a shipped defect:**

1. **`sh` is not bash.** `command -v -a` is a bashism. macOS `/bin/sh` rejected
   it, the error went to stderr, `| wc -l` counted zero — and the check reported
   "no node installs" on a machine with three, rendered as a confident pass.
   Walk `$PATH` explicitly. Run anything clever under `dash` before shipping it.
2. **Taint means "this answer cannot be trusted", not "something related also
   failed."** Marking both node checks as tainted by PATH-duplicates buried the
   two best findings on the machine under a GO verdict. The test: *does the
   prerequisite's failure make this measurement wrong?* Clock skew taints
   registry reachability (skew breaks TLS, so the registry looks down when it is
   fine). Duplicate PATH entries do **not** taint a de-duplicated count.
3. **A green report is not a correct report.** Both defects above looked fine
   in the output. Dump the raw values and check them against what you
   independently know.

**Exit:** run on a real machine; **every finding confirmed by hand** before it
ships. Run on Linux too — the predecessor only ever ran on macOS and says so;
expect a second OS to find defects.

### Layers 5 and 6 — done, and what they cost

Built first, out of numeric order, because they carry the highest-value
findings (lockfile drift and mid-rebase are what actually break people) and
because Layer 5 is where the secrets invariant needed to be gotten right
before nine checks were written against a looser habit.

**Severity departures from the manifest**, under the rule above:

| Check | Manifest | Here | Why |
|---|---|---|---|
| `git.present` | blocker | UNKNOWN | Git missing does not make the machine unusable; it makes the layer unmeasurable |
| `git.repo.shallow` (old git) | NO-GO | UNKNOWN | The manifest calls resolving `unknown` to NO-GO "the honest outcome". It is not — could-not-determine is exactly UNKNOWN |
| `git.repo.dirty` | warning | measurement | Matters when asking why a build is not reproducible; irrelevant when chasing a DNS failure. The model's call |
| `pm.node_modules.present` | blocker | measurement | "About to run `npm ci`" is a workflow state, not an unusable machine |

`NO-GO` kept for mid-operation and `safe.directory`: both say the machine is
unusable right now, not a matter of taste.

**Three defects found by running it, each of which had rendered as a
confident pass** — the LESSONS.md pattern, and the reason the exit bar is
"confirmed by hand" rather than "the tests are green":

1. **Staleness checked only the first lockfile found.** With two lockfiles it
   compared `node_modules` against `package-lock.json` while `pnpm-lock.yaml`
   was the newer one, reporting `stale=no` over a genuinely stale tree. Found
   because the fixture had two lockfiles — which is itself one of this
   layer's findings.
2. **`pnpm --version` inside a repo reports the pin, not the binary.** pnpm
   reads `packageManager` and self-downgrades, so the check compared the pin
   against itself and could only ever answer `exact`. It printed
   `pinned=1.0.0 installed=1.0.0 match=exact` on a machine running pnpm
   10.12.1. **npm does not do this**, which is why the first fixture missed
   it. Now measured from outside the repo. *Generalise this: a probe run
   inside the thing it measures may be answered by the thing it measures.*
3. **A displayed command that was not re-runnable.** The mid-operation finding
   showed a `{a,b,c}` brace expansion — bash-only, and this tool insists on
   `sh`. "Every finding names the command that produced it" is worth nothing
   if the named command does not run. Displayed commands are now re-run
   verbatim under `dash` as part of verifying a check.

**Version comparison is literal, not semver range satisfaction,** and the
finding says so. `packageManager` is an exact pin, so literal inequality is
what violating it means; an approximate range comparison implemented in `sh`
that looked authoritative would be the confidently-wrong logic this tool
exists to avoid.

**Secret handling, verified rather than asserted.** A fixture with a
distinctive fake token confirms it is absent from stdout, absent from stderr,
present in no fragment, and that `_authToken=` renders nowhere in any form.
The report says `auth_lines=1` and stops. That test is worth keeping when
`.npmrc` handling changes.

**Still open for M1:** Layers 0 (reconcile against the manifest's 5 machine
checks), 2, 3, 4 — and the Linux run, which nothing so far has had.

---

## M2 — Taint, kept shallow

- [ ] A check may declare prerequisites. If a prerequisite is NO-GO, dependents
      report **UNKNOWN (untrustworthy), naming the root cause** — not the
      intermediate
- [ ] One pass, flat list. **Not** a fixed-point DAG

A DAG in `sh` is unpleasant and the chains here are two or three deep. Shallower
than the predecessor supports, deliberately. If a chain needs real depth, that
is a signal the check is wrong, not that the algorithm is.

**Exit:** clock skew marks registry reachability untrustworthy and names clock
skew as the cause.

---

## M3 — `skills/`

**The referential half, and the reason this is not just another checker.**

A skill is a markdown file of deep knowledge on one narrow topic, written for a
model to read when the picture suggests that topic is where the problem is. The
script does not need to understand DNS. It needs to notice DNS looks wrong and
hand over the card.

- [ ] `skills/<topic>.md` — one file per topic, self-contained, no build step
- [ ] `./ferret.sh --skill <name>` prints one
- [ ] `./ferret.sh --skills` lists what exists
- [ ] Each skill declares, in frontmatter or a header line, **when it is
      relevant** — so the report can say *"DNS looks wrong; see `--skill dns`"*
- [ ] `skills/README.md` — the format, and how to add one, in under a page

**Skill format** — keep it boring:

```markdown
# <topic>

**Relevant when:** <the symptom that should make a reader open this>

## Checks
<commands to run, and what the answers mean>

## Common causes
<ranked by frequency, not by theory>

## Fixes
<what to do, and what each costs>
```

The user has a DNS skill to contribute; **ask for it rather than inventing
one.** Ship `skills/` with **one or two real skills**, not a directory of
stubs — an empty folder of headings is worse than no folder, because it
implies coverage that is not there.

`reference/SKILL_SOURCES.md` holds the provenance table and what separates a
good card from a bad one. Record where each skill came from: a card drafted
from memory and reviewed by nobody should not ship, and a reader deciding
whether to trust a fix needs to be able to tell.

**Exit:** `--skill dns` prints something a model can act on, and the report
points at it when DNS is implicated.

---

## M4 — The AI half

The output is an interface for a model. Make it one.

- [ ] `--prompt` emits the standing instruction from `SPIRIT.md` alongside the
      report, so `ferret.sh --prompt | <model>` is a complete handoff
- [ ] Output is plain text a model parses without ceremony. No JSON unless
      something needs it
- [ ] The report states **what it could not check** as prominently as what
      failed
- [ ] `README.md`: what it is, the one-line curl, the four states, how to add a
      skill. **One page.** Point at `SPIRIT.md` for why

**Exit:** piping the output to a model produces a useful, specific diagnosis
with no other context.

---

## Explicitly not building

Each was in the predecessor's plan. Each is either the model's job or bloat.

| Not building | Why |
|---|---|
| Remediation / install / `--fix` | The model proposes, a human approves. Read-only is the invariant |
| Proposal + approval gate | Model's job. It was 2 unbuilt milestones of machinery |
| Document emission (`system.md`, `requirements.md`) | Never built, never missed. Reconsider only if reuse becomes a real complaint |
| JSON manifest + schema + validation | Existed so Go could parse it. Shell reads shell |
| Redaction subsystem | *Never read a secret* is the guarantee. Redaction was always the backstop |
| Forge / GitHub checks | Needs auth, identity, network. Different tool |
| Golden path runner | Wants a sandbox and real time. Later, if ever |
| Cross-project reuse | Optimisation for a problem not yet had |

---

## Working notes for the implementing agent

- **One milestone at a time.** Meet the exit criteria before the next.
- **Commit per milestone,** each standing alone: it runs, and it is a usable
  bisect point.
- **Commit messages say what changed and why,** including what you verified and
  what you could not. Never claim a test passed without running it.
- **Checking exit codes: redirect to a file.** `cmd | tail` reports *tail's*
  exit code. That produced two false "verified" claims in the predecessor.
- **Write test output outside the repo under test,** or the dirty-tree check
  fires on your own artefacts and looks like a false positive.
- **Normalise the environment in tests.** A test inheriting `PATH` takes
  whichever branch the developer's dotfiles produce, and the assertion that
  matters may never run.
- **Stop and ask** when a design choice is load-bearing and not settled here.
  Do not silently pick.

### Source material

**In this repo** — `reference/`, which has its own README explaining when to
open each. Do not read it front-to-back before starting.

| Read | For |
|---|---|
| `reference/LESSONS.md` | **Before writing any check.** Three shipped defects and the rules they produced. Short |
| `reference/FRAMEWORK.md` | Deciding whether a check is worth having. **Rationale, never a spec** — it names eleven layers; this plan implements six, deliberately |
| `reference/REASSESSMENT.md` | Why this repo exists. The measurements behind "shell, not Go" |
| `reference/SKILL_SOURCES.md` | Writing or reviewing a `skills/` card |

**In the predecessor** — `../project-ferret`, for the two things too large to
copy:

| Read | For |
|---|---|
| `ferret/bootstrap.sh` | **Start M0 here.** 373 lines of POSIX sh that already do most of the job, with a defect record behind them. Strip, do not rewrite |
| `manifest/*.json` | The 34 checks — probe, expectation, severity, taint edges, and the `notes` carrying the reasoning |

Take the *judgment* from these, not the architecture. The architecture is what
this repo exists to leave behind.
