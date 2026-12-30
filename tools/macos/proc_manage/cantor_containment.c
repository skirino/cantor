#include <bsm/libbsm.h>
#include <errno.h>
#include <fcntl.h>
#include <fts.h>
#include <inttypes.h>
#include <libproc.h>
#include <limits.h>
#include <mach/mach.h>
#include <signal.h>
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/clonefile.h>
#include <sys/proc.h>
#include <sys/stat.h>
#include <sys/types.h>
#include <sysexits.h>
#include <time.h>
#include <unistd.h>

#ifndef PROC_PIDUNIQIDENTIFIERINFO
#define PROC_PIDUNIQIDENTIFIERINFO 17
#endif
#ifndef PROC_PIDCOALITIONINFO
#define PROC_PIDCOALITIONINFO 20
#endif
#if PROC_PIDUNIQIDENTIFIERINFO != 17 || PROC_PIDCOALITIONINFO != 20
#error "unexpected private proc_pidinfo flavor values"
#endif

#define PROGRAM_NAME "cantor-containment"
#define NANOSECONDS_PER_SECOND UINT64_C(1000000000)
#define OPERATION_LIMIT_NANOSECONDS UINT64_C(10000000000)
#define DEFAULT_GRACE_NANOSECONDS UINT64_C(1000000000)
#define REAP_INTERVAL_NANOSECONDS UINT64_C(1000000)
#define GRACE_INTERVAL_NANOSECONDS UINT64_C(10000000)
#define IDENTITY_ABSENT 3

/* These private XNU flavors and records have no SDK compatibility contract. A
 * short or shifted record could alias process identities and redirect teardown,
 * so exact runtime sizes and identity rechecks must fail closed rather than
 * permitting a PID-only fallback. */
struct cantor_proc_uniqidentifierinfo {
    uint8_t uuid[16];
    uint64_t unique_id;
    uint64_t parent_unique_id;
    int32_t pid_version;
    int32_t original_parent_pid_version;
    uint64_t reserved2;
    uint64_t reserved3;
};

struct cantor_proc_pidcoalitioninfo {
    uint64_t coalition_id[2];
    uint64_t reserved1;
    uint64_t reserved2;
    uint64_t reserved3;
};

_Static_assert(sizeof(struct cantor_proc_uniqidentifierinfo) == 56,
               "unexpected PROC_PIDUNIQIDENTIFIERINFO layout");
_Static_assert(offsetof(struct cantor_proc_uniqidentifierinfo, unique_id) == 16,
               "unexpected unique_id offset");
_Static_assert(offsetof(struct cantor_proc_uniqidentifierinfo, parent_unique_id) == 24,
               "unexpected parent_unique_id offset");
_Static_assert(offsetof(struct cantor_proc_uniqidentifierinfo, pid_version) == 32,
               "unexpected pid_version offset");
_Static_assert(offsetof(struct cantor_proc_uniqidentifierinfo, reserved3) == 48,
               "unexpected reserved3 offset");
_Static_assert(sizeof(struct cantor_proc_pidcoalitioninfo) == 40,
               "unexpected PROC_PIDCOALITIONINFO layout");
_Static_assert(offsetof(struct cantor_proc_pidcoalitioninfo, reserved1) == 16,
               "unexpected coalition reserved1 offset");

struct member {
    pid_t pid;
    uint64_t unique_id;
    int32_t pid_version;
    uint32_t status;
};

struct census {
    struct member *members;
    size_t count;
    size_t capacity;
    bool saw_member_disappearance;
};

static void usage(FILE *stream) {
    fprintf(stream,
            "usage: %s check\n"
            "       %s coalition\n"
            "       %s identity PID\n"
            "       %s self\n"
            "       %s publish-registration SOURCE DEST\n"
            "       %s count CID\n"
            "       %s reap CID [--grace-nanoseconds N [--idle-member PID UNIQUE_ID]]\n",
            PROGRAM_NAME, PROGRAM_NAME, PROGRAM_NAME, PROGRAM_NAME, PROGRAM_NAME, PROGRAM_NAME, PROGRAM_NAME);
}

static void report_errno(const char *operation) {
    fprintf(stderr, "%s: %s: %s\n", PROGRAM_NAME, operation, strerror(errno));
}

static void report_mach(const char *operation, kern_return_t status) {
    fprintf(stderr, "%s: %s: %s\n", PROGRAM_NAME, operation, mach_error_string(status));
}

static int private_record_result(int result, size_t expected_size) {
    if (result < 0) {
        return errno == ESRCH ? 0 : -1;
    }
    if (result == 0) {
        return 0;
    }
    if ((size_t)result != expected_size) {
        errno = EIO;
        return -1;
    }
    return 1;
}

static int read_coalition(pid_t pid, uint64_t *coalition_id) {
    struct cantor_proc_pidcoalitioninfo info = {0};
    int result = proc_pidinfo(pid, PROC_PIDCOALITIONINFO, 0, &info, (int)sizeof(info));
    int status = private_record_result(result, sizeof(info));
    if (status <= 0) {
        return status;
    }
    if (info.coalition_id[0] == 0) {
        return 0;
    }
    *coalition_id = info.coalition_id[0];
    return 1;
}

