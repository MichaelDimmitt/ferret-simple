#!/bin/sh
# ferret.sh — take a picture of this machine, name the gaps, hand both to a model.
#
#   sh ferret.sh              # the report
#   sh ferret.sh --help
#
# The bet: deterministic measurement, model-driven judgment. This script
# measures and reports. It does not diagnose, rank by cleverness, or fix. A
# model reads the output and does those, because a model adapts to machines
# the author never saw and code does not. See SPIRIT.md.
#
# Invariants (PLAN.md), each of which is a failed milestone if violated:
#   - POSIX sh. No bash, no jq, no python, no compiled anything. It runs on
#     the machine that has nothing, which is the machine it is for.
#   - Read-only. Always. No install, fetch, write, config change, or service
#     start -- not behind a flag.
#   - Never reads a secret. Presence and permissions only, never contents.
#   - UNKNOWN is never GO. "Could not check" and "checked, fine" are different
#     answers and must never render alike.
#   - Every finding names the command that produced it, so the reader can
#     re-run it by hand and see the same thing.
#
# Derived from ../project-ferret/ferret/bootstrap.sh, which had a defect
# record behind it. What changed and why is recorded at each site.

set -u

# Exit codes. 2 is NEVER collapsed into 0: "I could not check" is not "fine".
EXIT_OK=0
EXIT_NOGO=1
EXIT_UNKNOWN=2
EXIT_CANNOT=3

usage() {
  cat <<'EOF'
ferret.sh — a picture of this machine, and the gaps in it.

USAGE
  sh ferret.sh [options]

OPTIONS
  --help        this text

WHAT IT DOES
  Runs read-only probes and prints what it found, one measurement per line,
  each with the command that produced it. It does not rank findings or
  propose fixes -- the output is meant to be read by a model that will do
  both with context this script does not have.

  GO measured, fine · NO-GO measured, broken · UNKNOWN not measured, which
  is not the same as fine · N/A does not apply here.

EXIT CODES
  0 clean · 1 blocker · 2 something could not be checked · 3 ferret itself
  could not run. 2 is never collapsed into 0; a silent omission is a false
  green.

It installs nothing, writes nothing, and never opens a secret.
EOF
}

while [ $# -gt 0 ]; do
  case "$1" in
    --help|-h) usage; exit "$EXIT_OK" ;;
    *) printf 'ferret: unknown option: %s\n' "$1" >&2
       printf 'try: sh ferret.sh --help\n' >&2
       exit "$EXIT_CANNOT" ;;
  esac
done

# --- findings ---------------------------------------------------------------
#
# Accumulated as TAB-separated lines: STATE TITLE DETAIL COMMAND. Held in a
# file rather than a variable because a subshell in a pipeline cannot write
# back to its parent, and several probes below run in one.
#
# COMMAND is not optional: PLAN.md makes "every finding names the command that
# produced it" an invariant. A finding you cannot reproduce by hand is a
# claim, not a measurement.
#
# There is deliberately NO remedy field. The reader of this output is a model
# deciding what to do for a specific user on a specific machine, and a remedy
# written here is a guess made without any of that context -- the macOS `sntp`
# line fires on Linux, "fix your shell rc" cannot say which rc. Proposing
# fixes is the model's half (SPIRIT.md: "the AI is the flexible half"; PLAN.md
# puts remediation in the not-building table). A canned string is worse than
# none, because it looks authoritative enough to be deferred to instead of
# reasoned past.
#
# DETAIL states the measurement, and where there are numbers behind it, states
# them as key=value alongside the prose. The model should not have to parse
# English back into the integers the script already had.
#
# The delimiter is a tab, not the `|` bootstrap.sh used. Adding the command
# field made `|` unusable: the first probe carrying a pipeline (`curl ... |
# grep ...`) split into extra fields, and `grep -i ^date:` was rendered as
# that finding's remedy. Caught by running it. A tab cannot appear in these
# strings; if a future probe needs one, it must escape it here.

findings=$(mktemp 2>/dev/null) || {
  echo "ferret: no writable temp dir; cannot accumulate findings" >&2
  exit "$EXIT_CANNOT"
}
trap 'rm -f "$findings"' EXIT HUP INT TERM

