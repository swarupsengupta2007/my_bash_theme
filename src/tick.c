// bt tick PID: sends SIGWINCH to the shell PID whenever the wall-clock minute
// changes, so that it can redraw its clock. While bash waits for a key it holds
// back every other trap until the next key press; and SIGWINCH is ignored by
// default, so it cannot harm whatever else the process may become. Ends when the
// shell ends, and runs at most once per shell.
#define _GNU_SOURCE
#include <stdio.h>

#include "bt.h"

// Linux with glibc 2.36 or later. Elsewhere the rest of bt still builds, and the
// clock changes at the next prompt.
#if __has_include(<sys/pidfd.h>) && __has_include(<sys/timerfd.h>)
#include <fcntl.h>
#include <poll.h>
#include <signal.h>
#include <stddef.h>
#include <stdint.h>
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

int tick_main(int argc, char **argv)
{
    char *end = NULL;
    long pid = argc == 2 ? strtol(argv[1], &end, 10) : 0;
    if (pid <= 1 || *end) {
        fprintf(stderr, "usage: bt tick PID\n");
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
        // After a command the shell draws a new prompt, with the time, anyway.
        if (shell_settle(pid) != BUSY_COMMAND)
            pidfd_send_signal(shell, SIGWINCH, NULL, 0);
    }
    return 0;
}

#else

int tick_main(int argc, char **argv)
{
    (void)argc;
    (void)argv;
    fputs("bt tick: not supported on this system\n", stderr);
    return UNSUPPORTED;
}

#endif