static int read_identity(pid_t pid, struct cantor_proc_uniqidentifierinfo *identity) {
    memset(identity, 0, sizeof(*identity));
    int result = proc_pidinfo(pid, PROC_PIDUNIQIDENTIFIERINFO, 0, identity, (int)sizeof(*identity));
    int status = private_record_result(result, sizeof(*identity));
    if (status <= 0) {
        return status;
    }
    if (identity->unique_id == 0) {
        return 0;
    }
    return 1;
}

static int read_bsd_info(pid_t pid, struct proc_bsdshortinfo *info) {
    memset(info, 0, sizeof(*info));
    int result = proc_pidinfo(pid, PROC_PIDT_SHORTBSDINFO, 0, info, (int)sizeof(*info));
    int status = private_record_result(result, sizeof(*info));
    if (status <= 0) {
        return status;
    }
    if (info->pbsi_pid == 0) {
        return 0;
    }
    return 1;
}

static bool bsd_info_matches(pid_t pid, uid_t uid, const struct proc_bsdshortinfo *info) {
    return info->pbsi_pid == (uint32_t)pid && info->pbsi_uid == uid && info->pbsi_ruid == uid;
}

static int parse_u64(const char *text, uint64_t *value) {
    if (text == NULL || text[0] == '\0') {
        return -1;
    }
    uint64_t parsed = 0;
    for (const unsigned char *cursor = (const unsigned char *)text; *cursor != '\0'; cursor++) {
        if (*cursor < '0' || *cursor > '9') {
            return -1;
        }
        unsigned int digit = (unsigned int)(*cursor - '0');
        if (parsed > (UINT64_MAX - digit) / 10) {
            return -1;
        }
        parsed = parsed * 10 + digit;
    }
    *value = parsed;
    return 0;
}

static int monotonic_nanoseconds(uint64_t *result) {
    struct timespec now;
    if (clock_gettime(CLOCK_MONOTONIC, &now) != 0) {
        return -1;
    }
    if (now.tv_sec < 0 || now.tv_nsec < 0 || now.tv_nsec >= (long)NANOSECONDS_PER_SECOND) {
        errno = EIO;
        return -1;
    }
    uint64_t seconds = (uint64_t)now.tv_sec;
    if (seconds > (UINT64_MAX - (uint64_t)now.tv_nsec) / NANOSECONDS_PER_SECOND) {
        errno = EOVERFLOW;
        return -1;
    }
    *result = seconds * NANOSECONDS_PER_SECOND + (uint64_t)now.tv_nsec;
    return 0;
}

static int deadline_after(uint64_t duration, uint64_t *deadline) {
    uint64_t now;
    if (monotonic_nanoseconds(&now) != 0) {
        return -1;
    }
    if (duration > UINT64_MAX - now) {
        errno = EOVERFLOW;
        return -1;
    }
    *deadline = now + duration;
    return 0;
}

static int deadline_expired(uint64_t deadline, bool *expired) {
    uint64_t now;
    if (monotonic_nanoseconds(&now) != 0) {
        return -1;
    }
    *expired = now >= deadline;
    return 0;
}

static int pause_nanoseconds(uint64_t duration) {
    struct timespec request = {
        .tv_sec = (time_t)(duration / NANOSECONDS_PER_SECOND),
        .tv_nsec = (long)(duration % NANOSECONDS_PER_SECOND),
    };
    while (nanosleep(&request, &request) != 0) {
        if (errno != EINTR) {
            return -1;
        }
    }
    return 0;
}

static int pause_between_rounds(uint64_t deadline) {
    uint64_t now;
    if (monotonic_nanoseconds(&now) != 0) {
        return -1;
    }
    if (now >= deadline) {
        return 0;
    }
    uint64_t remaining = deadline - now;
    uint64_t delay = remaining < REAP_INTERVAL_NANOSECONDS ? remaining : REAP_INTERVAL_NANOSECONDS;
    struct timespec request = {
        .tv_sec = (time_t)(delay / NANOSECONDS_PER_SECOND),
        .tv_nsec = (long)(delay % NANOSECONDS_PER_SECOND),
    };
    while (nanosleep(&request, &request) != 0) {
        if (errno != EINTR) {
            return -1;
        }
    }
    return 0;
}

static int member_comparator(const void *left, const void *right) {
    const struct member *a = left;
    const struct member *b = right;
    if (a->pid < b->pid) {
        return -1;
    }
    if (a->pid > b->pid) {
        return 1;
    }
    if (a->unique_id < b->unique_id) {
        return -1;
    }
    return a->unique_id > b->unique_id ? 1 : 0;
}

static int reserve_member(struct census *census) {
    if (census->count < census->capacity) {
        return 0;
    }
    size_t new_capacity = census->capacity == 0 ? 16 : census->capacity;
    if (census->capacity != 0) {
        if (census->capacity > SIZE_MAX / 2) {
            errno = EOVERFLOW;
            return -1;
        }
        new_capacity = census->capacity * 2;
    }
    if (new_capacity > SIZE_MAX / sizeof(*census->members)) {
        errno = EOVERFLOW;
        return -1;
    }
    void *allocation = realloc(census->members, new_capacity * sizeof(*census->members));
    if (allocation == NULL) {
        return -1;
    }
    census->members = allocation;
    census->capacity = new_capacity;
    return 0;
}

