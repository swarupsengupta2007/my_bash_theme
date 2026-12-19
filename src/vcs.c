// bt vcs: what has changed in a git or Subversion working copy, for the prompt.
//
//   bt vcs KIND ROOT MS         prints the answer, or nothing if it takes
//                               longer than MS milliseconds
//   bt vcs KIND ROOT PID FILE   returns at once; later puts the answer in FILE
//                               and, if it changed, signals the shell PID
//
// KIND is git or svn. The answer is an id, a line of counts (ahead, behind,
// staged, modified, untracked, conflicts; empty if unknown), the branch, and
// KIND:ROOT, which comes last because it may contain line breaks.
#define _GNU_SOURCE
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <poll.h>
#include <signal.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/file.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

#include "bt.h"

struct answer {
    int known;
    long ahead, behind, staged, modified, untracked, conflicts;
    char branch[512];
};

typedef void on_line(struct answer *a, const char *line);

static int64_t now_ms(void)
{
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return (int64_t)ts.tv_sec * 1000 + ts.tv_nsec / 1000000;
}

// Runs a command in the current directory and passes on the start of each line
// it prints. Returns 0 if the command succeeded before the deadline.
static int run(char *const argv[], on_line *handle, struct answer *a, int64_t deadline)
{
    int out[2];
    if (pipe(out) != 0)
        return -1;
    pid_t pid = fork();
    if (pid < 0) {
        close(out[0]);
        close(out[1]);
        return -1;
    }
    if (pid == 0) {
        setpgid(0, 0);
        int null = open("/dev/null", O_RDWR);
        dup2(null, 0);
        dup2(out[1], 1);
        dup2(null, 2);
        close(out[0]);
        close(out[1]);
        execvp(argv[0], argv);
        _exit(127);
    }
    setpgid(pid, pid);
    close(out[1]);

    char buf[65536], line[1024];
    size_t len = 0;
    int late = 0;
    for (;;) {
        int64_t left = deadline - now_ms();
        struct pollfd p = { .fd = out[0], .events = POLLIN };
        int r = left > 0 ? poll(&p, 1, (int)(left < INT_MAX ? left : INT_MAX)) : 0;
        if (r < 0 && errno == EINTR)
            continue;
        if (r <= 0) {
            late = 1;
            kill(-pid, SIGKILL);
            break;
        }
        ssize_t n = read(out[0], buf, sizeof buf);
        if (n <= 0)
            break;
        for (ssize_t i = 0; i < n; i++) {
            if (buf[i] == '\n') {
                line[len] = '\0';
                handle(a, line);
                len = 0;
            } else if (len < sizeof line - 1) {
                line[len++] = buf[i];
            }
        }
    }
    close(out[0]);
    int status = 0;
    while (waitpid(pid, &status, 0) < 0 && errno == EINTR)
        ;
    return !late && WIFEXITED(status) && WEXITSTATUS(status) == 0 ? 0 : -1;
}

static void git_line(struct answer *a, const char *l)
{
    if (strncmp(l, "# branch.head ", 14) == 0)
        snprintf(a->branch, sizeof a->branch, "%.500s", l + 14);
    else if (strncmp(l, "# branch.ab ", 12) == 0)
        sscanf(l + 12, "+%ld -%ld", &a->ahead, &a->behind);
    else if (l[0] == '?')
        a->untracked++;
    else if (l[0] == 'u')
        a->conflicts++;
    else if ((l[0] == '1' || l[0] == '2') && l[1] == ' ' && l[2] && l[3]) {
        a->staged += l[2] != '.';
        a->modified += l[3] != '.';
    }
}

// Columns: item, properties, lock, history, switched, token, tree conflict.
static void svn_line(struct answer *a, const char *l)
{
    if (strlen(l) < 8 || l[7] != ' ' || !strchr(" ACDIMRX?!~", l[0]) || !strchr(" CM", l[1]))
        return;
    if (l[0] == 'C' || l[1] == 'C' || l[6] == 'C')
        a->conflicts++;
    else if (l[0] == '?')
        a->untracked++;
    else if (strchr("ADMR!~", l[0]) || l[1] == 'M')
        a->modified++;
}

static int hex(char c)
{
    const char *digits = "0123456789abcdef", *p = c ? strchr(digits, c | 0x20) : NULL;
    return p ? (int)(p - digits) : -1;
}

// ^/project/branches/NAME/dir is on NAME; trunk is on trunk. Without the usual
// layout, the last directory has to do.
static void svn_url(struct answer *a, const char *url)
{
    const char *name = NULL, *last = "/";
    for (const char *p = strchr(url, '/'); p && p[1]; p = strchr(p + 1, '/')) {
        size_t n = strcspn(p + 1, "/");
        last = p + 1;
        if (n == 5 && strncmp(last, "trunk", n) == 0)
            name = last;
        else if (((n == 8 && strncmp(last, "branches", n) == 0) ||
                  (n == 4 && strncmp(last, "tags", n) == 0)) && last[n] && last[n + 1])
            name = last + n + 1;
        if (name)
            break;
    }
    const char *from = name ? name : last;
    size_t o = 0;
    for (size_t i = 0; from[i] && (from[i] != '/' || i == 0) && o < sizeof a->branch - 1; i++) {
        int hi = from[i] == '%' ? hex(from[i + 1]) : -1, lo = hi >= 0 ? hex(from[i + 2]) : -1;
        if (lo >= 0) {
            a->branch[o++] = (char)(hi * 16 + lo);
            i += 2;
        } else {
            a->branch[o++] = from[i];
        }
    }
    a->branch[o] = '\0';
}

