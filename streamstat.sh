#!/usr/bin/env bash
set -euo pipefail
umask 077
export LC_ALL=C

# Older checkouts used --build to prepare a binary. Bash runs directly.
if [[ ${1-} == --build ]]; then exit 0; fi

# --- Options ---
fail() { printf '%s\n' "$2" >&2; exit "$1"; }

config() {
    local row
    [[ -f $1 && -r $1 ]] || fail 2 'Unreadable configuration'
    while IFS= read -r row || [[ -n $row ]]; do
        case $row in
            ''|'#'*) ;;
            limit=*) limit=${row#*=} ;;
            color=*) color=${row#*=} ;;
            *) fail 2 'Unknown config entry' ;;
        esac
    done < "$1"
}

parse() {
    local file=${XDG_CONFIG_HOME:-$HOME/.config}/streamstat/config
    limit=250 color=auto quiet=0 dry=0 output=
    if [[ ${1-} == --help ]]; then usage; exit 0; fi
    if [[ ${1-} == --config ]]; then
        config "${2-}"; shift 2
    elif [[ -e $file ]]; then
        config "$file"
    fi
    while (($#)); do
        case $1 in
            --help|-h) usage; exit 0 ;;
            --quiet) quiet=1 ;;
            --dry-run) dry=1 ;;
            --plain) color=never ;;
            --limit|--color|--output)
                [[ -n ${2-} ]] || fail 2 "Missing value for $1"
                printf -v "${1#--}" '%s' "$2"; shift ;;
            *) break ;;
        esac
        shift
    done
    [[ $limit =~ ^(0|[1-9][0-9]{0,8})$ ]] || fail 2 'Invalid limit'
    [[ $color =~ ^(auto|never|always)$ ]] || fail 2 'Invalid color'
    (($# >= 2)) || fail 2 'See --help for usage'
    action=$1
    shift
    args=("$@")
}

usage() {
    cat <<'HELP'
Analyze latency samples and enforce a p95 budget
Usage: streamstat [options] summary|buckets|check FILE
Read one finite nonnegative number in milliseconds per line. Use - for stdin. Summary sorts samples for exact nearest-rank percentiles and computes the mean online. Buckets counts values within and above the limit. Check returns 3 when p95 exceeds the limit. Memory grows with sample count.

--config FILE (first)   --limit N (default 250)   --output NEWFILE
--color auto|always|never   --plain   --quiet   --dry-run   --help
HELP
}

parse "$@"

# --- Actions ---
case $action in
    summary|buckets|check) ;;
    *) fail 2 'Invalid command' ;;
esac
((${#args[@]} == 1)) || fail 2 'Expected one FILE'
input=${args[0]}
[[ $input == - || ( -f $input && -r $input ) ]] || fail 1 'Expected a readable file'
# Keep the original decimal text through sorting to avoid rounding percentiles.
inspect() {
    local result rc=0
    result=$(
        awk '
        !/^[[:space:]]*[+-]?([0-9]+([.][0-9]*)?|[.][0-9]+)([eE][+-]?[0-9]+)?$/ ||
        $0+0 < 0 || tolower(sprintf("%g",$0+0)) ~ /inf|nan/ {
            print "Invalid sample at line " NR > "/dev/stderr"
            exit 1
        }
        {print $0}' |
        sort -g | awk -v mode="$action" -v limit="$limit" '
        function rank(p) {return values[int((NR*p-1)/100)+1]}
        {
            values[NR]=$0+0
            mean+=(values[NR]-mean)/NR
            if (values[NR]>limit) above++
        }
        END {
            if (!NR) {print "Expected nonempty samples" > "/dev/stderr"; exit 1}
            if (mode=="buckets") printf "within=%d above=%d\n",NR-above,above
            else printf "n=%d mean=%.3f p50=%.3f p95=%.3f p99=%.3f max=%.3f\n",
                        NR,mean,rank(50),rank(95),rank(99),values[NR]
            if (mode=="check" && rank(95)>limit) exit 3
        }' || {
            status=("${PIPESTATUS[@]}")
            # A failed input stage takes precedence over a threshold violation.
            ((status[0] == 0 && status[1] == 0)) || exit 1
            exit "${status[-1]}"
        }
    ) || rc=$?
    ((rc == 0 || rc == 3)) || return 1
    printf '%s\n' "$result" || return 1
    return "$rc"
}

run() {
    if [[ $input == - ]]; then
        inspect
    else
        inspect < "$input"
    fi
}

if ((dry)); then
    printf 'Plan: %q ' "$action"
    printf '%q ' "${args[@]}"
    printf '(limit %s, output %q)\n' "$limit" "${output:-stdout}"
    exit 0
fi

# Keep machine-readable reports free of terminal control sequences.
if [[ -n $output ]]; then
    dir=$(dirname -- "$output")
    exec 9<"$dir"
    flock -n 9 || fail 75 'Output directory busy'
    [[ ! -e $output && ! -L $output ]] || fail 1 'Report already exists'
    tmp=$(mktemp -- "$dir/.report.XXXXXXXX")
    trap 'rm -f -- "$tmp"' EXIT
    trap 'exit 130' INT
    trap 'exit 143' TERM
    rc=0
    run 9<&- >"$tmp" || rc=$?
    ((rc == 0 || rc == 3)) || exit "$rc"
    ln -T -- "$tmp" "$output"
    exit "$rc"
elif ((quiet)); then
    run >/dev/null
elif [[ $color == always || ( $color == auto && -t 1 && -z ${NO_COLOR-} ) ]]; then
    run | awk '{printf "\033[36m%s\033[0m\n",$0}'
else
    run
fi
