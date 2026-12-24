#pragma once
#include <sys/types.h>

/// Runs `path` as the leader of a new session with `slave` as its controlling terminal and as its
/// standard input, output and error. Every other descriptor is closed in it, and its signal
/// handling is the default. Returns 0, or the errno of the step that failed.
///
/// This is C because Swift code may not run between fork and exec: another thread could hold a
/// lock the Swift runtime needs. posix_spawn alone cannot do it: it has no way to make a terminal
/// the controlling one, without which shells have no job control.
int mint_spawn(pid_t *pid, int slave, const char *path, char *const argv[], char *const envp[], const char *folder);