static void destroy_census(struct census *census) {
    free(census->members);
    memset(census, 0, sizeof(*census));
}

static int grow_pid_buffer(pid_t **buffer, size_t *capacity) {
    if (*capacity > SIZE_MAX / 2) {
        errno = EOVERFLOW;
        return -1;
    }
    size_t new_capacity = *capacity * 2;
    if (new_capacity > SIZE_MAX / sizeof(**buffer) ||
        new_capacity > (size_t)INT_MAX / sizeof(**buffer)) {
        errno = EOVERFLOW;
        return -1;
    }
    void *allocation = realloc(*buffer, new_capacity * sizeof(**buffer));
    if (allocation == NULL) {
        return -1;
    }
    *buffer = allocation;
    *capacity = new_capacity;
    return 0;
}

static int list_all_pids(pid_t **buffer, size_t *count) {
    *buffer = NULL;
    *count = 0;
    /* proc_listallpids normalizes its result to a PID count even though its
     * input buffer size is in bytes; treating both as bytes silently truncates
     * the census and can falsely admit an empty coalition. */
    int initial_count = proc_listallpids(NULL, 0);
    if (initial_count <= 0) {
        if (initial_count == 0) {
            errno = EIO;
        }
        return -1;
    }

    size_t capacity = (size_t)initial_count;
    if (capacity > SIZE_MAX / sizeof(pid_t) || capacity > (size_t)INT_MAX / sizeof(pid_t)) {
        errno = EOVERFLOW;
        return -1;
    }
    pid_t *pids = malloc(capacity * sizeof(*pids));
    if (pids == NULL) {
        return -1;
    }

    for (;;) {
        int listed = proc_listallpids(pids, (int)(capacity * sizeof(*pids)));
        if (listed < 0) {
            int saved_errno = errno;
            free(pids);
            errno = saved_errno;
            return -1;
        }
        if (listed == 0 || (size_t)listed > capacity) {
            free(pids);
            errno = EIO;
            return -1;
        }
        if ((size_t)listed < capacity) {
            *buffer = pids;
            *count = (size_t)listed;
            return 0;
        }
        if (grow_pid_buffer(&pids, &capacity) != 0) {
            int saved_errno = errno;
            free(pids);
            errno = saved_errno;
            return -1;
        }
    }
}

static int take_census(uint64_t coalition_id, uid_t uid, struct census *result) {
    memset(result, 0, sizeof(*result));
    pid_t *pids = NULL;
    size_t pid_count = 0;
    if (list_all_pids(&pids, &pid_count) != 0) {
        return -1;
    }

    for (size_t index = 0; index < pid_count; index++) {
        pid_t pid = pids[index];
        if (pid <= 0) {
            continue;
        }

        uint64_t actual_coalition = 0;
        int status = read_coalition(pid, &actual_coalition);
        if (status < 0) {
            goto error;
        }
        if (status == 0 || actual_coalition != coalition_id) {
            continue;
        }

        struct proc_bsdshortinfo bsd_info;
        status = read_bsd_info(pid, &bsd_info);
        if (status < 0) {
            goto error;
        }
        if (status == 0) {
            result->saw_member_disappearance = true;
            continue;
        }
        if (!bsd_info_matches(pid, uid, &bsd_info) || bsd_info.pbsi_status == SZOMB) {
            continue;
        }

        struct cantor_proc_uniqidentifierinfo identity;
        status = read_identity(pid, &identity);
        if (status < 0) {
            goto error;
        }
        if (status == 0) {
            result->saw_member_disappearance = true;
            continue;
        }

        status = read_coalition(pid, &actual_coalition);
        if (status < 0) {
            goto error;
        }
        if (status == 0 || actual_coalition != coalition_id) {
            result->saw_member_disappearance = true;
            continue;
        }

        if (reserve_member(result) != 0) {
            goto error;
        }
        result->members[result->count++] = (struct member){
            .pid = pid,
            .unique_id = identity.unique_id,
            .pid_version = identity.pid_version,
            .status = bsd_info.pbsi_status,
        };
    }

    free(pids);
    if (result->count > 1) {
        qsort(result->members, result->count, sizeof(*result->members), member_comparator);
    }
    return 0;

error: {
        int saved_errno = errno;
        free(pids);
        destroy_census(result);
        errno = saved_errno;
        return -1;
    }
}

static bool same_members(const struct census *left, const struct census *right) {
    if (left->count != right->count) {
        return false;
    }
    for (size_t index = 0; index < left->count; index++) {
        if (left->members[index].pid != right->members[index].pid ||
            left->members[index].unique_id != right->members[index].unique_id) {
            return false;
        }
    }
    return true;
}

static int member_still_matches(const struct member *member, uint64_t coalition_id, uid_t uid) {
    struct cantor_proc_uniqidentifierinfo identity;
    int status = read_identity(member->pid, &identity);
    if (status <= 0) {
        return status;
    }
    if (identity.unique_id != member->unique_id || identity.pid_version != member->pid_version) {
        return 0;
    }

    struct proc_bsdshortinfo bsd_info;
    status = read_bsd_info(member->pid, &bsd_info);
    if (status <= 0) {
        return status;
    }
    if (!bsd_info_matches(member->pid, uid, &bsd_info) || bsd_info.pbsi_status == SZOMB) {
        return 0;
    }

    uint64_t actual_coalition = 0;
    status = read_coalition(member->pid, &actual_coalition);
    if (status <= 0) {
        return status;
    }
    return actual_coalition == coalition_id ? 1 : 0;
}

