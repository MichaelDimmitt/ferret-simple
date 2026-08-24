# reference/

Background. **Consult when a decision needs it; do not read front-to-back
before starting.**

`PLAN.md` and `SPIRIT.md` are the two documents that bind. These four are
here so the judgment behind them is recoverable, not so they must be absorbed
first. Reading all of this before writing a line is exactly the bloat this
repo exists to avoid.

| File | Read it when |
|---|---|
| `LESSONS.md` | **Before writing any check.** Three defects that shipped, and the rules they produced. Short |
| `FRAMEWORK.md` | Deciding *whether a check is worth having*, or where a class of failure lives. The evaluation theory: layers, ambient vs declared, execution order by blast radius |
| `REASSESSMENT.md` | Wondering why this repo exists, or tempted to add machinery. The measurements behind "shell, not Go" |
| `SKILL_SOURCES.md` | Writing or reviewing a `skills/` card |

---

## Rationale is not a spec

**Never execute from prose.** `FRAMEWORK.md` explains *why* a check matters —
it is not a list of checks to implement, and it describes far more surface
than this tool should ever cover. It names eleven layers; the plan implements
six, and that gap is deliberate.

The failure mode: an agent reads the framework, finds 200 things worth
checking, and implements them. The result is a tool nobody reads, made of
checks nobody confirmed. `SPIRIT.md`'s test applies — *a false positive is
worse than a missing check.*

Use it as a **map for deciding what to skip**, and to name a finding once you
have one. Not as a backlog.

## On `skills/` and this folder

They are different things and should not merge.

- **`reference/` is for whoever builds the tool.** Design judgment, history,
  the reasoning behind the shape.
- **`skills/` is for the model using the tool.** Operational knowledge about
  a broken machine — what DNS failure looks like, what to run, what the
  answers mean.

A skill is consulted at runtime, when the picture suggests its topic. A
reference document is consulted at authoring time, when deciding what the tool
should do. If a document would help a model debug a machine at 2am, it is a
skill; if it would help someone decide what to build, it is reference.
