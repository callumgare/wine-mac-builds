/* SPDX-License-Identifier: LGPL-2.1-or-later
 *
 * gui-helper <program> [args...]: runs the program as a child and exits
 * with its status. gui_job (lib.sh) starts every GUI-session job through
 * it, so this process, not Wine, is the job's responsible process for
 * macOS privacy prompts (TCC). Wine's audio setup asks for the microphone
 * in every new prefix, and TCC remembers an answer for an ad-hoc signed
 * binary by its cdhash: each build's bin/wine is new to it and would ask
 * again. Asked through this helper, one Don't Allow covers every build, as
 * long as the helper itself stays the same binary (lib.sh builds it once
 * and keeps it). Spawned, not exec'd: after an exec, the job's process
 * would be Wine.
 */

#include <spawn.h>
#include <sys/wait.h>

extern char **environ;

int main(int argc, char **argv)
{
    pid_t pid;
    int status;

    if (argc < 2 || posix_spawnp(&pid, argv[1], NULL, NULL, argv + 1, environ))
        return 127;
    while (waitpid(pid, &status, 0) < 0)
        ;
    return WIFEXITED(status) ? WEXITSTATUS(status) : 128 + WTERMSIG(status);
}