static int task_failure_is_disappearance(const struct member *member, uint64_t coalition_id,
                                         uid_t uid, const char *operation, kern_return_t task_status) {
    int matches = member_still_matches(member, coalition_id, uid);
    if (matches <= 0) {
        return matches;
    }
    report_mach(operation, task_status);
    errno = EIO;
    return -1;
}

static int signal_member(const struct member *member, uint64_t coalition_id, uid_t uid,
                         int signal_number) {
    int matches = member_still_matches(member, coalition_id, uid);
    if (matches <= 0) {
        return matches;
    }

    mach_port_name_t task = MACH_PORT_NULL;
    kern_return_t task_status = task_name_for_pid(mach_task_self(), member->pid, &task);
    if (task_status != KERN_SUCCESS) {
        return task_failure_is_disappearance(member, coalition_id, uid, "task_name_for_pid", task_status);
    }

    audit_token_t token = {0};
    mach_msg_type_number_t count = TASK_AUDIT_TOKEN_COUNT;
    kern_return_t info_status = task_info(task, TASK_AUDIT_TOKEN, (task_info_t)&token, &count);
    kern_return_t deallocate_status = mach_port_deallocate(mach_task_self(), task);
    if (deallocate_status != KERN_SUCCESS) {
        report_mach("mach_port_deallocate", deallocate_status);
        errno = EIO;
        return -1;
    }
    if (info_status != KERN_SUCCESS) {
        return task_failure_is_disappearance(member, coalition_id, uid, "task_info(TASK_AUDIT_TOKEN)",
                                             info_status);
    }
    if (count != TASK_AUDIT_TOKEN_COUNT) {
        fprintf(stderr, "%s: TASK_AUDIT_TOKEN returned an unexpected size\n", PROGRAM_NAME);
        errno = EIO;
        return -1;
    }
    if (audit_token_to_pid(token) != member->pid ||
        audit_token_to_pidversion(token) != member->pid_version ||
        audit_token_to_ruid(token) != uid || audit_token_to_euid(token) != uid) {
        return 0;
    }

    matches = member_still_matches(member, coalition_id, uid);
    if (matches <= 0) {
        return matches;
    }
    /*
     * A process that is exiting or in exec can answer EPERM for a moment before the token stops
     * matching it (ESRCH). The token still names one execution, so asking again is safe.
     */
    for (int attempt = 0; proc_signal_with_audittoken(&token, signal_number) != 0; attempt++) {
        if (errno == ESRCH) {
            return 0;
        }
        if (errno != EPERM || attempt >= 100) {
            int error = errno;
            fprintf(stderr, "%s: cannot signal PID %d\n", PROGRAM_NAME, (int)member->pid);
            errno = error;
            return -1;
        }
        if (pause_nanoseconds(1000000) != 0) {
            return -1;
        }
    }
    return 1;
}

static int cleanup_preflight_child(pid_t child, int release_fd) {
    int result = 0;
    int saved_errno = 0;
    if (release_fd >= 0 && close(release_fd) != 0) {
        saved_errno = errno;
        report_errno("close preflight release pipe");
        result = -1;
    }
    if (child > 0) {
        int wait_status = 0;
        pid_t waited;
        do {
            waited = waitpid(child, &wait_status, 0);
        } while (waited < 0 && errno == EINTR);
        if (waited != child) {
            if (result == 0) {
                report_errno("waitpid preflight child");
            }
            result = -1;
        } else if (!WIFEXITED(wait_status) || WEXITSTATUS(wait_status) != 0) {
            if (result == 0) {
                fprintf(stderr, "%s: preflight child did not exit cleanly\n", PROGRAM_NAME);
            }
            result = -1;
        }
    }
    if (saved_errno != 0) {
        errno = saved_errno;
    }
    return result;
}

