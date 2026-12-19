// The commands of bt. Each gets its own name as argv[0].
int hist_main(int argc, char **argv);
int tick_main(int argc, char **argv);
int vcs_main(int argc, char **argv);
int lat_main(int argc, char **argv);

enum shell_state { BUSY_COMMAND, BUSY_PROMPT, WAITING };

// Gives the shell up to a second to finish handling a key.
enum shell_state shell_settle(long pid);

// Exit status of a command that this system cannot support.
enum { UNSUPPORTED = 3 };
