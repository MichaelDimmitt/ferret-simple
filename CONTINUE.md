# Continue here

**For the next agent.** The repo builds a POSIX `sh` script that takes a
picture of a machine, names the gaps, and hands both to a model.

Read this file, then `PLAN.md`, then `SPIRIT.md`. **`SPIRIT.md` wins if they
disagree.** Then read `reference/LESSONS.md` before writing any check — it is
two pages and every rule in it is a defect that shipped.

---

## Where things stand

`ferret.sh`, 672 lines. Runs clean under `dash` and `sh`. M0 is complete; M1
is two layers of six done.

**The number of findings varies by what it is pointed at, by design** — 20
distinct findings exist; this repo emits 10 (no `package.json`, so Layer 5
is N/A) and a JS project emits 15. If a count changes when you point it
somewhere new, that is `applies_if` working, not a check disappearing.

```
M0  done      the script, the four states, exit codes, --help
M1  2 of 6    Layer 5 (package manager) and Layer 6 (git) done
              Layers 0, 2, 3, 4 remain  ← you are here
M2  not started   taint, one shallow pass
M3  BLOCKED       skills/ — needs the user's DNS card, see below
M4  mostly done   --prompt is the real remaining piece
```

Run it before you change it:

```sh
sh ferret.sh; echo "exit=$?"
```

---

## Start here: Layer 3, then 4, then 2, then 0

Not numeric order. Reasons:

**Layer 3 (shell) first.** It holds `shell.path.node_fresh_shell` — does a
tool survive `env -i`? — which is the single highest-value check left. It is
the `.zshrc` trap: your terminal works, CI does not, and nothing else in the
tool finds it. It is also where the predecessor's worst defect lived
(`command -v -a` is a bashism; see `reference/LESSONS.md`).

**Layer 4 (runtime) next.** It depends on Layer 3's PATH work and shares its
shape. `runtime.node.fresh_shell_version` is the same `env -i` idea.

**Layer 2 (network) after.** `network.proxy.case_conflict` — `http_proxy` and
`HTTP_PROXY` disagreeing — is the good one. Registry reachability is the
slowest check in the tool; consider whether it belongs behind a flag, since
"fast enough not to think about" is an invariant.

**Layer 0 last, and it is mostly reconciliation.** M0 already built clock,
disk, inodes, arch, libc. The manifest's five machine checks are the same
five. Diff them against `manifest/00-machine.json` for thresholds and
`notes` you are missing, then tick the box. Do not rewrite working probes.

Source of truth for all four: `../project-ferret/manifest/0{0,2,3,4}*.json`.
Take the probe, the expectation, and especially the `notes` — they carry
post-mortems. **Do not take `severity` wholesale**; see below.

---

## The five rules this repo runs on

Learned here, each by getting it wrong. Violating one is a failed milestone,
not a tradeoff.

### 1. The reader is a model, so report measurements, not judgments

This is the decision everything else follows from. The output is read by a
model that will decide what to do for a specific user on a specific machine.

- **No remedies.** Every one is a guess made without knowing the machine or
  the goal. The macOS `sntp` line fired on Linux; "fix your shell rc" could
  not name the rc.
- **No severity beyond the four states.** `probe_path` reports
  `entries=40 unique=30 duplicated=10` and stops. Whether that matters
  depends on the question being asked.
- **Raw values alongside the prose**, `skew_s=0 threshold_s=300`, so the
  model need not parse English back into integers and can weigh a near-miss.

`NO-GO` survives only where the measurement says *this machine is unusable
right now* — no disk, clock skew breaking TLS, mid-rebase, `safe.directory`.
Not workflow taste. When porting a manifest severity, ask which it is; when
in doubt, report the measurement.

### 2. UNKNOWN is never GO, and it is the load-bearing state

A model reading a report cannot otherwise distinguish "checked, fine" from
"silently skipped". Every other distinction it can re-derive; that one it
cannot. Exit 2 is never collapsed into 0.

The manifest gets this wrong in one place and it is instructive:
`git.repo.shallow` resolves `unknown` (git older than 2.15) to NO-GO and
calls that "the honest outcome". It is not. Could-not-determine is exactly
UNKNOWN. **The manifest is a source, not an authority.**

### 3. Never read a secret — and prove it, do not assert it

`grep -c '_authToken' .npmrc` — a COUNT — is permitted.
`grep '_authToken=.*' .npmrc` — the VALUE — is not. One character apart.

This binds you directly, not only the code. Do not open a `.env`, a
credential file, or a key while working, not to check your work, not in
passing.

When you touch anything that reads a file, re-run the canary test:

```sh
mkdir -p /tmp/ferret-canary && cd /tmp/ferret-canary
printf 'registry=https://r.example.com/\n//r.example.com/:_authToken=CANARY_A1B2C3\nignore-scripts=true\n' > .npmrc
printf '{"name":"x"}\n' > package.json
sh /path/to/ferret.sh 2>&1 | grep -c 'CANARY\|_authToken='   # must print 0
```

### 4. A green report is not a correct report

Every defect this repo has found rendered as a confident pass. None was
caught by a test; all were caught by reading raw values against what was
independently known. Before shipping a check, dump what it measures and
verify it by hand.

