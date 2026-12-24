#!/usr/bin/env bash
# Evidence for ergoplatform/sigmastate-interpreter#1196 ("v6.0.8" candidate), JsonCodecs.longEncoder:
#   sigmastate-interpreter 8987eab5f (branch v6.0.8-candidate), published locally as 6.0.8-cand-8987eab5;
#   ergoplatform/ergo v6.0.9 branch at 0470b3a52, built once on its own sigma 6.0.7 and once on that candidate.
# LongJsonProbeSpec.scala (beside this file) is copied into ergo's test tree and run on both. It encodes generated
# headers and transactions with the node's ApiCodecs and prints the JSON kind of four Long fields.
#
# Claim: header timestamp and nBits, output value and asset amount are JSON numbers on 6.0.7 and JSON strings on the
# candidate.
# What counts against it: any other kind for one of the four fields on either version, or a mix of kinds.
# Not tested: an HTTP route, a live node, the node's panel, any client.
# The last line is "VERDICT: as claimed" (exit 0) or "VERDICT: NOT as claimed" (exit 1); exit 2 is a setup failure.
#
# Needs: git, sbt, JDK 8 (JAVA_HOME_8_X64 on a GitHub-hosted runner, else JDK8_HOME), network access to github.com and
# to sbt's repositories.
# Touches: only WORKDIR (default: a new temporary directory, printed at the start and kept; the candidate is published
# to an ivy home inside it), apart from coursier's cache and sbt's socket directory (XDG_RUNTIME_DIR).
# Stop: Ctrl-C at any point; nothing runs in the background.
# Quick mode: none. One sigma publish and two ergo test runs.
set -uo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
WORKDIR="${WORKDIR:-$(mktemp -d)}"; mkdir -p "$WORKDIR"; WORKDIR="$(cd "$WORKDIR" && pwd)"; echo "WORKDIR=$WORKDIR"
for t in git sbt sha256sum; do command -v "$t" >/dev/null || { echo "missing tool: $t" >&2; exit 2; }; done
export XDG_RUNTIME_DIR="${XDG_RUNTIME_DIR:-/tmp/sr-$(id -u)}"; mkdir -p "$XDG_RUNTIME_DIR"
J8="${JAVA_HOME_8_X64:-${JDK8_HOME:-}}"
[[ -n $J8 && -x $J8/bin/java ]] || { echo "no JDK 8 (set JDK8_HOME)" >&2; exit 2; }
echo "JDK 8: $("$J8/bin/java" -version 2>&1 | head -1)"

SIGMA_SHORT=8987eab5f; ERGO_SHORT=0470b3a52; V=6.0.8-cand-8987eab5
IVY=("-Dsbt.ivy.home=$WORKDIR/ivy" "-Divy.home=$WORKDIR/ivy")

fetch() {  # $1 = repository, $2 = directory, $3 = branch, $4 = commit
  [[ -d $2/.git ]] || git clone -q --filter=blob:none "https://github.com/ergoplatform/$1.git" "$2" || exit 2
  git -C "$2" fetch -q origin "$3" || echo "branch $3 is gone; trying the commit in the clone"
  git -C "$2" checkout -q --force --detach "$4" || { echo "$1: no commit $4" >&2; exit 2; }
  echo "$1: tested $(git -C "$2" rev-parse HEAD); $3 now $(git -C "$2" rev-parse -q --verify FETCH_HEAD || echo unknown)"
}
fetch sigmastate-interpreter "$WORKDIR/sigma" v6.0.8-candidate "$SIGMA_SHORT"
fetch ergo "$WORKDIR/ergo" v6.0.9 "$ERGO_SHORT"

( cd "$WORKDIR/sigma" && timeout 1800 sbt -java-home "$J8" -batch "${IVY[@]}" "++2.12.21" \
    "set every version := \"$V\"" "sigma/publishLocal" ) > "$WORKDIR/sigma-publish.log" 2>&1 \
  || { tail -30 "$WORKDIR/sigma-publish.log"; echo "sigma publish failed" >&2; exit 2; }
[[ -d $WORKDIR/ivy/local/org.scorexfoundation/sigma-state_2.12/$V ]] || { echo "candidate not published" >&2; exit 2; }

DEST=src/test/scala/org/ergoplatform/http/routes/LongJsonProbeSpec.scala
cp "$here/LongJsonProbeSpec.scala" "$WORKDIR/ergo/$DEST" || exit 2
sha256sum "$here/LongJsonProbeSpec.scala"

bad=()
probe() {  # $1 = label, $2 = SIGMASTATE_VERSION or "", $3 = the kind every field must have
  local log="$WORKDIR/ergo-$1.log"
  ( cd "$WORKDIR/ergo" && if [[ -n $2 ]]; then export SIGMASTATE_VERSION="$2"; else unset SIGMASTATE_VERSION; fi
    timeout 1800 sbt -java-home "$J8" -batch "${IVY[@]}" "testOnly *LongJsonProbeSpec" \
      "show Test / dependencyClasspath" ) > "$log" 2>&1
  local rc=$?
  sed -i 's/\x1b\[[0-9;]*m//g' "$log"
  echo "== ergo on sigma $1 (sbt exit $rc)"
  local cp  # only the lines `show` prints; the rest of the log also names the previous build's jars
  cp="$(grep 'Attributed(' "$log" | grep -oE 'sigma-state_2\.12/[0-9][A-Za-z0-9.-]*' | sort -u | paste -sd ' ' -)"
  echo "   sigma-state on the class path: $cp"
  [[ $cp == "sigma-state_2.12/$1" ]] || bad+=("$1: the class path has '$cp'")
  grep '^PROBE' "$log" | sed 's/^/   | /'
  grep -oE 'Tests: succeeded [0-9]+, failed [0-9]+' "$log" | sed 's/^/   /'
  [[ $rc == 0 ]] || bad+=("$1: sbt exit $rc")
  local f k
  for f in header.timestamp header.nBits value amount; do
    k="$(grep '^PROBE' "$log" | grep -oE "(^| )$f=[A-Za-z,]+" | sed 's/.*=//')"
    [[ $k == "$3" ]] || bad+=("$1: $f is '$k', claimed $3")
  done
}
probe 6.0.7 "" Number
probe "$V" "$V" String

if [[ ${#bad[@]} == 0 ]]; then echo "VERDICT: as claimed"; exit 0; fi
printf '   %s\n' "${bad[@]}"; echo "VERDICT: NOT as claimed"; exit 1