n_go=0
n_nogo=0
n_unknown=0
n_na=0

TAB=$(printf '\t')

finding() {
  # finding STATE TITLE DETAIL COMMAND
  printf '%s\t%s\t%s\t%s\n' "$1" "$2" "$3" "$4" >>"$findings"
  case "$1" in
    GO)      n_go=$((n_go + 1)) ;;
    NO-GO)   n_nogo=$((n_nogo + 1)) ;;
    UNKNOWN) n_unknown=$((n_unknown + 1)) ;;
    N/A)     n_na=$((n_na + 1)) ;;
  esac
}

# --- probes -----------------------------------------------------------------
#
# M0 is the skeleton: clock, disk, inodes, arch, libc, PATH. The substance --
# six layers of real checks -- is M1. These are the ones whose answer is
# unambiguous and whose cost is a few milliseconds.

probe_clock() {
  cmd='curl -sI --max-time 5 https://example.com | grep -i ^date:'
  if ! command -v curl >/dev/null 2>&1; then
    finding UNKNOWN "Clock skew" "no curl on this machine; cannot reach a time reference" "$cmd"
    return
  fi
  remote=$(curl -sI --max-time 5 https://example.com 2>/dev/null \
           | grep -i '^date:' | cut -d' ' -f2- | tr -d '\r')
  if [ -z "$remote" ]; then
    finding UNKNOWN "Clock skew" "no network reference reachable" "$cmd"
    return
  fi
  # Neither GNU -d nor BSD -j -f is portable; try both, and report honestly
  # rather than guessing when neither parses.
  r_epoch=$(date -u -d "$remote" '+%s' 2>/dev/null \
            || date -u -j -f '%a, %d %b %Y %H:%M:%S %Z' "$remote" '+%s' 2>/dev/null) || r_epoch=""
  l_epoch=$(date -u '+%s' 2>/dev/null) || l_epoch=""
  if [ -z "$r_epoch" ] || [ -z "$l_epoch" ]; then
    finding UNKNOWN "Clock skew" "could not parse the remote date: $remote" "$cmd"
    return
  fi
  skew=$((l_epoch - r_epoch))
  [ "$skew" -lt 0 ] && skew=$((-skew))
  # 300s is the threshold where TLS handshakes and signed tokens start being
  # rejected. Stated in the detail so the model can weigh a near-miss itself
  # rather than trusting the side of the line the script put it on.
  if [ "$skew" -le 300 ]; then
    finding GO "Clock skew" "skew_s=$skew threshold_s=300; local clock agrees with network time" "$cmd"
  else
    finding NO-GO "Clock skew" "skew_s=$skew threshold_s=300; past this TLS handshakes and signed tokens are rejected" "$cmd"
  fi
}

probe_disk() {
  # -P forces POSIX output: one line per filesystem, no wrapping on long
  # device names. Without it the column offsets move and the parse is wrong.
  cmd='df -Pk .'
  avail=$(df -Pk . 2>/dev/null | awk 'NR==2 {print $4}') || avail=""
  case "$avail" in
    ''|*[!0-9]*) finding UNKNOWN "Disk space" "df did not report a usable figure" "$cmd"; return ;;
  esac
  mb=$((avail / 1024))
  if [ "$mb" -lt 500 ]; then
    finding NO-GO "Disk space" "free_mb=$mb threshold_mb=500; installs and builds fail below this" "$cmd"
  else
    finding GO "Disk space" "free_mb=$mb threshold_mb=500" "$cmd"
  fi
}

