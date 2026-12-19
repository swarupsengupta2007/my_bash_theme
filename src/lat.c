// bt lat: measures how long a program in a pseudo-terminal takes to answer keys.
#define _GNU_SOURCE
#include <stdio.h>

#include "bt.h"

#if __has_include(<pty.h>)
#include <errno.h>
#include <poll.h>
#include <pty.h>
#include <signal.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

static int64_t now_us(void)
{
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return (int64_t)ts.tv_sec * 1000000 + ts.tv_nsec / 1000;
}

static void write_all(int fd, const char *s, size_t n)
{
    while (n > 0) {
        ssize_t w = write(fd, s, n);
        if (w < 0) {
            if (errno == EINTR)
                continue;
            return;
        }
        s += w;
        n -= (size_t)w;
    }
}

static void answer_queries(int fd, const char *buf, size_t n)
{
    for (size_t i = 0; i + 2 < n; i++) {
        if (buf[i] != '\033' || buf[i + 1] != '[')
            continue;
        const char *p = buf + i + 2;
        size_t rest = n - i - 2;
        if (rest >= 1 && p[0] == 'c')
            write_all(fd, "\033[?62;22c", 9);
        else if (rest >= 2 && p[0] == '0' && p[1] == 'c')
            write_all(fd, "\033[?62;22c", 9);
        else if (rest >= 2 && p[0] == '>' && p[1] == 'c')
            write_all(fd, "\033[>0;0;0c", 9);
        else if (rest >= 3 && p[0] == '>' && p[1] == '0' && p[2] == 'c')
            write_all(fd, "\033[>0;0;0c", 9);
        else if (rest >= 2 && p[0] == '6' && p[1] == 'n')
            write_all(fd, "\033[1;1R", 6);
    }
}

static int64_t drain_until_quiet(int fd, int quiet_ms, int64_t max_us, size_t *bytes)
{
    char buf[65536];
    int64_t start = now_us();
    int64_t last = start;
    *bytes = 0;
    for (;;) {
        struct pollfd pfd = { .fd = fd, .events = POLLIN };
        int r = poll(&pfd, 1, quiet_ms);
        if (r < 0 && errno == EINTR)
            continue;
        if (r <= 0)
            break;
        ssize_t n = read(fd, buf, sizeof buf);
        if (n <= 0)
            break;
        last = now_us();
        *bytes += (size_t)n;
        answer_queries(fd, buf, (size_t)n);
        if (last - start > max_us)
            break;
    }
    return last;
}

static int cmp_i64(const void *a, const void *b)
{
    int64_t x = *(const int64_t *)a;
    int64_t y = *(const int64_t *)b;
    return (x > y) - (x < y);
}

static void usage(void)
{
    fprintf(stderr,
            "usage: bt lat [-n iterations] [-q quiet_ms] [-w warmup_ms] [-d dir] [-s keys] [-r reset_keys] [-v] -- cmd [args...]\n");
    exit(2);
}

int lat_main(int argc, char **argv)
{
    int iterations = 20;
    int quiet_ms = 300;
    int warmup_ms = 1500;
    const char *dir = NULL;
    const char *keys = "\r";
    const char *reset = NULL;
    int verbose = 0;
    int opt;
    while ((opt = getopt(argc, argv, "n:q:w:d:s:r:v")) != -1) {
        switch (opt) {
        case 'n': iterations = atoi(optarg); break;
        case 'q': quiet_ms = atoi(optarg); break;
        case 'w': warmup_ms = atoi(optarg); break;
        case 'd': dir = optarg; break;
        case 's': keys = optarg; break;
        case 'r': reset = optarg; break;
        case 'v': verbose = 1; break;
        default: usage();
        }
    }
    if (optind >= argc || iterations <= 0)
        usage();

    struct winsize ws = { .ws_row = 50, .ws_col = 160 };
    int master = -1;
    pid_t pid = forkpty(&master, NULL, NULL, &ws);
    if (pid < 0) {
        perror("forkpty");
        return 1;
    }
    if (pid == 0) {
        if (dir && chdir(dir) != 0) {
            perror("chdir");
            _exit(127);
        }
        setenv("TERM", "xterm-256color", 1);
        execvp(argv[optind], argv + optind);
        perror("execvp");
        _exit(127);
    }

    size_t bytes = 0;
    drain_until_quiet(master, warmup_ms, 30 * 1000000LL, &bytes);
    if (bytes == 0) {
        fprintf(stderr, "no output from child during warmup\n");
        kill(pid, SIGKILL);
        return 1;
    }

    int64_t *lat = calloc((size_t)iterations, sizeof *lat);
    if (!lat)
        return 1;
    size_t keylen = strlen(keys);
    for (int i = 0; i < iterations; i++) {
        int64_t t0 = now_us();
        write_all(master, keys, keylen);
        int64_t t1 = drain_until_quiet(master, quiet_ms, 10 * 1000000LL, &bytes);
        if (bytes == 0) {
            fprintf(stderr, "iteration %d: no output\n", i);
            kill(pid, SIGKILL);
            free(lat);
            return 1;
        }
        lat[i] = t1 - t0;
        if (verbose)
            fprintf(stderr, "%.2f\n", lat[i] / 1000.0);
        if (reset) {
            write_all(master, reset, strlen(reset));
            drain_until_quiet(master, quiet_ms, 10 * 1000000LL, &bytes);
        }
    }

    write_all(master, "\025exit\r", 6);
    drain_until_quiet(master, 200, 2 * 1000000LL, &bytes);
    kill(pid, SIGHUP);
    waitpid(pid, NULL, 0);

    qsort(lat, (size_t)iterations, sizeof *lat, cmp_i64);
    int64_t sum = 0;
    for (int i = 0; i < iterations; i++)
        sum += lat[i];
    printf("n=%d min=%.2f med=%.2f mean=%.2f max=%.2f ms\n", iterations,
           lat[0] / 1000.0, lat[iterations / 2] / 1000.0,
           (double)sum / iterations / 1000.0, lat[iterations - 1] / 1000.0);
    free(lat);
    return 0;
}

#else

int lat_main(int argc, char **argv)
{
    (void)argc;
    (void)argv;
    fputs("bt lat: not supported on this system\n", stderr);
    return UNSUPPORTED;
}

#endif
