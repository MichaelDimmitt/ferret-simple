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
  Runs a handful of read-only probes and prints what it found. Every finding
  names the command that produced it, so you can re-run it by hand.

STATES
  ok      checked, and fine
  FAIL    checked, and broken -- this blocks work
  warn    checked, and worth knowing, but not blocking
  ????    could NOT be checked. This is not the same as fine.
  n/a     does not apply to this machine

EXIT CODES
  0  clean
  1  at least one blocker
  2  no blockers, but something could not be checked
  3  ferret itself could not run

  2 is never collapsed into 0. A silent omission is a false green.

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
# Accumulated as TAB-separated lines: STATE TITLE DETAIL COMMAND REMEDY. Held
# in a file rather than a variable because a subshell in a pipeline cannot
# write back to its parent, and several probes below run in one.
#
# COMMAND is new here and is not optional: PLAN.md makes "every finding names
# the command that produced it" an invariant. A finding you cannot reproduce
# by hand is a claim, not a measurement.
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
n_warn=0
n_unknown=0
n_na=0

TAB=$(printf '\t')

finding() {
  # finding STATE TITLE DETAIL COMMAND [REMEDY]
  printf '%s\t%s\t%s\t%s\t%s\n' "$1" "$2" "$3" "$4" "${5:-}" >>"$findings"
  case "$1" in
    GO)      n_go=$((n_go + 1)) ;;
    NO-GO)   n_nogo=$((n_nogo + 1)) ;;
    WARN)    n_warn=$((n_warn + 1)) ;;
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
  if [ "$skew" -le 300 ]; then
    finding GO "Clock skew" "${skew}s from network time" "$cmd"
  else
    finding NO-GO "Clock skew" "${skew}s from network time; TLS and tokens fail past ~300s" "$cmd" \
      "sudo sntp -sS time.apple.com   # or enable automatic time sync"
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
    finding NO-GO "Disk space" "${mb}MB free; installs and builds will fail" "$cmd" \
      "free space on this volume, then re-run"
  else
    finding GO "Disk space" "${mb}MB free" "$cmd"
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
        finding NO-GO "Inodes" "${ipct}% used; writes fail with space still free" "$cmd" \
          "delete unused files or node_modules trees on this volume"
      else
        finding GO "Inodes" "${ipct}% used" "$cmd"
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
  # sourced twice. bootstrap.sh called this NO-GO; here it is a warning.
  #
  # The reason is the no-false-positives invariant. Duplicates block nothing.
  # Making them a blocker means a NO-GO headline and exit 1 on a large share
  # of working developer machines, which is exactly how a tool gets ignored --
  # and an ignored tool has failed completely rather than partially.
  cmd='printf %s "$PATH" | tr : "\n"'
  n=$(printf '%s' "${PATH:-}" | tr ':' '\n' | grep -c .) || n=0
  u=$(printf '%s' "${PATH:-}" | tr ':' '\n' | grep . | sort -u | wc -l | tr -d ' ') || u=0
  if [ "$n" -eq 0 ]; then
    finding UNKNOWN "PATH" "empty or unreadable" "$cmd"
  elif [ "$n" -ne "$u" ]; then
    finding WARN "PATH" "$n entries, $u unique — $((n - u)) duplicated" "$cmd" \
      "de-duplicate PATH in your shell rc"
  else
    finding GO "PATH" "$n entries, no duplicates" "$cmd"
  fi
}

# --- run --------------------------------------------------------------------

probe_clock
probe_disk
probe_inodes
probe_arch
probe_libc
probe_path

n_ran=$((n_go + n_nogo + n_warn + n_unknown + n_na))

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
# Plain text a model parses without ceremony, and a human reads in a hurry.
# Markers are words, not colour: they survive a pipe, a CI log, and a
# colourblind reader. UNKNOWN is never the same glyph as GO.

printf 'VERDICT  %s\n' "$headline"
printf '         %s\n' "$headline_detail"
printf '\n'

# Order is severity: blockers, then what could not be checked, then warnings,
# then the passed count. What could not be checked ranks ABOVE warnings on
# purpose -- PLAN.md: a gap in the picture is stated as prominently as a
# failure.
for state in NO-GO UNKNOWN WARN GO N/A; do
  c=$(grep -c "^$state$TAB" "$findings" 2>/dev/null) || c=0
  [ "$c" -gt 0 ] || continue

  case "$state" in
    NO-GO)   title="Blockers" ;;
    UNKNOWN) title="Could not check" ;;
    WARN)    title="Warnings" ;;
    GO)      title="Passed" ;;
    N/A)     title="Not applicable" ;;
  esac

  printf '%s (%s)\n' "$title" "$c"
  [ "$state" = UNKNOWN ] && printf '  These were not verified. That is not the same as verified-good.\n'

  while IFS="$TAB" read -r st ti de cd rem; do
    [ "$st" = "$state" ] || continue
    case "$st" in
      GO)      glyph="ok  " ;;
      NO-GO)   glyph="FAIL" ;;
      WARN)    glyph="warn" ;;
      UNKNOWN) glyph="????" ;;
      N/A)     glyph="n/a " ;;
    esac
    printf '  %s %-22s %s\n' "$glyph" "$ti" "$de"
    [ -n "$cd" ]  && printf '       from:   %s\n' "$cd"
    [ -n "$rem" ] && printf '       remedy: %s\n' "$rem"
  done <"$findings"
  printf '\n'
done

exit "$exit_code"
