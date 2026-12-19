// What the shell is doing, seen from outside.
#define _GNU_SOURCE
#include <fcntl.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>

#include "bt.h"

// The shell catches SIGURG exactly while it shows its prompt. That is only a
// flag, readable from outside: a signal during a command would cut short a
// "wait" there.
static enum shell_state shell_state(long pid)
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

enum shell_state shell_settle(long pid)
{
    enum shell_state state = shell_state(pid);
    for (int i = 0; i < 100 && state == BUSY_PROMPT; i++) {
        nanosleep(&(struct timespec){ .tv_nsec = 10 * 1000 * 1000 }, NULL);
        state = shell_state(pid);
    }
    return state;
}