static int command_check(void) {
    uid_t uid = getuid();
    if (uid != geteuid()) {
        fprintf(stderr, "%s: preflight requires matching real and effective UIDs\n", PROGRAM_NAME);
        return EX_UNAVAILABLE;
    }

    pid_t child = -1;
    int release_fd = -1;
    mach_port_name_t task = MACH_PORT_NULL;
    int exit_code = EX_UNAVAILABLE;

    uint64_t self_coalition = 0;
    int query_status = read_coalition(getpid(), &self_coalition);
    if (query_status < 0) {
        report_errno("PROC_PIDCOALITIONINFO preflight");
        goto cleanup;
    }
    if (query_status == 0) {
        fprintf(stderr, "%s: current process has no usable resource coalition\n", PROGRAM_NAME);
        goto cleanup;
    }
    struct cantor_proc_uniqidentifierinfo self_identity;
    query_status = read_identity(getpid(), &self_identity);
    if (query_status < 0) {
        report_errno("PROC_PIDUNIQIDENTIFIERINFO preflight");
        goto cleanup;
    }
    if (query_status == 0) {
        fprintf(stderr, "%s: current process has no usable unique identity\n", PROGRAM_NAME);
        goto cleanup;
    }

    int pipe_fds[2];
    if (pipe(pipe_fds) != 0) {
        report_errno("pipe preflight child");
        goto cleanup;
    }
    child = fork();
    if (child < 0) {
        int saved_errno = errno;
        close(pipe_fds[0]);
        close(pipe_fds[1]);
        errno = saved_errno;
        report_errno("fork preflight child");
        goto cleanup;
    }
    if (child == 0) {
        close(pipe_fds[1]);
        unsigned char byte;
        ssize_t read_result;
        do {
            read_result = read(pipe_fds[0], &byte, 1);
        } while (read_result < 0 && errno == EINTR);
        close(pipe_fds[0]);
        _exit(read_result == 0 ? 0 : 120);
    }
    release_fd = pipe_fds[1];
    if (close(pipe_fds[0]) != 0) {
        report_errno("close preflight pipe");
        goto cleanup;
    }

    struct proc_bsdshortinfo child_bsd_info;
    query_status = read_bsd_info(child, &child_bsd_info);
    if (query_status < 0) {
        report_errno("same-UID child BSD-info preflight");
        goto cleanup;
    }
    if (query_status == 0 || !bsd_info_matches(child, uid, &child_bsd_info)) {
        fprintf(stderr, "%s: preflight child is absent or has unexpected UID/PID metadata\n", PROGRAM_NAME);
        goto cleanup;
    }
    uint64_t child_coalition = 0;
    query_status = read_coalition(child, &child_coalition);
    if (query_status < 0) {
        report_errno("same-UID child coalition preflight");
        goto cleanup;
    }
    if (query_status == 0 || child_coalition != self_coalition) {
        fprintf(stderr, "%s: preflight child did not inherit the expected resource coalition\n", PROGRAM_NAME);
        goto cleanup;
    }
    struct cantor_proc_uniqidentifierinfo child_identity;
    query_status = read_identity(child, &child_identity);
    if (query_status < 0) {
        report_errno("same-UID child identity preflight");
        goto cleanup;
    }
    if (query_status == 0) {
        fprintf(stderr, "%s: preflight child has no usable unique identity\n", PROGRAM_NAME);
        goto cleanup;
    }

    kern_return_t task_status = task_name_for_pid(mach_task_self(), child, &task);
    if (task_status != KERN_SUCCESS) {
        report_mach("task_name_for_pid preflight child", task_status);
        goto cleanup;
    }
    audit_token_t token = {0};
    bool token_valid = false;
    mach_msg_type_number_t token_count = TASK_AUDIT_TOKEN_COUNT;
    kern_return_t info_status = task_info(task, TASK_AUDIT_TOKEN, (task_info_t)&token, &token_count);
    if (info_status != KERN_SUCCESS) {
        report_mach("task_info(TASK_AUDIT_TOKEN) preflight child", info_status);
        goto cleanup;
    }
    if (token_count != TASK_AUDIT_TOKEN_COUNT || audit_token_to_pid(token) != child ||
        audit_token_to_pidversion(token) != child_identity.pid_version ||
        audit_token_to_ruid(token) != uid || audit_token_to_euid(token) != uid) {
        fprintf(stderr, "%s: preflight child audit token does not match its process identity\n", PROGRAM_NAME);
        goto cleanup;
    }
    token_valid = true;
    if (proc_signal_with_audittoken(&token, SIGCONT) != 0) {
        report_errno("audit-token signal permission preflight");
        goto cleanup;
    }

    exit_code = 0;

cleanup:
    if (task != MACH_PORT_NULL) {
        kern_return_t status = mach_port_deallocate(mach_task_self(), task);
        if (status != KERN_SUCCESS) {
            report_mach("mach_port_deallocate preflight child", status);
            exit_code = EX_UNAVAILABLE;
        }
    }
    if (cleanup_preflight_child(child, release_fd) != 0) {
        exit_code = EX_UNAVAILABLE;
    }
    if (exit_code == 0 && token_valid) {
        errno = 0;
        if (proc_signal_with_audittoken(&token, SIGCONT) == 0 || errno != ESRCH) {
            fprintf(stderr, "%s: stale preflight audit token was not rejected after child exit\n", PROGRAM_NAME);
            exit_code = EX_UNAVAILABLE;
        }
    }
    if (exit_code == 0) {
        printf("ok: private ABI and same-UID audit-token signalling preflight passed (coalition %" PRIu64 ")\n",
               self_coalition);
    }
    return exit_code;
}

static int command_coalition(void) {
    uint64_t coalition_id = 0;
    int status = read_coalition(getpid(), &coalition_id);
    if (status < 0) {
        report_errno("PROC_PIDCOALITIONINFO");
        return EX_UNAVAILABLE;
    }
    if (status == 0) {
        fprintf(stderr, "%s: current process has no resource coalition\n", PROGRAM_NAME);
        return EX_UNAVAILABLE;
    }
    printf("%" PRIu64 "\n", coalition_id);
    return 0;
}