probe_inodes() {
  # Inode exhaustion looks exactly like a full disk to npm, with plenty of
  # bytes free.
  #
  # bootstrap.sh hardcoded field 8, which is the macOS layout (9 fields,
  # %iused at 8). Linux `df -Pi` prints 6 fields with IUse% at 5, so the
  # hardcoded column read "Mounted on" there and fell through to UNKNOWN --
  # a check that silently did nothing on half its target platforms. Find the
  # percentage column from the header instead of assuming where it sits.
  #
  # The two spellings are macOS `%iused` and Linux `IUse%`. Match case-
  # insensitively on "use" with a % on either end; the trailing "d" on the
  # macOS spelling is why an anchored /^%?iuse%?$/ finds neither.
  cmd='df -Pi .'
  ipct=$(df -Pi . 2>/dev/null | awk '
    NR==1 {
      for (i = 1; i <= NF; i++) {
        f = tolower($i)
        if (f ~ /^%?i?used?%?$/ && f ~ /%/) col = i
      }
      next
    }
    NR==2 && col { gsub(/%/, "", $col); print $col }
  ') || ipct=""
  case "$ipct" in
    ''|*[!0-9]*)
      finding UNKNOWN "Inodes" "this platform's df does not report inode use" "$cmd" ;;
    *)
      if [ "$ipct" -ge 95 ]; then
        finding NO-GO "Inodes" "used_pct=$ipct threshold_pct=95; writes fail here with bytes still free" "$cmd"
      else
        finding GO "Inodes" "used_pct=$ipct threshold_pct=95" "$cmd"
      fi ;;
  esac
}

probe_arch() {
  cmd='uname -m'
  a=$(uname -m 2>/dev/null) || a=""
  if [ -z "$a" ]; then
    finding UNKNOWN "Architecture" "uname -m failed" "$cmd"
  else
    finding GO "Architecture" "$a" "$cmd"
  fi
}

probe_libc() {
  # Which libc decides whether a prebuilt binary runs at all. musl and glibc
  # are the split that matters, and Alpine is the common musl case.
  cmd='uname -s; ldd --version'
  case "$(uname -s 2>/dev/null)" in
    Darwin) finding N/A "libc" "darwin uses libSystem; the musl/glibc split does not apply" "uname -s"; return ;;
    Linux)  : ;;
    *)      finding UNKNOWN "libc" "not determined on this OS" "$cmd"; return ;;
  esac
  if [ -f /etc/alpine-release ]; then
    finding GO "libc" "musl (alpine)" "cat /etc/alpine-release"
  elif ldd --version 2>&1 | grep -qi musl; then
    finding GO "libc" "musl" "ldd --version"
  elif ldd --version 2>&1 | grep -qi 'glibc\|gnu libc'; then
    finding GO "libc" "glibc" "ldd --version"
  else
    finding UNKNOWN "libc" "ldd did not identify a flavour" "ldd --version"
  fi
}

probe_path() {
  # Duplicate PATH entries slow every exec and usually mean a shell rc was
  # sourced twice. bootstrap.sh called this NO-GO, which would exit 1 on a
  # large share of perfectly healthy machines.
  #
  # It is neither. The script reports the count and lets the model weigh it:
  # duplicates matter when the question is "why is my shell slow" or "why does
  # the wrong binary win", and are irrelevant when the question is anything
  # else. That is a judgment about the user's goal, which the script does not
  # have and the model does.
  cmd='printf %s "$PATH" | tr : "\n"'
  n=$(printf '%s' "${PATH:-}" | tr ':' '\n' | grep -c .) || n=0
  u=$(printf '%s' "${PATH:-}" | tr ':' '\n' | grep . | sort -u | wc -l | tr -d ' ') || u=0
  if [ "$n" -eq 0 ]; then
    finding UNKNOWN "PATH" "empty or unreadable" "$cmd"
  else
    finding GO "PATH" "entries=$n unique=$u duplicated=$((n - u))" "$cmd"
  fi
}

# --- Layer 6: git -----------------------------------------------------------
#
# Ported from ../project-ferret/manifest/06-git.json. The probes and the
# reasoning are that manifest's; the severities are re-derived under the rule
# in PLAN.md M1 -- "machine unusable" ports as NO-GO, a workflow judgment
# reports its measurement and lets the model weigh it.
#
# Two deliberate departures from the manifest's severity, both recorded in
# PLAN.md:
#   - git.present is `blocker` there. Git being absent does not make the
#     machine unusable; it makes this layer unmeasurable, which is UNKNOWN.
#   - git.repo.shallow resolves `unknown` (older git, no --is-shallow-
#     repository) to NO-GO there, calling it "the honest outcome". It is not:
#     could-not-determine is exactly UNKNOWN, and collapsing it into a
#     blocker is the false-green invariant inverted.

