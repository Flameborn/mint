#include "CPseudoTerminal.h"
#include <errno.h>
#include <fcntl.h>
#include <signal.h>
#include <spawn.h>
#include <sys/ioctl.h>
#include <sys/wait.h>
#include <unistd.h>

int mint_spawn(pid_t *pid, int slave, const char *path, char *const argv[], char *const envp[], const char *folder) {
    // Everything that allocates happens before the fork.
    posix_spawnattr_t attributes;
    int code = posix_spawnattr_init(&attributes);
    if (code != 0) return code;
    sigset_t none, all, before;
    sigemptyset(&none);
    sigfillset(&all);
    posix_spawnattr_setsigmask(&attributes, &none);
    posix_spawnattr_setsigdefault(&attributes, &all);
    // SETEXEC: become the program instead of starting another process.
    posix_spawnattr_setflags(&attributes, POSIX_SPAWN_SETEXEC | POSIX_SPAWN_CLOEXEC_DEFAULT | POSIX_SPAWN_SETSIGMASK | POSIX_SPAWN_SETSIGDEF);
    posix_spawn_file_actions_t actions;
    posix_spawn_file_actions_init(&actions);
    for (int fd = 0; fd < 3; fd++) posix_spawn_file_actions_addinherit_np(&actions, fd);

    // The child reports a failure through this pipe; it closes by itself when the program starts.
    int report[2];
    if (pipe(report) != 0) {
        code = errno;
        goto done;
    }
    fcntl(report[0], F_SETFD, FD_CLOEXEC);
    fcntl(report[1], F_SETFD, FD_CLOEXEC);

    // No signal handler of the app may run in the child.
    pthread_sigmask(SIG_SETMASK, &all, &before);
    pid_t child = fork();
    if (child == 0) {
        int error = 0;
        if (setsid() < 0 || ioctl(slave, TIOCSCTTY, 0) != 0) error = errno;
        for (int fd = 0; error == 0 && fd < 3; fd++) {
            if (dup2(slave, fd) < 0) error = errno;
        }
        // A folder that is gone or not readable is no reason not to get a shell.
        if (error == 0 && chdir(folder) != 0) (void)chdir("/");
        if (error == 0) error = posix_spawn(NULL, path, &actions, &attributes, argv, envp);
        (void)write(report[1], &error, sizeof error);
        _exit(127);
    }
    code = child < 0 ? errno : 0;
    pthread_sigmask(SIG_SETMASK, &before, NULL);
    close(report[1]);
    if (child > 0) {
        int error = 0;
        ssize_t count;
        do count = read(report[0], &error, sizeof error); while (count < 0 && errno == EINTR);
        if (count == sizeof error) {
            code = error;
            while (waitpid(child, NULL, 0) < 0 && errno == EINTR) {}
        } else {
            *pid = child;
        }
    }
    close(report[0]);
done:
    posix_spawn_file_actions_destroy(&actions);
    posix_spawnattr_destroy(&attributes);
    return code;
}