static int command_identity(pid_t pid) {
    uid_t uid = getuid();
    struct proc_bsdshortinfo bsd_info;
    int status = read_bsd_info(pid, &bsd_info);
    if (status < 0) {
        report_errno("PROC_PIDT_SHORTBSDINFO identity query");
        return EX_UNAVAILABLE;
    }
    if (status == 0 || !bsd_info_matches(pid, uid, &bsd_info)) {
        fprintf(stderr, "%s: PID %ld is absent or is not an accessible same-UID process\n",
                PROGRAM_NAME, (long)pid);
        return IDENTITY_ABSENT;
    }

    struct cantor_proc_uniqidentifierinfo identity;
    status = read_identity(pid, &identity);
    if (status < 0) {
        report_errno("PROC_PIDUNIQIDENTIFIERINFO identity query");
        return EX_UNAVAILABLE;
    }
    if (status == 0) {
        fprintf(stderr, "%s: PID %ld disappeared during identity query\n", PROGRAM_NAME, (long)pid);
        return IDENTITY_ABSENT;
    }
    printf("unique_id=%" PRIu64 "\npid_version=%" PRId32 "\n",
           identity.unique_id, identity.pid_version);
    return 0;
}

/* Unlike mv, an exclusive rename cannot move SOURCE inside an existing DEST.
 * RENAME_EXCL also makes a destination created after the caller's freshness
 * check a hard publication failure instead of an overwrite. */
static int command_publish_registration(const char *source, const char *destination) {
    if (source[0] != '/' || destination[0] != '/') {
        fprintf(stderr, "%s: registration rename paths must be absolute\n", PROGRAM_NAME);
        return EX_USAGE;
    }
    if (renameatx_np(AT_FDCWD, source, AT_FDCWD, destination, RENAME_EXCL) != 0) {
        report_errno("exclusive registration rename");
        return EX_CANTCREAT;
    }
    return 0;
}

/*
 * Waits out the SIGTERM grace, or less: the idle member (the supervisor, which ignores SIGTERM) has
 * nothing to clean up, so once no one else is left there is nothing to wait for.
 */
static int wait_grace(uint64_t coalition_id, uid_t uid, uint64_t grace_nanoseconds,
                      const struct member *idle) {
    if (grace_nanoseconds == 0) {
        return 0;
    }
    uint64_t end;
    if (deadline_after(grace_nanoseconds, &end) != 0) {
        return -1;
    }
    for (;;) {
        struct census current;
        if (take_census(coalition_id, uid, &current) != 0) {
            return -1;
        }
        bool done = !current.saw_member_disappearance &&
                    (current.count == 0 ||
                     (idle != NULL && current.count == 1 && current.members[0].pid == idle->pid &&
                      current.members[0].unique_id == idle->unique_id));
        destroy_census(&current);
        uint64_t now;
        if (monotonic_nanoseconds(&now) != 0) {
            return -1;
        }
        if (done || now >= end) {
            return 0;
        }
        uint64_t remaining = end - now;
        if (pause_nanoseconds(remaining < GRACE_INTERVAL_NANOSECONDS ? remaining
                                                                     : GRACE_INTERVAL_NANOSECONDS) != 0) {
            return -1;
        }
    }
}