probe_git() {
  # This layer's root. Every check below asks git a question, so when git is
  # absent they would all fail for one reason and report five findings where
  # there is one.
  if ! command -v git >/dev/null 2>&1; then
    finding UNKNOWN "Git" "git not installed; nothing in this layer could be measured" "command -v git"
    return
  fi

  if [ "$(git rev-parse --is-inside-work-tree 2>/dev/null || echo no)" != true ]; then
    finding N/A "Git repo" "not a git repository; repo checks do not apply here" "git rev-parse --is-inside-work-tree"
    return
  fi

  # safe.directory first: git refuses to operate on a repo owned by another
  # user -- routine in containers, on mounted volumes, after a sudo checkout --
  # and that refusal stops every git command dead. Without this check the
  # probes below fail with no explanation. There is no direct query for "would
  # git refuse this", so detect by trying a harmless command and inspecting
  # the failure.
  if ! git status --porcelain >/dev/null 2>&1; then
    if git status 2>&1 | grep -q 'dubious ownership'; then
      finding NO-GO "Git safe.directory" "git refuses this repo as dubious ownership; every git command fails until it is trusted" \
        "git status --porcelain"
    else
      finding UNKNOWN "Git safe.directory" "git status failed for a reason other than ownership" "git status --porcelain"
    fi
    return
  fi

  probe_git_mid_operation
  probe_git_dirty
  probe_git_shallow
}

probe_git_mid_operation() {
  # A synthetic state belonging to no branch: a build result, a lockfile, or a
  # dependency tree measured now describes nothing that will exist afterwards.
  # NO-GO is not a taste call here. Detected by the marker files git itself
  # uses, which is how git's own prompt scripts do it.
  # The displayed command must be re-runnable as written. An earlier draft
  # showed a {a,b,c} brace expansion, which is bash-only and would fail in the
  # sh this tool insists on -- a command the reader cannot actually re-run is
  # the invariant broken quietly.
  cmd='d=$(git rev-parse --git-dir); ls -d "$d"/rebase-merge "$d"/rebase-apply "$d"/MERGE_HEAD "$d"/CHERRY_PICK_HEAD "$d"/BISECT_LOG 2>/dev/null'
  d=$(git rev-parse --git-dir 2>/dev/null) || d=""
  if [ -z "$d" ]; then
    finding UNKNOWN "Git operation" "could not locate the git dir" "git rev-parse --git-dir"
    return
  fi
  if [ -d "$d/rebase-merge" ] || [ -d "$d/rebase-apply" ]; then op=rebase
  elif [ -f "$d/MERGE_HEAD" ]; then op=merge
  elif [ -f "$d/CHERRY_PICK_HEAD" ]; then op=cherry-pick
  elif [ -f "$d/BISECT_LOG" ]; then op=bisect
  else op=""; fi

  if [ -n "$op" ]; then
    finding NO-GO "Git operation" "state=$op in progress; the tree belongs to no branch, so anything measured here describes a state that will not survive it" "$cmd"
  else
    branch=$(git rev-parse --abbrev-ref HEAD 2>/dev/null) || branch="unknown"
    finding GO "Git operation" "state=clean branch=$branch" "$cmd"
  fi
}

probe_git_dirty() {
  # Counts changed paths rather than listing them: filenames can be sensitive,
  # and the count is what the reader acts on.
  #
  # The manifest calls this `warning`; here it is a measurement with no
  # severity attached. An uncommitted tree is the normal state of active
  # development, and whether it matters depends entirely on the question being
  # asked -- irrelevant when debugging a DNS failure, decisive when asking why
  # a build is not reproducible. That is the model's call, not the script's.
  cmd='git status --porcelain | wc -l'
  n=$(git status --porcelain 2>/dev/null | wc -l | tr -d ' ') || n=""
  case "$n" in
    ''|*[!0-9]*) finding UNKNOWN "Git tree" "git status did not report a usable count" "$cmd" ;;
    0) finding GO "Git tree" "changed_paths=0; tree is clean" "$cmd" ;;
    *) finding GO "Git tree" "changed_paths=$n; a build from this tree is not reproducible by anyone else" "$cmd" ;;
  esac
}

