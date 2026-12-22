#include <errno.h>
#include <libproc.h>
#include <limits.h>
#include <signal.h>
#include <stdbool.h>
#include <spawn.h>
#include <stdatomic.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/types.h>
#include <unistd.h>

extern char **environ;

static const char *self_path;
static const char *record_path;
static volatile sig_atomic_t terms_received;

static void die(const char *operation, int status) {
    perror(operation);
    _exit(status);
}

static void record(const char *kind, pid_t pid) {
    FILE *file = fopen(record_path, "a");
    if (file == NULL) {
        die("fopen record", 90);
    }
    fprintf(file, "%s %ld %ld %ld\n", kind, (long)pid, (long)getpid(), (long)getppid());
    if (fclose(file) != 0) {
        die("fclose record", 91);
    }
}

static void note_term(int signal_number) {
    (void)signal_number;
    terms_received++;
}

static void wait_with_canaries(void) {
    signal(SIGTERM, note_term);
    sig_atomic_t terms_reported = 0;
    for (;;) {
        record("tick", getpid());
        if (terms_reported != terms_received) {
            terms_reported = terms_received;
            record("term", getpid());
        }
        usleep(50000);
    }
}

static void idle(void) {
    record("idle", getpid());
    wait_with_canaries();
}

static void breed(_Atomic int *remaining, useconds_t delay) {
    signal(SIGTERM, SIG_IGN);
    for (;;) {
        if (atomic_fetch_sub(remaining, 1) <= 0) {
            for (;;) {
                pause();
            }
        }
        pid_t child = fork();
        if (child < 0) {
            continue;
        }
        if (child == 0) {
            (void)setsid();
        }
        if (delay > 0) {
            usleep(delay);
        }
    }
}

static pid_t spawn_detached(bool use_setsid) {
    posix_spawnattr_t attributes;
    int error = posix_spawnattr_init(&attributes);
    if (error != 0) {
        errno = error;
        die("posix_spawnattr_init", 92);
    }
    short flags = use_setsid ? POSIX_SPAWN_SETSID : POSIX_SPAWN_SETPGROUP;
    if (!use_setsid) {
        error = posix_spawnattr_setpgroup(&attributes, 0);
    }
    if (error == 0) {
        error = posix_spawnattr_setflags(&attributes, flags);
    }
    char *const arguments[] = {(char *)self_path, "idle", (char *)record_path, NULL};
    pid_t pid = -1;
    if (error == 0) {
        error = posix_spawn(&pid, self_path, NULL, &attributes, arguments, environ);
    }
    posix_spawnattr_destroy(&attributes);
    if (error != 0) {
        errno = error;
        die("posix_spawn", 92);
    }
    return pid;
}

int main(int argc, char **argv) {
    if (argc == 3 && strcmp(argv[1], "idle") == 0) {
        self_path = argv[0];
        record_path = argv[2];
        idle();
    }
    if (argc != 3) {
        fprintf(stderr, "usage: %s MODE [RECORD]\n", argv[0]);
        return 64;
    }
    self_path = argv[0];
    record_path = argv[2];
    bool discovery = strcmp(argv[1], "discovery") == 0;
    char discovery_record[PATH_MAX];
    if (discovery) {
        const char *scratch = getenv("TMPDIR");
        if (scratch == NULL) return 65;
        int length = snprintf(discovery_record, sizeof(discovery_record), "%s/record", scratch);
        if (length < 0 || (size_t)length >= sizeof(discovery_record)) {
            return 65;
        }
        record_path = discovery_record;
    }
    record("main", getpid());

    struct {
        uint64_t coalition_id[2];
        uint64_t reserved[3];
    } coalition = {0};
    if (proc_pidinfo(getpid(),20, 0, &coalition, sizeof(coalition)) != (int)sizeof(coalition)) {
        die("proc_pidinfo coalition", 95);
    }
    FILE *metadata = fopen(record_path, "a");
    if (metadata == NULL) {
        die("fopen metadata", 90);
    }
    fprintf(metadata, "coalition %llu %ld\n", (unsigned long long)coalition.coalition_id[0], (long)getpid());
    if (fclose(metadata) != 0) {
        die("fclose metadata", 91);
    }

    const char *mode = argv[1];
    if (strcmp(mode, "many") == 0 || strcmp(mode, "storm") == 0) {
        _Atomic int *remaining = mmap(NULL, sizeof(*remaining), PROT_READ | PROT_WRITE,
                                      MAP_SHARED | MAP_ANON, -1, 0);
        if (remaining == MAP_FAILED) {
            die("mmap", 96);
        }
        *remaining = 800;
        breed(remaining, strcmp(mode, "storm") == 0 ? 50 : 0);
    }

    pid_t pid = -1;
    bool wait = strstr(mode, "-wait") != NULL;
    if (strcmp(mode, "direct") == 0 || strcmp(mode, "direct-wait") == 0 || discovery) {
        pid = fork();
        if (pid == 0) {
            (void)setsid();
            idle();
        }
    } else if (strcmp(mode, "double") == 0 || strcmp(mode, "double-wait") == 0) {
        pid = fork();
        if (pid == 0) {
            pid_t second = fork();
            if (second == 0) {
                (void)setsid();
                idle();
            }
            _exit(second < 0 ? 93 : 0);
        }
    } else if (strcmp(mode, "spawn-sid") == 0 || strcmp(mode, "spawn-sid-wait") == 0) {
        pid = spawn_detached(true);
    } else if (strcmp(mode, "spawn-pgrp") == 0 || strcmp(mode, "spawn-pgrp-wait") == 0) {
        pid = spawn_detached(false);
    } else {
        fprintf(stderr, "unknown mode: %s\n", mode);
        return 64;
    }
    if (pid < 0) {
        die("fork", 94);
    }
    record("released", pid);
    if (discovery) {
        printf("{\"protocol_version\":1,\"targets\":[{\"label\":\"//p:c%llu\",\"kind\":\"cantor.command\",\"kind_version\":1,\"attributes\":{\"argv\":[\"/usr/bin/true\"],\"outputs\":[]}}],\"read_set\":{}}\n",
               (unsigned long long)coalition.coalition_id[0]);
        fflush(stdout);
    }
    if (wait) {
        wait_with_canaries();
    }
    return 0;
}
