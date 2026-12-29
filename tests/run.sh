#!/usr/bin/env bash
set -euo pipefail
cli=$PWD/bin/streamstat
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
cd "$tmp"
export XDG_CONFIG_HOME=$tmp/cfg
checks=0
expect() {
    local expected=$1 rc=0
    shift
    "$cli" "$@" >out 2>err || rc=$?
    if [[ $rc != "$expected" ]]; then
        echo "FAIL $* expected $expected got $rc"
        cat err
        exit 1
    fi
    ((++checks))
}
printf '20\n10\n30\n' >data
sample=(summary data)
expect 0 summary data
grep -q 'mean=20.000 p50=20.000 p95=30.000' out
expect 0 --limit 20 buckets data
grep -qx 'within=2 above=1' out
seq 1000 >data
expect 0 --limit 950 check data
expect 3 --limit 949 --output alert check data
grep -q 'p95=950.000' alert
expect 1 summary /dev/null
for bad in NaN -1 inf 1foo; do
    echo "$bad" >bad
    expect 1 summary bad
done
expect 1 summary - </dev/null

expect 0 --help
expect 2 nonsense x
expect 2 --limit -1 "${sample[@]}"
echo 'limit=$(touch unsafe)' >config
expect 2 --config config "${sample[@]}"
[[ ! -e unsafe ]]
echo 'color=always' >config
expect 0 --config config "${sample[@]}"
[[ $(<out) == *$'\033'* ]]
expect 0 --config config --plain "${sample[@]}"
[[ $(<out) != *$'\033'* ]]
expect 0 --quiet "${sample[@]}"
[[ ! -s out ]]
expect 0 --dry-run --output report "${sample[@]}"
[[ ! -e report ]]
exec 8<.
flock -n 8
expect 75 --output report "${sample[@]}"
exec 8<&-
expect 0 --output report "${sample[@]}"
[[ -s report ]]
cp report original
expect 1 --output report "${sample[@]}"
cmp original report
printf '23\ninvalid\n' >mixed
expect 1 --output incomplete --limit 10 check mixed
[[ ! -s out && ! -e incomplete ]]
printf '2e1\n1.5\n' >decimal
expect 0 summary decimal
grep -q 'mean=10.750 p50=1.500 p95=20.000' out
echo "PASS $checks exit checks plus content assertions"
