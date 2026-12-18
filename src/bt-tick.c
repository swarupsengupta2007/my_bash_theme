// bt-tick PID: sends SIGWINCH to the shell PID whenever the wall-clock minute
// changes, so that it can redraw its clock. While bash waits for a key it holds
// back every other trap until the next key press; and SIGWINCH is ignored by
// default, so it cannot harm whatever else the process may become. Ends when the
// shell ends, and runs at most once per shell.
#define _GNU_SOURCE
#include <fcntl.h>
#include <poll.h>
#include <signal.h>
#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/pidfd.h>
#include <sys/socket.h>
#include <sys/timerfd.h>
#include <sys/un.h>
#include <time.h>
#include <unistd.h>

// The socket exists only to be unique: "exec bash" keeps the process id, and
// the new shell must not start a second clock.
static int claim(pid_t pid)
{
    struct sockaddr_un addr = { .sun_family = AF_UNIX };
    int n = snprintf(addr.sun_path + 1, sizeof addr.sun_path - 1, "bt-tick-%ld", (long)pid);
    int fd = socket(AF_UNIX, SOCK_DGRAM | SOCK_CLOEXEC, 0);
    if (fd < 0)
        return -1;
    return bind(fd, (struct sockaddr *)&addr,
                (socklen_t)(offsetof(struct sockaddr_un, sun_path) + 1 + (size_t)n));
}

static int arm(int timer)
{
    // time(), here and in the shell, lags the timer by a few milliseconds. Right
    // at the change both would still see the old minute, so aim just after it.
    struct itimerspec at = { .it_value = { (time(NULL) / 60 + 1) * 60, 50 * 1000 * 1000 } };
    // Also fires when the clock is set, or after a suspend.
    return timerfd_settime(timer, TFD_TIMER_ABSTIME | TFD_TIMER_CANCEL_ON_SET, &at, NULL);
}

// The shell catches SIGURG exactly while it shows its prompt. That is only a
// flag, readable from outside: a signal during a command would cut short a
// "wait" there.
enum state { BUSY_COMMAND, BUSY_PROMPT, WAITING };

static enum state shell_state(long pid)
{
    char path[64], buf[4096];
    snprintf(path, sizeof path, "/proc/%ld/status", pid);
    int fd = open(path, O_RDONLY | O_CLOEXEC);
    if (fd < 0)
        return BUSY_COMMAND;
    ssize_t n = read(fd, buf, sizeof buf - 1);
    close(fd);
    buf[n > 0 ? n : 0] = '\0';
    const char *run = strstr(buf, "\nState:\t");
    const char *caught = strstr(buf, "\nSigCgt:\t");
    if (!run || !caught || !(strtoull(caught + 9, NULL, 16) >> (SIGURG - 1) & 1))
        return BUSY_COMMAND;
    return run[8] == 'S' ? WAITING : BUSY_PROMPT;
}

int main(int argc, char **argv)
{
    char *end = NULL;
    long pid = argc == 2 ? strtol(argv[1], &end, 10) : 0;
    if (pid <= 1 || *end) {
        fprintf(stderr, "usage: bt-tick PID\n");
        return 2;
    }

    // Hold on to nothing of the shell's: terminal, pipes or directory.
    setsid();
    if (chdir("/") != 0)
        return 1;
    int null = open("/dev/null", O_RDWR);
    if (null < 0)
        return 1;
    for (int fd = 0; fd < 3; fd++)
        dup2(null, fd);
    close_range(3, ~0U, 0);

    int shell = pidfd_open((pid_t)pid, 0);
    int timer = timerfd_create(CLOCK_REALTIME, TFD_CLOEXEC | TFD_NONBLOCK);
    if (shell < 0 || timer < 0 || claim((pid_t)pid) != 0)
        return 0;

    struct pollfd fds[] = { { .fd = shell, .events = POLLIN }, { .fd = timer, .events = POLLIN } };
    while (arm(timer) == 0) {
        if (poll(fds, 2, -1) < 0)
            continue;
        if (fds[0].revents)
            break;
        uint64_t count;
        ssize_t r = read(timer, &count, sizeof count); // or ECANCELED: the clock was set
        (void)r;
        // Give the shell up to a second to finish handling a key.
        enum state state = shell_state(pid);
        for (int i = 0; i < 50 && state == BUSY_PROMPT; i++) {
            nanosleep(&(struct timespec){ .tv_nsec = 20 * 1000 * 1000 }, NULL);
            state = shell_state(pid);
        }
        // After a command the shell draws a new prompt, with the time, anyway.
        if (state != BUSY_COMMAND)
            pidfd_send_signal(shell, SIGWINCH, NULL, 0);
    }
    return 0;
}
