# ferret

**A picture of the machine, and the gaps in it — in seconds, with nothing to
install.**

One POSIX `sh` script. No runtime, no compile step, no dependency. It measures
and reports; it does not diagnose, rank, or fix. A model reads the output and
does those, because a model adapts to machines the author never saw and code
does not.

```sh
sh ferret.sh
```

```
VERDICT GO — 6 checks ran, nothing blocking

GO Clock skew: skew_s=0 threshold_s=300; local clock agrees with network time
  $ curl -sI --max-time 5 https://example.com | grep -i ^date:
GO Disk space: free_mb=202316 threshold_mb=500
  $ df -Pk .
GO Inodes: used_pct=0 threshold_pct=95
  $ df -Pi .
GO Architecture: arm64
  $ uname -m
N/A libc: darwin uses libSystem; the musl/glibc split does not apply
  $ uname -s
GO PATH: entries=40 unique=30 duplicated=10
  $ printf %s "$PATH" | tr : "\n"
```

## The four states

| | |
|---|---|
| `GO` | measured, and fine |
| `NO-GO` | measured, and broken — the machine is unusable for this |
| `UNKNOWN` | **not measured.** Which is not the same as fine |
| `N/A` | does not apply to this machine |

`UNKNOWN` is the one that matters. A report cannot otherwise distinguish
"checked, fine" from "silently skipped", and a silent omission is a false
green.

**Exit codes:** `0` clean · `1` blocker · `2` something could not be checked ·
`3` ferret itself could not run. **2 is never collapsed into 0**, and the
headline always agrees with the exit code.

## The output is for a model

This is the design decision everything else follows from.

The report is a flat list of measurements. It carries no remedies and no
severity ranking beyond the four states above, because both are judgments that
depend on what the user is actually trying to do — and the script does not
know that. Duplicate `PATH` entries matter when the question is "why does the
wrong binary win" and are irrelevant otherwise. So `ferret` reports
`entries=40 unique=30 duplicated=10` and stops.

Concretely, that means:

- **Raw values alongside the prose.** `skew_s=0 threshold_s=300`, not "clock
  looks fine". The threshold is stated rather than silently applied, so a
  near-miss can be weighed rather than trusted to the side of the line the
  script put it on.
- **Every finding names the command that produced it.** Re-run any line by
  hand and see the same thing. A finding you cannot reproduce is a claim, not
  a measurement.
- **No remedies.** Proposing fixes is the model's half, gated on a human.

## What it will not do

- **Read-only. Always.** No install, fetch, write, config change, or service
  start — not behind a flag.
- **Never reads a secret.** Presence and permissions only, never contents.
  Testing that a file exists is fine; opening it is not.
- **No false positives.** A wrong finding gets the tool ignored, and an
  ignored tool has failed completely rather than partially. A check that
  cannot be confirmed correct does not ship.

## Status

M0 complete; M1 two layers of six — package manager and git. The rest of the
checks, `skills/`, and the model handoff are still ahead.

Verified under `dash` and `sh` with byte-identical output. **Not yet run on
Linux.**

**Picking this up?** [`CONTINUE.md`](./CONTINUE.md) — where things stand, what
to build next and in what order, the five rules this repo runs on, and the
open questions.

## Why it is like this

[`SPIRIT.md`](./SPIRIT.md) — what the tool is *for*, including the record of
how its predecessor drifted into a 3,100-line Go engine with a 261 MB
toolchain prerequisite to run shell commands and compare strings. This repo is
the correction.

[`PLAN.md`](./PLAN.md) orders the work and states the invariants.
[`reference/`](./reference/) is background for whoever builds it — start with
`reference/LESSONS.md` before writing any check.