probe_git_shallow() {
  # A shallow clone breaks anything that walks history: git describe,
  # changelog generation, tag-derived versions, release tooling that counts
  # commits since a tag. CI checkouts are shallow by default, so this is
  # common and usually invisible until a version string comes out wrong.
  cmd='git rev-parse --is-shallow-repository'
  s=$(git rev-parse --is-shallow-repository 2>/dev/null) || s=""
  case "$s" in
    false) finding GO "Git history" "shallow=false; full history present" "$cmd" ;;
    true)  finding GO "Git history" "shallow=true; history is truncated, so git describe and tag-derived versions will be wrong" "$cmd" ;;
    # Git older than 2.15 has no --is-shallow-repository. That is a gap in the
    # picture, not a finding about the repo.
    *)     finding UNKNOWN "Git history" "this git does not support --is-shallow-repository; depth not determined" "$cmd" ;;
  esac
}

# --- Layer 5: package manager -----------------------------------------------
#
# Ported from ../project-ferret/manifest/05-packagemanager.json.
#
# THIS LAYER IS WHERE THE NEVER-READ-A-SECRET INVARIANT IS TESTED FOR REAL.
# `.npmrc` holds auth tokens. The rule, from PLAN.md and AGENTS.md:
#
#     grep -c '_authToken' .npmrc      a COUNT.  permitted.
#     grep '_authToken=.*' .npmrc      the VALUE. forbidden.
#
# One character apart. Everything below that touches .npmrc either stats it or
# matches a NAMED non-secret setting anchored at start-of-line -- `^registry=`
# and `^ignore-scripts=` hold a URL and a boolean, and an auth line is spelled
# //host/:_authToken= which cannot match either anchor. No branch here emits
# the contents of a line it has not constrained to a known-safe key.
#
# The severities are re-derived per the M1 rule. The manifest marks
# pm.node_modules.present a blocker; it is not -- a repo with no install is a
# workflow state ("about to run npm ci"), not an unusable machine.

probe_pm() {
  # Everything in this layer is about a JS project. No package.json, no layer.
  if [ ! -f package.json ]; then
    finding N/A "Package manager" "no package.json here; package manager checks do not apply" "test -f package.json"
    return
  fi
  probe_pm_lockfiles
  probe_pm_declared
  probe_pm_node_modules
  probe_pm_npmrc
}

probe_pm_lockfiles() {
  # Two lockfiles means two package managers have run here, and the tree that
  # results depends on which one CI happens to invoke -- the classic cause of
  # "it resolved a different version on the build box". Zero is also a
  # finding: an unlocked install resolves fresh every time.
  #
  # Named as well as counted, unlike the manifest, which counted only. The
  # count is what a human acts on; the names are what a model needs to say
  # which one to delete.
  cmd='ls package-lock.json pnpm-lock.yaml yarn.lock bun.lockb bun.lock npm-shrinkwrap.json'
  n=0; names=""
  for f in package-lock.json pnpm-lock.yaml yarn.lock bun.lockb bun.lock npm-shrinkwrap.json; do
    if [ -f "$f" ]; then
      n=$((n + 1))
      names="${names:+$names,}$f"
    fi
  done
  case "$n" in
    1) finding GO "Lockfiles" "count=1 files=$names" "$cmd" ;;
    0) finding GO "Lockfiles" "count=0; no lockfile, so an install resolves fresh every time and is not reproducible" "$cmd" ;;
    *) finding GO "Lockfiles" "count=$n files=$names; more than one package manager has run here, so the resolved tree depends on which one runs next" "$cmd" ;;
  esac
}