static void ask(const char *kind, struct answer *a, int64_t deadline)
{
    if (strcmp(kind, "git") == 0) {
        // This runs unasked and next to the user's own commands: take no locks,
        // and do not start the file system monitor a repository may name.
        char *status[] = { "git", "--no-optional-locks", "-c", "core.fsmonitor=", "status",
                           "--porcelain=v2", "--branch", NULL };
        a->known = run(status, git_line, a, deadline) == 0;
    } else {
        char *info[] = { "svn", "info", "--non-interactive", "--show-item", "relative-url", ".", NULL };
        char *status[] = { "svn", "status", "--non-interactive", "--ignore-externals", ".", NULL };
        if (run(info, svn_url, a, deadline) == 0)
            a->known = run(status, svn_line, a, deadline) == 0;
    }
    for (char *p = a->branch; *p; p++)
        if (*p == '\n' || *p == '\r')
            *p = '?';
}

// The answer without its id. Returns a string to free, or NULL.
static char *format(const struct answer *a, const char *kind, const char *root)
{
    char counts[160] = "", *text = NULL;
    if (a->known)
        snprintf(counts, sizeof counts, "%ld %ld %ld %ld %ld %ld", a->ahead, a->behind, a->staged,
                 a->modified, a->untracked, a->conflicts);
    if (asprintf(&text, "%s\n%s\n%s:%s", counts, a->branch, kind, root) < 0)
        return NULL;
    return text;
}

static char *read_file(const char *path)
{
    static char buf[PATH_MAX + 1024];
    int fd = open(path, O_RDONLY | O_CLOEXEC);
    ssize_t n = fd < 0 ? -1 : read(fd, buf, sizeof buf - 1);
    if (fd >= 0)
        close(fd);
    buf[n > 0 ? n : 0] = '\0';
    return buf;
}

static int later(const char *kind, const char *root, long pid, const char *file)
{
    char lock_path[PATH_MAX], new_path[PATH_MAX], seen_path[PATH_MAX];
    if (snprintf(lock_path, sizeof lock_path, "%s.lock", file) >= (int)sizeof lock_path)
        return 1;
    snprintf(new_path, sizeof new_path, "%s.new", file);
    snprintf(seen_path, sizeof seen_path, "%s.seen", file);

    // The newest request is the one whose id is in the lock file. Written
    // before returning to the shell, so requests are in order.
    int lock = open(lock_path, O_RDWR | O_CREAT | O_CLOEXEC, 0600);
    if (lock < 0)
        return 1;
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    int64_t id = (int64_t)ts.tv_sec * 1000000000 + ts.tv_nsec, newest = 0;
    if (pwrite(lock, &id, sizeof id, 0) != sizeof id)
        return 1;

    pid_t child = fork();
    if (child != 0)
        return child < 0;
    setsid();
    int null = open("/dev/null", O_RDWR);
    for (int fd = 0; fd < 3; fd++)
        dup2(null, fd);

    // One at a time: in a huge repository, quick Enters must not pile up. Those
    // that waited while a newer one arrived have nothing left to do.
#define SUPERSEDED (pread(lock, &newest, sizeof newest, 0) != sizeof newest || newest != id)
    if (flock(lock, LOCK_EX) != 0 || SUPERSEDED || kill((pid_t)pid, 0) != 0)
        return 0;
    struct answer a = { 0 };
    ask(kind, &a, now_ms() + 60 * 1000);
    char *text = format(&a, kind, root);
    if (!text || SUPERSEDED || kill((pid_t)pid, 0) != 0)
        return 0;
    const char *old = strchr(read_file(file), '\n');
    if (old && strcmp(old + 1, text) == 0)
        return 0;
    int fd = open(new_path, O_WRONLY | O_CREAT | O_TRUNC | O_CLOEXEC, 0600);
    if (fd < 0)
        return 0;
    int ok = dprintf(fd, "%lld\n%s", (long long)id, text) > 0;
    if (close(fd) != 0 || !ok || rename(new_path, file) != 0)
        return 0;
    close(lock);

    // The shell notes the id of what it has read. Without that, it was not yet
    // ready for the signal.
    for (int i = 0; i < 3; i++) {
        if (shell_settle(pid) != WAITING || strtoll(read_file(seen_path), NULL, 10) >= id)
            return 0;
        kill((pid_t)pid, SIGWINCH);
        for (int j = 0; j < 20 && strtoll(read_file(seen_path), NULL, 10) < id; j++)
            nanosleep(&(struct timespec){ .tv_nsec = 10 * 1000 * 1000 }, NULL);
    }
    return 0;
}

int vcs_main(int argc, char **argv)
{
    char *end = NULL;
    long number = argc == 4 || argc == 5 ? strtol(argv[3], &end, 10) : 0;
    if (number <= 0 || *end || (argc == 5 && number == 1) ||
        (strcmp(argv[1], "git") != 0 && strcmp(argv[1], "svn") != 0)) {
        fputs("usage: bt vcs git|svn ROOT MS\n       bt vcs git|svn ROOT PID FILE\n", stderr);
        return 2;
    }
    if (chdir(argv[2]) != 0)
        return 1;
    if (argc == 5)
        return later(argv[1], argv[2], number, argv[4]);
    struct answer a = { 0 };
    ask(argv[1], &a, now_ms() + number);
    char *text = format(&a, argv[1], argv[2]);
    return !text || printf("0\n%s", text) < 0;
}
