// bt: the theme's compiled helpers in one program.
#include <stdio.h>
#include <string.h>

#include "bt.h"

static const struct {
    const char *name;
    int (*run)(int argc, char **argv);
} commands[] = {
    { "hist", hist_main },
    { "tick", tick_main },
    { "vcs", vcs_main },
    { "lat", lat_main },
};

int main(int argc, char **argv)
{
    for (size_t i = 0; argc > 1 && i < sizeof commands / sizeof *commands; i++)
        if (strcmp(argv[1], commands[i].name) == 0)
            return commands[i].run(argc - 1, argv + 1);
    fputs("usage: bt hist        turn \"fc -lr\" output into entries for fzf\n"
          "       bt tick PID    signal the shell PID when the minute changes\n"
          "       bt vcs ...     report changes in a git or Subversion working copy\n"
          "       bt lat ...     measure prompt latency in a pseudo-terminal\n",
          stderr);
    return 2;
}