static int command_reap(uint64_t coalition_id, uint64_t grace_nanoseconds, const struct member *idle) {
    if (coalition_id <= 1) {
        fprintf(stderr, "%s: coalition ID must be greater than 1\n", PROGRAM_NAME);
        return EX_USAGE;
    }
    uint64_t self_coalition = 0;
    int self_status = read_coalition(getpid(), &self_coalition);
    if (self_status < 0) {
        report_errno("PROC_PIDCOALITIONINFO for reaper");
        return EX_UNAVAILABLE;
    }
    if (self_status == 0) {
        fprintf(stderr, "%s: reaper has no usable resource coalition\n", PROGRAM_NAME);
        return EX_UNAVAILABLE;
    }
    if (self_coalition == coalition_id) {
        fprintf(stderr, "%s: refusing to reap the coalition containing this process\n", PROGRAM_NAME);
        return EX_USAGE;
    }

    if (grace_nanoseconds > UINT64_MAX - OPERATION_LIMIT_NANOSECONDS) {
        errno = EOVERFLOW;
        report_errno("construct monotonic reap deadline");
        return EX_USAGE;
    }
    uint64_t deadline;
    if (deadline_after(grace_nanoseconds + OPERATION_LIMIT_NANOSECONDS, &deadline) != 0) {
        report_errno("construct monotonic reap deadline");
        return EX_USAGE;
    }

    uid_t uid = getuid();
    struct census initial = {0};
    if (take_census(coalition_id, uid, &initial) != 0) {
        report_errno("initial coalition census");
        destroy_census(&initial);
        return EX_OSERR;
    }
    for (size_t index = 0; index < initial.count; index++) {
        if (signal_member(&initial.members[index], coalition_id, uid, SIGTERM) < 0) {
            report_errno("audit-token SIGTERM");
            destroy_census(&initial);
            return EX_OSERR;
        }
    }
    destroy_census(&initial);
    if (wait_grace(coalition_id, uid, grace_nanoseconds, idle) != 0) {
        report_errno("wait for coalition SIGTERM grace");
        return EX_OSERR;
    }

    struct census previous = {0};
    bool has_previous = false;
    size_t last_member_count = 0;
    bool has_census = false;
    int exit_code = EX_SOFTWARE;

    for (;;) {
        bool expired;
        if (deadline_expired(deadline, &expired) != 0) {
            report_errno("read monotonic reap clock");
            goto cleanup;
        }
        if (expired) {
            exit_code = EX_TEMPFAIL;
            goto cleanup;
        }

        struct census current;
        if (take_census(coalition_id, uid, &current) != 0) {
            report_errno("coalition census");
            goto cleanup;
        }
        last_member_count = current.count;
        has_census = true;
        if (deadline_expired(deadline, &expired) != 0) {
            report_errno("read monotonic reap clock");
            destroy_census(&current);
            goto cleanup;
        }
        if (expired) {
            destroy_census(&current);
            exit_code = EX_TEMPFAIL;
            goto cleanup;
        }
        if (current.count == 0 && !current.saw_member_disappearance) {
            destroy_census(&current);
            exit_code = 0;
            goto cleanup;
        }
        if (current.count == 0) {
            destroy_census(&current);
            destroy_census(&previous);
            has_previous = false;
            if (pause_between_rounds(deadline) != 0) {
                report_errno("wait between coalition censuses");
                goto cleanup;
            }
            continue;
        }

        bool all_stopped = true;
        for (size_t index = 0; index < current.count; index++) {
            if (current.members[index].status != SSTOP) {
                all_stopped = false;
                break;
            }
        }

        if (all_stopped && has_previous && !previous.saw_member_disappearance &&
            !current.saw_member_disappearance && same_members(&previous, &current)) {
            for (size_t index = 0; index < current.count; index++) {
                if (deadline_expired(deadline, &expired) != 0) {
                    report_errno("read monotonic reap clock");
                    destroy_census(&current);
                    goto cleanup;
                }
                if (expired) {
                    destroy_census(&current);
                    exit_code = EX_TEMPFAIL;
                    goto cleanup;
                }
                int status = signal_member(&current.members[index], coalition_id, uid, SIGKILL);
                if (status < 0) {
                    report_errno("audit-token SIGKILL");
                    destroy_census(&current);
                    goto cleanup;
                }
            }
            destroy_census(&previous);
            has_previous = false;
        } else {
            for (size_t index = 0; index < current.count; index++) {
                if (deadline_expired(deadline, &expired) != 0) {
                    report_errno("read monotonic reap clock");
                    destroy_census(&current);
                    goto cleanup;
                }
                if (expired) {
                    destroy_census(&current);
                    exit_code = EX_TEMPFAIL;
                    goto cleanup;
                }
                if (current.members[index].status == SSTOP) {
                    continue;
                }
                int status = signal_member(&current.members[index], coalition_id, uid, SIGSTOP);
                if (status < 0) {
                    report_errno("audit-token SIGSTOP");
                    destroy_census(&current);
                    goto cleanup;
                }
            }
            destroy_census(&previous);
            previous = current;
            memset(&current, 0, sizeof(current));
            has_previous = true;
        }
        destroy_census(&current);

        if (pause_between_rounds(deadline) != 0) {
            report_errno("wait between coalition censuses");
            goto cleanup;
        }
    }

cleanup:
    destroy_census(&previous);
    if (exit_code == 0) {
        printf("ok: coalition %" PRIu64 " is empty\n", coalition_id);
    } else if (exit_code == EX_TEMPFAIL) {
        if (has_census) {
            fprintf(stderr,
                    "%s: reap deadline expired after %" PRIu64
                    " nanoseconds; coalition %" PRIu64 " had %zu member(s) in its last census\n",
                    PROGRAM_NAME, grace_nanoseconds, coalition_id, last_member_count);
        } else {
            fprintf(stderr,
                    "%s: reap deadline expired after %" PRIu64
                    " nanoseconds before coalition %" PRIu64 " completed a census\n",
                    PROGRAM_NAME, grace_nanoseconds, coalition_id);
        }
    }
    return exit_code;
}

/*
 * A whole tree input in one system call (cantor-679o). clonefile(2) discourages directories because the
 * source may change under it; the sources cloned here are prepared trees that nothing writes to.
 */
static int command_clone_tree(const char *source, const char *destination) {
    if (clonefile(source, destination, 0) != 0) {
        report_errno("clone tree");
        return EX_OSERR;
    }
    return 0;
}

static uint64_t fnv1a(uint64_t hash, const void *data, size_t size) {
    const unsigned char *bytes = data;
    for (size_t i = 0; i < size; i++) {
        hash = (hash ^ bytes[i]) * UINT64_C(1099511628211);
    }
    return hash;
}

static int by_name(const FTSENT **left, const FTSENT **right) {
    return strcmp((*left)->fts_name, (*right)->fts_name);
}

/*
 * A digest of what changes when anything in a file or tree is written, renamed, added, removed or given
 * other metadata: two equal results mean it was left alone. Contents are not read (cantor-ixky).
 */
