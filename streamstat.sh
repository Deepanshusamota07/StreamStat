#!/usr/bin/env bash
set -euo pipefail
umask 077
export LC_ALL=C

# Native implementation. Keep the quoted delimiter so Bash leaves C intact.
native_source() {
    cat <<'END_NATIVE_C'
#define _POSIX_C_SOURCE 200809L
#include <stdio.h>
#include <stdlib.h>
#include <math.h>
#include <errno.h>
#include <string.h>

static int compare(const void *a, const void *b)
{
    double x = *(const double *)a, y = *(const double *)b;
    return (x > y) - (x < y);
}

/* Nearest rank, with a one-based percentile converted to an index. */
static double rank(double *values, size_t n, size_t p)
{
    return values[(n*p - 1)/100];
}

int main(int argc, char **argv)
{
    if (argc != 3) return 2;
    char *line = NULL;
    size_t cap = 0, n = 0, size = 0, over = 0;
    double *values = NULL, mean = 0, limit = atof(argv[2]);
    ssize_t bytes;
    while ((bytes = getline(&line, &cap, stdin)) >= 0) {
        char *end;
        errno = 0;
        double x = strtod(line, &end);
        if (errno || end == line || !isfinite(x) || x < 0 ||
            (size_t)bytes != strlen(line) || (*end && strcmp(end, "\n"))) {
            fprintf(stderr, "Invalid sample at line %zu\n", n+1);
            return 1;
        }
        if (n == size) {
            size = size ? size*2 : 256;
            double *next = realloc(values, size*sizeof *values);
            if (!next) return 1;
            values = next;
        }
        values[n++] = x;
        mean += (x-mean)/n;
        over += x > limit;
    }
    free(line);
    if (!feof(stdin) || !n) {
        fprintf(stderr, "Expected readable, nonempty samples\n");
        return 1;
    }
    qsort(values, n, sizeof *values, compare);
    double p95 = rank(values,n,95);
    if (!strcmp(argv[1],"buckets"))
        printf("within=%zu above=%zu\n", n-over, over);
    else
        printf("n=%zu mean=%.3f p50=%.3f p95=%.3f p99=%.3f max=%.3f\n",
               n, mean, rank(values,n,50), p95, rank(values,n,99), values[n-1]);
    free(values);
    if (fflush(stdout) || ferror(stdout)) return 1;
    return !strcmp(argv[1],"check") && p95 > limit ? 3 : 0;
}
END_NATIVE_C
}

# Compile once per source revision. Publish atomically for concurrent runs.
prepare_engine() {
    local cache digest
    cache="${XDG_CACHE_HOME:-$HOME/.cache}/streamstat"
    digest=$(native_source | sha256sum)
    engine="$cache/${digest%% *}"
    mkdir -p -- "$cache"
    if [[ ! -O $cache || -L $cache || $(stat -c %a -- "$cache") != 700 ]]; then
        printf 'Expected a private cache directory (0700) at %s\n' "$cache" >&2
        return 1
    fi
    if [[ ! -x $engine ]]; then
        (
            stage=$(mktemp -d -- "$cache/.compile.XXXXXXXX")
            trap 'rm -rf -- "$stage"' EXIT
            native_source | "${CC:-cc}" -std=c11 -O2 -Wall -Wextra -Wpedantic -x c - -o "$stage/program"
            mv -fT -- "$stage/program" "$engine"
        )
    fi
}

if [[ ${1-} == --build ]]; then
    prepare_engine
    exit 0
fi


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
run() {
    if [[ $input == - ]]; then
        "$engine" "$action" "$limit"
    else
        "$engine" "$action" "$limit" < "$input"
    fi
}

if ((dry)); then
    printf 'Plan: %q ' "$action"
    printf '%q ' "${args[@]}"
    printf '(limit %s, output %q)\n' "$limit" "${output:-stdout}"
    exit 0
fi

prepare_engine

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
