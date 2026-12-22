#include <errno.h>
#include <fcntl.h>
#include <libgen.h>
#include <limits.h>
#include <libproc.h>
#include <signal.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/types.h>
#include <unistd.h>

extern char **environ;

static void die(const char *operation)
{
    perror(operation);
    _exit(90);
}

static void append_record(int file, const char *kind, pid_t pid)
{
    char record[160];
    int length = snprintf(record, sizeof(record), "%s %ld %ld %ld\n", kind,
                          (long)pid, (long)getpid(), (long)getppid());
    if (length < 0 || (size_t)length >= sizeof(record)) {
        _exit(91);
    }
    const char *cursor = record;
    size_t remaining = (size_t)length;
    while (remaining != 0) {
        ssize_t written = write(file, cursor, remaining);
        if (written > 0) {
            cursor += written;
            remaining -= (size_t)written;
        } else if (written < 0 && errno != EINTR) {
            _exit(91);
        }
    }
}

static void create_detached_descendant(const char *record_path)
{
    int record = open(record_path, O_WRONLY | O_CREAT | O_APPEND | O_CLOEXEC, 0600);
    if (record == -1) {
        die("open Function containment record");
    }
    struct {
        uint64_t coalition_id[2];
        uint64_t reserved[3];
    } coalition = {0};
    if (proc_pidinfo(getpid(), 20, 0, &coalition, sizeof(coalition)) !=
        (int)sizeof(coalition)) {
        die("proc_pidinfo Function coalition");
    }
    char line[128];
    int length = snprintf(line, sizeof(line), "coalition %llu %ld\n",
                          (unsigned long long)coalition.coalition_id[0], (long)getpid());
    if (length < 0 || write(record, line, (size_t)length) != length) {
        die("write Function coalition record");
    }
    append_record(record, "main", getpid());

    pid_t first = fork();
    if (first < 0) {
        die("fork Function containment descendant");
    }
    if (first == 0) {
        pid_t second = fork();
        if (second < 0) {
            _exit(92);
        }
        if (second == 0) {
            (void)setsid();
            (void)signal(SIGTERM, SIG_IGN);
            int child_record = open(record_path, O_WRONLY | O_CREAT | O_APPEND | O_CLOEXEC, 0600);
            if (child_record == -1) {
                _exit(93);
            }
            append_record(child_record, "idle", getpid());
            (void)close(child_record);
            for (;;) {
                pause();
            }
        }
        _exit(0);
    }
    append_record(record, "released", first);
    (void)close(record);
}

int main(int argc, char **argv)
{
    if (argc < 2) {
        return 64;
    }
    bool staging = strcmp(argv[1], "--stage-fn") == 0;
    bool running = strcmp(argv[1], "--run-fn") == 0;

    char executable[PATH_MAX];
    if (realpath(argv[0], executable) == NULL) {
        die("realpath Function containment fixture");
    }
    char directory[PATH_MAX];
    if (strlen(executable) >= sizeof(directory)) {
        return 64;
    }
    strcpy(directory, executable);
    char worker[PATH_MAX];
    int length = snprintf(worker, sizeof(worker), "%s/cantor-worker", dirname(directory));
    if (length < 0 || (size_t)length >= sizeof(worker)) {
        return 64;
    }
    if (!staging && !running) {
        // Recovery service and publisher invocations keep their production behavior.
        execve(worker, argv, environ);
        die("exec real cantor-worker");
    }

    const char *name = staging ? "/stage-record" : "/run-record";
    char working[PATH_MAX];
    if (getcwd(working, sizeof(working)) == NULL) {
        die("getcwd Function containment fixture");
    }
    char record[PATH_MAX];
    length = snprintf(record, sizeof(record), "%s%s", working, name);
    if (length < 0 || (size_t)length >= sizeof(record)) {
        return 64;
    }
    create_detached_descendant(record);

    const char *waiting = getenv(staging ? "CANTOR_TEST_CONTAINMENT_STAGE_WAIT" :
                                           "CANTOR_TEST_CONTAINMENT_RUN_WAIT");
    if (waiting != NULL && strcmp(waiting, "1") == 0) {
        (void)signal(SIGTERM, SIG_IGN);
        for (;;) {
            pause();
        }
    }
    execve(worker, argv, environ);
    die("exec real cantor-worker");
}