Three that shipped here, each generalisable:

- **A probe run inside the thing it measures may be answered by the thing it
  measures.** `pnpm --version` inside a repo reports the *pinned* version,
  not the binary's — it reads `packageManager` and self-downgrades. The check
  compared the pin against itself and could only ever answer `exact`, printing
  `pinned=1.0.0 installed=1.0.0` on a machine running 10.12.1. **npm does not
  do this**, which is why the first fixture missed it. Measure from outside.
- **A loop that breaks early measures the wrong member.** Staleness compared
  `node_modules` against the first lockfile found while a second, newer one
  sat beside it — `stale=no` over a genuinely stale tree.
- **A displayed command that does not run breaks the invariant quietly.** A
  `{a,b,c}` brace expansion is bash-only. Re-run displayed commands verbatim
  under `dash` as part of verifying a check.

### 5. `sh` is not bash, and macOS `/bin/sh` will hide it from you

Test with `dash`, which is at `/bin/dash` on this machine. `command -v -a` is
the canonical trap: macOS `/bin/sh` rejects it, the error goes to stderr,
`| wc -l` counts zero, and the check reports "no node installs" on a machine
with three. **Layer 3 is where you will meet this.** Walk `$PATH` explicitly.

---

## How to verify a check before you commit it

The M1 exit bar is *every finding confirmed by hand*, not *the tests pass*.

1. **Run it and read the raw values.** Check them against what you know
   independently — run the same command yourself and compare.
2. **Force every branch.** A branch you have not induced is untested. Build a
   fixture: `git init` a throwaway repo and `git rebase` it into conflict, or
   symlink a `PATH` without `curl` in it. Both are done in this session's
   history if you want the recipes.
3. **Re-run the displayed command verbatim under `dash`.** It must produce
   what the finding claims.
4. **Both shells, and check exit codes from a file.** `cmd | tail` reports
   *tail's* exit code — that produced two false "verified" claims in the
   predecessor.

```sh
dash ./ferret.sh >/tmp/a.txt 2>/tmp/a.err; echo "dash=$?"
sh   ./ferret.sh >/tmp/b.txt 2>/tmp/b.err; echo "sh=$?"
diff /tmp/a.txt /tmp/b.txt   # modulo free_mb, which is a live figure
```

5. **Write test output outside this repo**, or the dirty-tree check fires on
   your own artefacts and looks like a false positive.

Commit per layer. Say what you verified **and what you could not**. Never
claim a test passed without running it.

---

## Open questions — do not silently pick

`PLAN.md` says to stop and ask when a design choice is load-bearing and the
plan does not settle it. These are outstanding.

**For the user:**

- **M3 needs the DNS skill.** `PLAN.md` says the user has one to contribute
  and to **ask rather than invent one**. M3 is blocked until they hand it
  over. Ship one or two real cards, never a directory of stubs — an empty
  folder of headings implies coverage that is not there.
- **Is `N/A` worth keeping?** `PLAN.md` names it as one of four states, so it
  was not cut unilaterally. But `N/A libc: darwin uses libSystem` is just a
  measured fact, and it is unclear what a model does differently with N/A
  versus GO. Raised twice, still unresolved.
- **Registry reachability behind a flag?** It is the slowest thing in the
  tool and "fast enough not to think about" is an invariant.

**Known gaps, stated so they are not mistaken for oversights:**

- **Never run on Linux.** Everything here was verified on macOS 26.5 / arm64.
  M1's exit criteria require a Linux run and it has not happened. The inode
  check is the specific worry: `df -Pi` puts the percentage in column 8 on
  macOS and column 5 on Linux, and the fix is verified against the GNU header
  spelling but never against a real Linux box. **Expect a second OS to find
  defects** — the predecessor only ever ran on macOS and said so.
- **`README.md` omits the one-line `curl`** (no hosted URL yet) **and the
  skills section** (no `skills/` yet). Both go in when they exist. Writing
  them earlier would describe a tool the repo does not contain.
- **`--help` is the largest non-measuring thing left.** If M4's `--prompt`
  ends up carrying the format explanation, `--help` should shrink.

---

## What not to build

From `PLAN.md`'s table, because each is tempting and each is the model's job
or bloat: remediation or `--fix`, an approval gate, document emission, a JSON
manifest, a redaction subsystem, forge/GitHub checks, a golden-path runner,
cross-project reuse.

The predecessor is the cautionary tale, and it is worth understanding before
you add anything structural: it grew a 3,124-line Go engine plus a JSON
manifest, a validation layer, a taint DAG, and a redaction subsystem —
requiring a **261 MB Go toolchain** — to run shell commands and compare
strings. Its own shell fallback answered in ~0.13s; the engine in ~0.9s. Both
below human perception. `reference/REASSESSMENT.md` has the measurements;
`SPIRIT.md` has the account of how it happened, which is the more useful
half, because every step was locally reasonable.

**The bet is deterministic measurement, model-driven judgment.** Every time
logic is tempting in the script, ask whether a model reading the output could
do it better. Usually it can. Then it does not go in the script.
