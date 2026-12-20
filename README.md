# StreamStat

Analyze latency samples and enforce a p95 budget.

## Quick start

Linux with Bash 4.4+, Make, a C11 compiler, GNU coreutils, awk and
util-linux (flock). Run from the checkout as an ordinary user.

```bash
make
make test
printf '10\n25\n600\n' | bin/streamstat buckets -
seq 100 | bin/streamstat --limit 95 check -
```

## How it works

`streamstat [options] summary|buckets|check FILE`

Read one finite nonnegative number in milliseconds per line.
Use - for stdin.
Summary sorts samples for exact nearest-rank percentiles and computes the mean online.
Buckets counts values within and above the limit.
Check returns 3 when p95 exceeds the limit.
Memory grows with sample count.

The Bash entry point validates options in `lib/options.sh` and dispatches
through `lib/actions.sh`. The C engine in `src/engine.c` produces plain
reports. Color is automatic on terminals unless NO_COLOR is set.

## Automation

Copy [config.example](config.example) to `~/.config/streamstat/config` or
pass `--config FILE` first. The default limit is 250. Options override
literal settings. Use `--dry-run` to preview arguments or `--quiet` for
status alone. Place options before the command.

`--output NEWFILE` locks the report directory, then publishes a complete
plain report by hard link without replacing existing files. Use a local
filesystem with hard-link support. Threshold violations still produce a
report. Use a distinct filename for each scheduled run.

| Exit | Meaning |
|---|---|
| 0 | Success |
| 1 | Input or execution error |
| 2 | Invalid usage or configuration |
| 3 | Policy violation |
| 75 | Report directory busy |

See `bin/streamstat --help` or `man -l man/streamstat.1`.