probe_pm_declared() {
  # Reports the declared string, or what the lockfile implies when nothing is
  # declared. An inferred value is a real answer for a reader but not a pin --
  # corepack cannot enforce it -- so the two are labelled differently.
  #
  # Reads package.json, which is not a secret: it is a manifest committed to
  # the repo. The extraction is a sed on a named key, not a dump of the file.
  cmd="sed -n 's/.*\"packageManager\"[[:space:]]*:[[:space:]]*\"\\([^\"]*\\)\".*/\\1/p' package.json"
  pm=$(tr -d '\n' < package.json 2>/dev/null \
       | sed -n 's/.*"packageManager"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' | head -1) || pm=""
  if [ -n "$pm" ]; then
    finding GO "Package manager" "declared=$pm source=packageManager" "$cmd"
    probe_pm_version_matches "$pm"
    return
  fi
  # Nothing declared. Say what the lockfile implies rather than a bare "none".
  if   [ -f pnpm-lock.yaml ];     then inferred=pnpm
  elif [ -f yarn.lock ];          then inferred=yarn
  elif [ -f bun.lockb ] || [ -f bun.lock ]; then inferred=bun
  elif [ -f package-lock.json ];  then inferred=npm
  else inferred=""; fi
  if [ -n "$inferred" ]; then
    finding GO "Package manager" "declared=none inferred=$inferred source=lockfile; not a pin, so corepack cannot enforce it" "$cmd"
  else
    finding GO "Package manager" "declared=none inferred=none; nothing states which package manager this repo expects" "$cmd"
  fi
}