static int command_tree_state(char *root) {
    char *const roots[] = {root, NULL};
    FTS *tree = fts_open(roots, FTS_PHYSICAL | FTS_NOCHDIR, by_name);
    if (tree == NULL) {
        report_errno("open tree");
        return EX_OSERR;
    }
    uint64_t hash = UINT64_C(14695981039346656037);
    int status = 0;
    FTSENT *entry;
    while ((errno = 0, entry = fts_read(tree)) != NULL) {
        if (entry->fts_info == FTS_DP) {
            continue;
        }
        if (entry->fts_info == FTS_ERR || entry->fts_info == FTS_DNR || entry->fts_info == FTS_NS) {
            errno = entry->fts_errno;
            report_errno("read tree");
            status = EX_OSERR;
            break;
        }
        const struct stat *info = entry->fts_statp;
        const uint64_t fields[] = {
            (uint64_t)info->st_ino,
            (uint64_t)info->st_mode,
            (uint64_t)info->st_nlink,
            (uint64_t)info->st_size,
            (uint64_t)info->st_mtimespec.tv_sec,
            (uint64_t)info->st_mtimespec.tv_nsec,
            (uint64_t)info->st_ctimespec.tv_sec,
            (uint64_t)info->st_ctimespec.tv_nsec,
        };
        const char *relative = entry->fts_path + strlen(root);
        hash = fnv1a(hash, relative, strlen(relative) + 1);
        hash = fnv1a(hash, fields, sizeof(fields));
    }
    if (entry == NULL && errno != 0) {
        report_errno("read tree");
        status = EX_OSERR;
    }
    fts_close(tree);
    if (status == 0) {
        printf("%016" PRIx64 "\n", hash);
    }
    return status;
}

int main(int argc, char **argv) {
    if (argc == 2 && (strcmp(argv[1], "--help") == 0 || strcmp(argv[1], "-h") == 0 ||
                      strcmp(argv[1], "help") == 0)) {
        usage(stdout);
        return 0;
    }
    if (argc == 4 && strcmp(argv[1], "clone-tree") == 0) {
        return command_clone_tree(argv[2], argv[3]);
    }
    if (argc == 3 && strcmp(argv[1], "tree-state") == 0) {
        return command_tree_state(argv[2]);
    }
    if (argc == 2 && strcmp(argv[1], "check") == 0) {
        return command_check();
    }
    if (argc == 2 && strcmp(argv[1], "coalition") == 0) {
        return command_coalition();
    }
    if (argc == 2 && strcmp(argv[1], "self") == 0) {
        pid_t parent = getppid();
        printf("pid=%ld\nuid=%lu\n", (long)parent, (unsigned long)getuid());
        return command_identity(parent);
    }
    if (argc == 3 && strcmp(argv[1], "identity") == 0) {
        uint64_t parsed_pid;
        if (parse_u64(argv[2], &parsed_pid) != 0 || parsed_pid == 0 || parsed_pid > INT_MAX) {
            fprintf(stderr, "%s: invalid PID: %s\n", PROGRAM_NAME, argv[2]);
            return EX_USAGE;
        }
        return command_identity((pid_t)parsed_pid);
    }
    if (argc == 4 && strcmp(argv[1], "publish-registration") == 0) {
        return command_publish_registration(argv[2], argv[3]);
    }
    if (argc == 3 && strcmp(argv[1], "count") == 0) {
        uint64_t coalition_id;
        if (parse_u64(argv[2], &coalition_id) != 0 || coalition_id <= 1) {
            fprintf(stderr, "%s: invalid coalition ID: %s\n", PROGRAM_NAME, argv[2]);
            return EX_USAGE;
        }
        struct census current = {0};
        if (take_census(coalition_id, getuid(), &current) != 0) {
            report_errno("coalition census");
            destroy_census(&current);
            return EX_OSERR;
        }
        printf("%zu\n", current.count);
        destroy_census(&current);
        return 0;
    }
    if (argc >= 3 && strcmp(argv[1], "reap") == 0) {
        uint64_t coalition_id;
        if (parse_u64(argv[2], &coalition_id) != 0 || coalition_id <= 1) {
            fprintf(stderr, "%s: invalid coalition ID: %s\n", PROGRAM_NAME, argv[2]);
            usage(stderr);
            return EX_USAGE;
        }
        uint64_t grace = DEFAULT_GRACE_NANOSECONDS;
        struct member idle = {0};
        bool has_idle = argc == 8;
        if (has_idle) {
            uint64_t idle_pid;
            if (strcmp(argv[5], "--idle-member") != 0 || parse_u64(argv[6], &idle_pid) != 0 ||
                idle_pid == 0 || idle_pid > INT_MAX || parse_u64(argv[7], &idle.unique_id) != 0) {
                fprintf(stderr, "%s: invalid idle member\n", PROGRAM_NAME);
                usage(stderr);
                return EX_USAGE;
            }
            idle.pid = (pid_t)idle_pid;
        }
        if (argc == 5 || has_idle) {
            if (strcmp(argv[3], "--grace-nanoseconds") != 0 ||
                parse_u64(argv[4], &grace) != 0) {
                fprintf(stderr, "%s: invalid grace interval\n", PROGRAM_NAME);
                usage(stderr);
                return EX_USAGE;
            }
        } else if (argc != 3) {
            usage(stderr);
            return EX_USAGE;
        }
        return command_reap(coalition_id, grace, has_idle ? &idle : NULL);
    }

    usage(stderr);
    return EX_USAGE;
}
