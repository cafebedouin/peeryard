#!/usr/bin/env bash
# The transaction rules of the Scala node v6.0.9 that start at a fixed block height, checked on ergo-node-rust main:
#   from 1885000  at most one data input repeats another (rule 110, txDataInputsUnique)
#   from 1885000  storage-rent claims name distinct outputs (rule 125, txRentDistinctOutputs)
#   from 1948240  an output whose stored bytes cannot be read back is refused (rule 126, txUnreadableOutput)
#   from 1951593  Coll.startsWith and Coll.endsWith fail when they are evaluated
# Subjects:
#   mwaddip/ergo-node-rust  9c15411833... (main), which pins
#   mwaddip/sigma-rust      a7656774b6...
# Claim:
#   1. on the pinned library the three tests in tests.patch fail; with fix.patch they pass, and so do the full unit
#      suites of the two crates it changes;
#   2. the node's own transaction validator accepts every row of cases.tsv, also those v6.0.9 refuses; built with
#      fix.patch it agrees with v6.0.9 on every row.
# The v6.0.9 column of cases.tsv is the verdict of the release jar (sha256 bbc0ae76...4fbe6) on the same bytes; this
# script does not run the jar.
# The last line is "VERDICT: as claimed" (exit 0) or "VERDICT: NOT as claimed" (exit 1).
#
# Needs: git, a Rust toolchain (cargo), about 8 GB of disk, network access to github.com and crates.io.
# Writes only under WORKDIR (default: a new temporary directory, printed at the start and kept), apart from what cargo
# and rustup keep in their own caches.
#   bash run.sh      # tests.patch, fix.patch, node_check.rs and cases.tsv must sit beside this script
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
for f in tests.patch fix.patch node_check.rs cases.tsv; do [[ -f "$HERE/$f" ]] || { echo "missing $HERE/$f" >&2; exit 2; }; done
for t in git cargo; do command -v "$t" >/dev/null || { echo "missing tool: $t" >&2; exit 2; }; done
WORKDIR="${WORKDIR:-$(mktemp -d)}"; mkdir -p "$WORKDIR"; WORKDIR="$(cd "$WORKDIR" && pwd)"; echo "WORKDIR=$WORKDIR"
NODE=9c1541183da2963352fc07dc3242612efbdb4155
LIB=a7656774b6d31d3425706136159d03664c646e0a
T_IN=repeated_data_inputs_and_rent_outputs_are_refused_from_height_1885000
T_OUT=an_output_that_does_not_read_back_is_refused_from_height_1948240
T_COLL=starts_with_and_ends_with_fail_from_height_1951593
status=0
bad(){ echo "  NOT as claimed: $*"; status=1; }

git clone -q https://github.com/mwaddip/sigma-rust.git "$WORKDIR/lib"; git -C "$WORKDIR/lib" checkout -q "$LIB"
git clone -q https://github.com/mwaddip/ergo-node-rust.git "$WORKDIR/node"; git -C "$WORKDIR/node" checkout -q "$NODE"
echo "library $(git -C "$WORKDIR/lib" rev-parse HEAD)"; echo "node    $(git -C "$WORKDIR/node" rev-parse HEAD)"
grep -q "sigma-rust.git\", rev = \"${LIB:0:8}\"" "$WORKDIR/node/Cargo.toml" || { echo "the node does not pin $LIB" >&2; exit 3; }

# one test by name: prints its result line; "1 passed" or "1 failed" is required, so a build error is not a failure
one(){ # crate, test, expected word
  local log="$WORKDIR/$3-$2.log"
  ( cd "$WORKDIR/lib" && cargo test -p "$1" --all-features --lib "$2" ) > "$log" 2>&1 || true
  echo "  $1 $2: $(grep -oE '^test result: .* [0-9]+ failed' "$log" || echo 'did not run')"
  grep -qE "^test .*$2 \.\.\. $3\$" "$log" || { bad "$2 is not '$3'"; tail -20 "$log"; }
}
suite(){ # crate
  local log="$WORKDIR/suite-$1.log"
  if ( cd "$WORKDIR/lib" && cargo test -p "$1" --all-features --lib ) > "$log" 2>&1
  then echo "  $1 unit suite: $(grep -E '^test result' "$log")"; else bad "$1 unit suite"; grep -E 'FAILED|^error' "$log" | head -20; fi
}
node(){ # expected: "v6.0.9" (agrees on every row) or "accept" (accepts every row)
  local log="$WORKDIR/node-$1.log"
  ( cd "$WORKDIR/node" && cargo run -q -p ergo-validation --example node_check -- "$HERE/cases.tsv" ) > "$log" 2> "$log.err" || { bad "node build or run"; tail -20 "$log.err"; return; }
  sed 's/^/  /' "$log"
  [[ $(grep -c '^RESULT' "$log") == $(wc -l < "$HERE/cases.tsv") ]] || bad "row count"
  if [[ $1 == accept ]]; then ! grep '^RESULT' "$log" | grep -qv 'node=ACCEPT' || bad "a row is not accepted"
  else awk '/^RESULT/{split($4,a,"=");split($5,b,"=");if(a[2]!=b[2])d=1}END{exit d}' "$log" || bad "a row differs from v6.0.9"; fi
}
mkdir -p "$WORKDIR/node/validation/examples"; cp "$HERE/node_check.rs" "$WORKDIR/node/validation/examples/"

echo "=== library at the pin, tests only"
git -C "$WORKDIR/lib" apply "$HERE/tests.patch"
one ergo-lib "$T_IN" FAILED; one ergo-lib "$T_OUT" FAILED; one ergotree-interpreter "$T_COLL" FAILED
echo "=== node main as it is"; node accept

echo "=== library with the fix"
git -C "$WORKDIR/lib" apply "$HERE/fix.patch"
one ergo-lib "$T_IN" ok; one ergo-lib "$T_OUT" ok; one ergotree-interpreter "$T_COLL" ok
suite ergo-lib; suite ergotree-interpreter
echo "=== node main built with the fixed library"
{ printf '\n[patch."https://github.com/mwaddip/sigma-rust.git"]\n'
  for c in ergo-lib ergo-chain-types ergo-nipopow ergo-merkle-tree sigma-ser ergotree-interpreter ergotree-ir; do
    printf '%s = { path = "%s/lib/%s" }\n' "$c" "$WORKDIR" "$c"; done; } >> "$WORKDIR/node/Cargo.toml"
node v6.0.9

if [[ $status == 0 ]]; then echo "VERDICT: as claimed"; else echo "VERDICT: NOT as claimed"; fi
exit $status