probe_pm_version_matches() {
  # packageManager pins an EXACT version, so this is the check most likely to
  # fire on a real repo. A major-version gap changes lockfile format and
  # resolution.
  #
  # Compares literally, and says so. Real semver range satisfaction is not
  # something to implement in sh -- an approximate comparison that looked
  # authoritative would be exactly the confidently-wrong logic this tool is
  # built to avoid. Equal or not-equal is honest and is what the pin means.
  pin=$1
  name=${pin%%@*}
  want=${pin#*@}
  want=${want%%+*}   # strip any +sha224 integrity suffix corepack allows
  [ -n "$name" ] && [ "$name" != "$pin" ] || return 0

  # MEASURED FROM OUTSIDE THE REPO, and that is the whole subtlety here.
  #
  # `pnpm --version` run inside a repo reports the PINNED version, not the
  # binary's own: pnpm reads packageManager from package.json and self-
  # downgrades. Verified on this machine -- the same binary says 1.0.0 against
  # a pnpm@1.0.0 pin in-repo and 10.12.1 from /tmp. Asking in-repo therefore
  # compares the pin against itself and can only ever answer "exact", which is
  # a check that cannot fail: it rendered `pinned=1.0.0 installed=1.0.0
  # match=exact` on a machine running pnpm 9.3.0. npm does not do this, which
  # is why the defect survived the first fixture.
  #
  # `cd /` is a subshell cd for the measurement only; the script's own working
  # directory is untouched, and nothing is written anywhere.
  cmd="(cd / && $name --version)   # outside the repo: in-repo, pnpm reports the pin"
  if ! command -v "$name" >/dev/null 2>&1; then
    finding UNKNOWN "Package manager version" "pinned=$name@$want but $name is not on PATH; installed version not determined" "$cmd"
    return
  fi
  have=$( (cd / 2>/dev/null && "$name" --version 2>/dev/null) | head -1 | tr -d ' \r') || have=""
  if [ -z "$have" ]; then
    finding UNKNOWN "Package manager version" "pinned=$name@$want but $name --version produced nothing" "$cmd"
  elif [ "$have" = "$want" ]; then
    finding GO "Package manager version" "pinned=$want installed=$have match=exact" "$cmd"
  else
    # Compared literally, and the finding says so. Real semver range
    # satisfaction is not something to implement in sh; an approximate
    # comparison that looked authoritative would be the confidently-wrong
    # logic this tool exists to avoid. The pin is an exact pin, so literal
    # inequality is exactly what it means to violate it.
    finding GO "Package manager version" "pinned=$want installed=$have match=no; the pin and the binary disagree, so installs here differ from a machine that honours the pin (literal comparison, not semver range satisfaction)" "$cmd"
  fi
}

probe_pm_node_modules() {
  # Gated on a lockfile existing, so a repo that genuinely has no dependencies
  # is not told to install them.
  #
  # Deliberately does NOT try to verify node_modules AGREES with the lockfile.
  # Doing that honestly means resolving the full tree: slow, needs network,
  # and is what the package manager does on install. Claiming agreement from a
  # directory listing would be the half-verified assertion this tool exists
  # not to make. The mtime comparison below is the honest limit.
  lock=""
  for f in package-lock.json pnpm-lock.yaml yarn.lock; do
    [ -f "$f" ] && { lock="${lock:+$lock }$f"; }
  done
  [ -n "$lock" ] || return 0

  if [ ! -d node_modules ]; then
    finding GO "Dependencies" "node_modules=absent lockfiles=$(echo "$lock" | tr ' ' ','); nothing is installed here yet" "test -d node_modules"
    return
  fi

  # A lockfile modified after the last install -- the normal result of pulling
  # a branch that changed dependencies -- means the installed tree no longer
  # matches what is committed. `-nt` is POSIX test. This detects the common
  # case (git updated the lockfile) and cannot detect a hand-edited
  # node_modules; that limit is stated in the finding rather than papered over.
  # Check EVERY lockfile present, not the first one found. An earlier draft
  # broke out of the loop at the first hit, so on a repo with two lockfiles it
  # compared node_modules against package-lock.json while pnpm-lock.yaml was
  # the newer one -- reporting stale=no over a genuinely stale tree. Caught by
  # a fixture built with two lockfiles precisely because "count > 1" is itself
  # one of this layer's findings.
  cmd='for f in package-lock.json pnpm-lock.yaml yarn.lock; do test "$f" -nt node_modules && echo "$f"; done'
  stale=""
  for f in $lock; do
    [ "$f" -nt node_modules ] && stale="${stale:+$stale,}$f"
  done
  names=$(echo "$lock" | tr ' ' ',')
  if [ -n "$stale" ]; then
    finding GO "Dependencies" "node_modules=present lockfiles=$names stale=yes newer=$stale; the lockfile is newer than the install, so the tree is not what is committed (mtime comparison; a hand-edited tree cannot be detected this way)" "$cmd"
  else
    finding GO "Dependencies" "node_modules=present lockfiles=$names stale=no (mtime comparison only; agreement with the lockfile is not verified)" "$cmd"
  fi
}

probe_pm_npmrc() {
  # See the layer header. Presence by stat; auth by COUNT only; the two
  # readable settings are named keys anchored at start-of-line.
  if [ ! -f .npmrc ]; then
    finding N/A ".npmrc" "no repo-local .npmrc; install behaviour is not modified here" "test -f .npmrc"
    return
  fi

  # Presence, by stat, without opening the file. A repo-local .npmrc is
  # completely legitimate -- it is how private registries and scopes are
  # configured. Surfaced so the reader knows install behaviour here is
  # influenced by a file they may not have read; not an accusation.
  finding GO ".npmrc" "present=yes; install behaviour here is modified by this file" "test -f .npmrc"

  # A COUNT of matching lines. Never the line, never the value. Whether that
  # token is valid, correctly scoped, or points at the right host is
  # permanently unverifiable and is not guessed at.
  n=$(grep -c '_authToken' .npmrc 2>/dev/null) || n=0
  case "$n" in ''|*[!0-9]*) n=0 ;; esac
  if [ "$n" -gt 0 ]; then
    finding GO ".npmrc auth" "auth_lines=$n; a credential is configured here. Ferret reports only that such a line exists -- it does not read the value, and cannot say whether the token is valid or correctly scoped" \
      "grep -c '_authToken' .npmrc"
  else
    finding GO ".npmrc auth" "auth_lines=0" "grep -c '_authToken' .npmrc"
  fi

  # A named non-secret line, anchored at start-of-line so the pattern can only
  # capture the registry setting. Safe because registry= holds a URL; an auth
  # line is spelled //host/:_authToken= and cannot match ^registry=.
  reg=$(grep '^registry=' .npmrc 2>/dev/null | head -1 | cut -d= -f2-) || reg=""
  if [ -n "$reg" ]; then
    finding GO ".npmrc registry" "registry=$reg; packages come from here, not necessarily the public default" "grep '^registry=' .npmrc"
  else
    finding GO ".npmrc registry" "registry=unset; the public default applies" "grep '^registry=' .npmrc"
  fi

  # ignore-scripts=true blocks lifecycle scripts: a hardening measure, and
  # also a cause of packages that appear installed but were never built, since
  # native modules compile in a postinstall. Reported either way -- the reader
  # needs to know which regime they are in when an install "succeeds" and the
  # module is missing its binary.
  ign=$(grep '^ignore-scripts=' .npmrc 2>/dev/null | head -1 | cut -d= -f2-) || ign=""
  if [ -n "$ign" ]; then
    finding GO ".npmrc ignore-scripts" "ignore_scripts=$ign; lifecycle scripts are affected, so native modules may install without being built" "grep '^ignore-scripts=' .npmrc"
  else
    finding GO ".npmrc ignore-scripts" "ignore_scripts=unset (default false)" "grep '^ignore-scripts=' .npmrc"
  fi
}

