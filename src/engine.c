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