# --- run --------------------------------------------------------------------

probe_clock
probe_disk
probe_inodes
probe_arch
probe_libc
probe_path
probe_pm
probe_git

n_ran=$((n_go + n_nogo + n_unknown + n_na))

# The headline. Blockers outrank unknowns, because a found blocker is a decided
# answer and reporting it as "unknown" buries the one thing the reader must act
# on. Unknowns outrank clean, because a gap in the picture is not a clean
# picture.
#
# bootstrap.sh printed "VERDICT UNKNOWN" while exiting 1, so a human and a CI
# job read the same run differently. THE HEADLINE AND THE EXIT CODE AGREE.
# Both are computed here, together, from the same counts, so they cannot drift.
if [ "$n_nogo" -gt 0 ]; then
  headline="NO-GO"
  headline_detail="$n_nogo blocker(s) found"
  exit_code="$EXIT_NOGO"
elif [ "$n_unknown" -gt 0 ]; then
  headline="UNKNOWN"
  headline_detail="no blockers, but $n_unknown check(s) could not be run — that is not the same as fine"
  exit_code="$EXIT_UNKNOWN"
else
  headline="GO"
  headline_detail="$n_ran checks ran, nothing blocking"
  exit_code="$EXIT_OK"
fi

# --- output -----------------------------------------------------------------
#
# The reader is a model deciding what to do for a user. So this is a flat list
# of measurements, not a dashboard.
#
# What was cut, and why, since a renderer only ever grows back:
#   - Severity sections (Blockers/Warnings/Passed). Grouping by severity is
#     ranking, and ranking against the user's actual goal is the model's job.
#     It also cost one full pass over the findings file per state.
#   - Glyph column (ok/FAIL/????). The state is already the first word.
#   - Column padding. Alignment is for eyes, and a long title silently shifted
#     every column after it.
# The state word stays, because GO / NO-GO / UNKNOWN is not a ranking -- it is
# part of the measurement, and UNKNOWN especially is a fact the model cannot
# recover any other way.

printf 'VERDICT %s — %s\n\n' "$headline" "$headline_detail"

# One pass, source order. Each finding is two lines: the measurement, and the
# command that produced it, so any line can be re-run by hand.
while IFS="$TAB" read -r st ti de cd; do
  printf '%s %s: %s\n' "$st" "$ti" "$de"
  [ -n "$cd" ] && printf '  $ %s\n' "$cd"
done <"$findings"

# UNKNOWN is never GO. Said once, in words, at the point where it is
# actionable -- a model reading a report cannot otherwise distinguish
# "checked, fine" from "silently skipped", and that difference is the whole
# reason this state exists.
if [ "$n_unknown" -gt 0 ]; then
  printf '\n%s check(s) above are UNKNOWN: not measured, which is not the same as fine.\n' "$n_unknown"
fi

exit "$exit_code"
