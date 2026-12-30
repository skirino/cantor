/*
 * Trusted root of one launchd Action job.  Private XNU structures below are
 * from bsd/sys/proc_info_private.h; exact-length checks are intentional.
 *
 * CONTROL_DIR and OUTPUT_DIR are provisioned by the trusted worker, outside
 * the Action sandbox.  Both final directories must be owned by this UID;
 * control has the additional mode 0700 invariant.  Keeping its descriptor open pins that directory while
 * fixed-name records are created with openat/renameat, without following a
 * final-component symlink or resolving an Action-supplied path component.
 */

#include <errno.h>
#include <fcntl.h>
#include <inttypes.h>
#include <libproc.h>
#include <limits.h>
#include <poll.h>
#include <sys/event.h>
#include <signal.h>
#include <stdarg.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/types.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

#define PRIVATE_PROC_PIDUNIQIDENTIFIERINFO 17
#define PRIVATE_PROC_PIDCOALITIONINFO 20
#define RESOURCE_COALITION_INDEX 0

#define POLL_INTERVAL_MS 100
#define CANCEL_POLL_INTERVAL_MS 50
#define CANCEL_GRACE_POLLS 20

struct proc_uniqidentifierinfo {
    uint8_t p_uuid[16];
    uint64_t p_uniqueid;
    uint64_t p_puniqueid;
    int32_t p_idversion;
    int32_t p_orig_ppidversion;
    uint64_t p_reserve2;
    uint64_t p_reserve3;
};

struct proc_pidcoalitioninfo {
    uint64_t coalition_id[2];
    uint64_t reserved1;
    uint64_t reserved2;
    uint64_t reserved3;
};

_Static_assert(sizeof(struct proc_uniqidentifierinfo) == 56,
               "private unique-identity ABI changed");
_Static_assert(sizeof(struct proc_pidcoalitioninfo) == 40,
               "private coalition ABI changed");

struct string_list {
    char *storage;
    char **entries;
};

struct options {
    const char *control_path;
    const char *output_path;
    pid_t worker_pid;
    uint64_t worker_unique_id;
    const char *working_directory;
    bool inherited_env;
};

static unsigned int temporary_counter;

static void sleep_milliseconds(long milliseconds)
{
    struct timespec delay = {
        .tv_sec = milliseconds / 1000,
        .tv_nsec = (milliseconds % 1000) * 1000000L,
    };

    while (nanosleep(&delay, &delay) == -1 && errno == EINTR) {
    }
}

static int process_identity(pid_t pid, struct proc_uniqidentifierinfo *info)
{
    memset(info, 0, sizeof(*info));
    int result = proc_pidinfo(pid, PRIVATE_PROC_PIDUNIQIDENTIFIERINFO, 0,
                              info, (int)sizeof(*info));
    if (result == (int)sizeof(*info)) {
        return 0;
    }
    if (result < 0) {
        return errno;
    }
    return result == 0 ? ESRCH : EPROTO;
}

static int own_coalition(uint64_t *coalition_id)
{
    struct proc_pidcoalitioninfo info;
    memset(&info, 0, sizeof(info));

    int result = proc_pidinfo(getpid(), PRIVATE_PROC_PIDCOALITIONINFO, 0,
                              &info, (int)sizeof(info));
    if (result != (int)sizeof(info)) {
        if (result < 0) {
            return errno;
        }
        return result == 0 ? ESRCH : EPROTO;
    }
    if (info.coalition_id[RESOURCE_COALITION_INDEX] == 0) {
        return ENOENT;
    }
    *coalition_id = info.coalition_id[RESOURCE_COALITION_INDEX];
    return 0;
}

static bool worker_matches(const struct options *options)
{
    struct proc_uniqidentifierinfo info;
    return process_identity(options->worker_pid, &info) == 0 &&
           info.p_uniqueid == options->worker_unique_id;
}

static int write_all(int fd, const char *data, size_t length)
{
    size_t offset = 0;
    while (offset < length) {
        ssize_t written = write(fd, data + offset, length - offset);
        if (written > 0) {
            offset += (size_t)written;
        } else if (written < 0 && errno == EINTR) {
            continue;
        } else {
            return written < 0 ? errno : EIO;
        }
    }
    return 0;
}

static int atomic_record(int directory_fd, const char *name,
                         const char *contents, size_t length)
{
    char temporary[96];
    int fd = -1;
    int error = 0;

    for (unsigned int attempt = 0; attempt < 1000; ++attempt) {
        int needed = snprintf(temporary, sizeof(temporary), ".%s.tmp.%ld.%u",
                              name, (long)getpid(), temporary_counter++);
        if (needed < 0 || (size_t)needed >= sizeof(temporary)) {
            return ENAMETOOLONG;
        }
        fd = openat(directory_fd, temporary,
                    O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC,
                    0600);
        if (fd >= 0) {
            break;
        }
        if (errno != EEXIST) {
            return errno;
        }
    }
    if (fd < 0) {
        return EEXIST;
    }

    error = write_all(fd, contents, length);
    if (error == 0 && fchmod(fd, 0600) == -1) {
        error = errno;
    }
    if (error == 0 && fsync(fd) == -1) {
        error = errno;
    }
    if (close(fd) == -1 && error == 0) {
        error = errno;
    }

    if (error == 0 && renameat(directory_fd, temporary, directory_fd, name) == -1) {
        error = errno;
    }
    if (error != 0) {
        int saved_error = error;
        (void)unlinkat(directory_fd, temporary, 0);
        return saved_error;
    }

    if (fsync(directory_fd) == -1) {
        return errno;
    }
    return 0;
}

static void diagnostic_without_record(const char *format, ...)
{
    char message[512];
    va_list arguments;

    va_start(arguments, format);
    (void)vsnprintf(message, sizeof(message), format, arguments);
    va_end(arguments);
    (void)dprintf(STDERR_FILENO, "cantor-supervisor: %s\n", message);
}

__attribute__((noreturn, format(printf, 2, 3)))
static void fail(int directory_fd, const char *format, ...)
{
    char message[480];
    char record[512];
    va_list arguments;

    va_start(arguments, format);
    (void)vsnprintf(message, sizeof(message), format, arguments);
    va_end(arguments);

    (void)dprintf(STDERR_FILENO, "cantor-supervisor: %s\n", message);
    int length = snprintf(record, sizeof(record), "%s\n", message);
    if (length > 0) {
        size_t size = (size_t)length < sizeof(record) ? (size_t)length
                                                      : sizeof(record) - 1;
        int error = atomic_record(directory_fd, "failure", record, size);
        if (error != 0) {
            (void)dprintf(STDERR_FILENO,
                          "cantor-supervisor: could not write failure record "
                          "(errno=%d)\n",
                          error);
        }
    }
    _Exit(EXIT_FAILURE);
}

__attribute__((noreturn)) static void remain_paused(int directory_fd)
{
    (void)close(directory_fd);
    for (;;) {
        (void)pause();
    }
}

static void free_strings(struct string_list *list)
{
    free(list->entries);
    free(list->storage);
    list->entries = NULL;
    list->storage = NULL;
}

/* A file of NUL-terminated strings written by the worker. */
static int load_strings(int directory_fd, const char *name,
                        struct string_list *list)
{
    int fd = openat(directory_fd, name,
                    O_RDONLY | O_NOFOLLOW | O_CLOEXEC);
    if (fd == -1) {
        return errno;
    }

    struct stat status;
    if (fstat(fd, &status) == -1) {
        int error = errno;
        (void)close(fd);
        return error;
    }
    if (!S_ISREG(status.st_mode)) {
        (void)close(fd);
        return EINVAL;
    }

    size_t length = 0;
    size_t capacity = 0;
    int error = 0;
    for (;;) {
        if (length == capacity) {
            size_t new_capacity = capacity == 0 ? 8192 : capacity * 2;
            if (new_capacity < capacity) {
                error = EOVERFLOW;
                break;
            }
            char *new_storage = realloc(list->storage, new_capacity);
            if (new_storage == NULL) {
                error = ENOMEM;
                break;
            }
            list->storage = new_storage;
            capacity = new_capacity;
        }

        ssize_t count = read(fd, list->storage + length, capacity - length);
        if (count > 0) {
            length += (size_t)count;
        } else if (count == 0) {
            break;
        } else if (errno != EINTR) {
            error = errno;
            break;
        }
    }
    if (close(fd) == -1 && error == 0) {
        error = errno;
    }
    if (error != 0) {
        return error;
    }
    if (length != 0 && list->storage[length - 1] != '\0') {
        return EINVAL;
    }

    size_t entry_count = 0;
    for (size_t offset = 0; offset < length; ++offset) {
        if (list->storage[offset] == '\0') {
            ++entry_count;
        }
    }

    if (entry_count == SIZE_MAX) {
        return EOVERFLOW;
    }
    list->entries = calloc(entry_count + 1, sizeof(*list->entries));
    if (list->entries == NULL) {
        return ENOMEM;
    }

    size_t entry = 0;
    size_t offset = 0;
    while (offset < length) {
        list->entries[entry++] = list->storage + offset;
        while (list->storage[offset] != '\0') {
            ++offset;
        }
        ++offset;
    }
    return 0;
}

static int load_environment(int directory_fd,
                            struct string_list *environment)
{
    int error = load_strings(directory_fd, "environment", environment);
    if (error != 0) {
        return error;
    }
    for (char **entry = environment->entries; *entry != NULL; ++entry) {
        const char *equals = strchr(*entry, '=');
        if (equals == NULL || equals == *entry) {
            return EINVAL;
        }
    }
    return 0;
}

static int load_argv(int directory_fd, struct string_list *arguments)
{
    int error = load_strings(directory_fd, "argv", arguments);
    if (error != 0) {
        return error;
    }
    if (arguments->entries[0] == NULL || arguments->entries[0][0] == '\0') {
        return EINVAL;
    }
    return 0;
}

static bool parse_pid(const char *text, pid_t *pid)
{
    if (*text == '\0') {
        return false;
    }
    for (const char *cursor = text; *cursor != '\0'; ++cursor) {
        if (*cursor < '0' || *cursor > '9') {
            return false;
        }
    }

    errno = 0;
    char *end = NULL;
    long value = strtol(text, &end, 10);
    if (errno != 0 || end == text || *end != '\0' || value <= 0 ||
        value > INT_MAX) {
        return false;
    }
    *pid = (pid_t)value;
    return true;
}

static bool parse_unique_id(const char *text, uint64_t *unique_id)
{
    if (*text == '\0') {
        return false;
    }
    for (const char *cursor = text; *cursor != '\0'; ++cursor) {
        if (*cursor < '0' || *cursor > '9') {
            return false;
        }
    }

    errno = 0;
    char *end = NULL;
    unsigned long long value = strtoull(text, &end, 10);
    if (errno != 0 || end == text || *end != '\0' || value == 0) {
        return false;
    }
    *unique_id = (uint64_t)value;
    return true;
}

static bool parse_options(int argc, char **argv, struct options *options)
{
    memset(options, 0, sizeof(*options));
    if (argc != 6 && argc != 7) {
        return false;
    }
    options->control_path = argv[1];
    options->output_path = argv[2];
    if (!parse_pid(argv[3], &options->worker_pid) ||
        !parse_unique_id(argv[4], &options->worker_unique_id)) {
        return false;
    }
    options->working_directory = argv[5];
    if (options->working_directory[0] == '\0') {
        return false;
    }

    if (argc == 7) {
        if (strcmp(argv[6], "--inherited-env") != 0) {
            return false;
        }
        options->inherited_env = true;
    }
    return true;
}

static int check_open_directory(int fd, bool require_private_mode)
{
    struct stat status;
    if (fstat(fd, &status) == -1) {
        int error = errno;
        (void)close(fd);
        errno = error;
        return -1;
    }
    if (!S_ISDIR(status.st_mode) || status.st_uid != geteuid() ||
        (require_private_mode && (status.st_mode & 07777) != 0700)) {
        (void)close(fd);
        errno = EPERM;
        return -1;
    }
    return fd;
}

static int open_checked_directory(const char *path, bool require_private_mode)
{
    int fd = open(path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC);
    return fd == -1 ? -1 : check_open_directory(fd, require_private_mode);
}

static int open_control_directory(const char *path)
{
    return open_checked_directory(path, true);
}

static int open_output_directory(const char *path)
{
    /* launchd can widen log-directory permissions after this process starts.
     * Only the recovery records, not its log parent, have a mode invariant. */
    return open_checked_directory(path, false);
}

static int prepare_exec_pipe(int pipe_fds[2])
{
    if (pipe(pipe_fds) == -1) {
        return errno;
    }
    for (int index = 0; index < 2; ++index) {
        int flags = fcntl(pipe_fds[index], F_GETFD);
        if (flags == -1 ||
            fcntl(pipe_fds[index], F_SETFD, flags | FD_CLOEXEC) == -1) {
            int error = errno;
            (void)close(pipe_fds[0]);
            (void)close(pipe_fds[1]);
            return error;
        }
    }
    int flags = fcntl(pipe_fds[0], F_GETFL);
    if (flags == -1 || fcntl(pipe_fds[0], F_SETFL, flags | O_NONBLOCK) == -1) {
        int error = errno;
        (void)close(pipe_fds[0]);
        (void)close(pipe_fds[1]);
        return error;
    }
    return 0;
}

static void child_exec(const struct options *options,
                       char **child_argv,
                       const struct string_list *environment,
                       int error_fd)
{
    (void)signal(SIGTERM, SIG_DFL);
    if (options->inherited_env) {
        (void)execve(child_argv[0], child_argv, environment->entries);
    } else {
        (void)execv(child_argv[0], child_argv);
    }

    int exec_error = errno;
    const char *bytes = (const char *)&exec_error;
    size_t remaining = sizeof(exec_error);
    while (remaining != 0) {
        ssize_t written = write(error_fd, bytes, remaining);
        if (written > 0) {
            bytes += written;
            remaining -= (size_t)written;
        } else if (written == 0 || (written < 0 && errno != EINTR)) {
            break;
        }
    }
    _Exit(127);
}

static int reap_direct_child(pid_t child_pid)
{
    int status;
    pid_t result;
    do {
        result = waitpid(child_pid, &status, 0);
    } while (result == -1 && errno == EINTR);
    return result == child_pid ? 0 : errno;
}

static void terminate_after_worker_loss(pid_t child_pid)
{
    bool still_owned = true;
    int status;

    /* The un-reaped direct-child PID cannot be recycled, unlike descendants. */
    (void)kill(child_pid, SIGTERM);
    for (int round = 0; round < CANCEL_GRACE_POLLS && still_owned; ++round) {
        sleep_milliseconds(CANCEL_POLL_INTERVAL_MS);
        pid_t result;
        do {
            result = waitpid(child_pid, &status, WNOHANG);
        } while (result == -1 && errno == EINTR);
        if (result == child_pid || (result == -1 && errno == ECHILD)) {
            still_owned = false;
        }
    }

    if (still_owned) {
        (void)kill(child_pid, SIGKILL);
        (void)reap_direct_child(child_pid);
    }
}

__attribute__((noreturn)) static void record_exit_and_pause(int directory_fd,
                                                             int exit_code)
{
    char record[32];
    int length = snprintf(record, sizeof(record), "%d\n", exit_code);
    if (length < 0 || (size_t)length >= sizeof(record)) {
        fail(directory_fd, "could not encode child exit status");
    }
    int error = atomic_record(directory_fd, "exit", record, (size_t)length);
    if (error != 0) {
        fail(directory_fd, "could not write exit record (errno=%d)", error);
    }
    remain_paused(directory_fd);
}

__attribute__((noreturn)) static void worker_was_lost(int directory_fd,
                                                       pid_t child_pid,
                                                       int exec_read_fd)
{
    if (exec_read_fd >= 0) {
        (void)close(exec_read_fd);
    }
    terminate_after_worker_loss(child_pid);
    record_exit_and_pause(directory_fd, 143);
}

static int await_exec(pid_t child_pid, int exec_read_fd,
                      const struct options *options, int *exec_error)
{
    char *destination = (char *)exec_error;
    size_t received = 0;

    while (received < sizeof(*exec_error)) {
        if (!worker_matches(options)) {
            return EOWNERDEAD;
        }

        struct pollfd descriptor = {
            .fd = exec_read_fd,
            .events = POLLIN,
            .revents = 0,
        };
        int ready = poll(&descriptor, 1, POLL_INTERVAL_MS);
        if (ready == -1) {
            if (errno == EINTR) {
                continue;
            }
            return errno;
        }
        if (ready == 0) {
            continue;
        }

        ssize_t count = read(exec_read_fd, destination + received,
                             sizeof(*exec_error) - received);
        if (count > 0) {
            received += (size_t)count;
        } else if (count == 0) {
            if (received != 0) {
                return EIO;
            }
            return 0;
        } else if (errno != EINTR && errno != EAGAIN && errno != EWOULDBLOCK) {
            return errno;
        }
    }

    (void)reap_direct_child(child_pid);
    return EPROTO;
}

int main(int argc, char **argv)
{
    struct options options;
    if (!parse_options(argc, argv, &options)) {
        (void)fprintf(stderr,
                      "usage: cantor-supervisor CONTROL_DIR OUTPUT_DIR WORKER_PID "
                      "WORKER_UNIQUE_ID WORKING_DIRECTORY [--inherited-env]\n");
        return EXIT_FAILURE;
    }
    if (signal(SIGTERM, SIG_IGN) == SIG_ERR) {
        diagnostic_without_record("could not establish supervisor SIGTERM disposition", 0);
        return EXIT_FAILURE;
    }

    int directory_fd = open_control_directory(options.control_path);
    if (directory_fd == -1) {
        diagnostic_without_record(
            "control directory must be a non-symlink owned by this UID with "
            "mode 0700 (errno=%d)",
            errno);
        return EXIT_FAILURE;
    }
    int output_directory_fd = open_output_directory(options.output_path);
    if (output_directory_fd == -1) {
        diagnostic_without_record(
            "output directory must be a non-symlink owned by this UID (errno=%d)",
            errno);
        (void)close(directory_fd);
        return EXIT_FAILURE;
    }
    (void)close(output_directory_fd);

    struct string_list arguments = {0};
    int argv_error = load_argv(directory_fd, &arguments);
    if (argv_error != 0) {
        fail(directory_fd, "could not load Action argv (errno=%d)", argv_error);
    }

    struct string_list environment = {0};
    if (options.inherited_env) {
        int error = load_environment(directory_fd, &environment);
        if (error != 0) {
            free_strings(&environment);
            fail(directory_fd, "could not load inherited environment (errno=%d)",
                 error);
        }
    }

    struct proc_uniqidentifierinfo worker_identity;
    int error = process_identity(options.worker_pid, &worker_identity);
    if (error != 0) {
        free_strings(&environment);
        fail(directory_fd, "worker identity unavailable (errno=%d)", error);
    }
    if (worker_identity.p_uniqueid != options.worker_unique_id) {
        free_strings(&environment);
        fail(directory_fd,
             "worker unique_id mismatch (expected=%" PRIu64 ", actual=%" PRIu64
             ")",
             options.worker_unique_id, worker_identity.p_uniqueid);
    }

    struct proc_uniqidentifierinfo own_identity;
    error = process_identity(getpid(), &own_identity);
    if (error != 0) {
        free_strings(&environment);
        fail(directory_fd, "own unique identity unavailable (errno=%d)", error);
    }
    uint64_t coalition_id = 0;
    error = own_coalition(&coalition_id);
    if (error != 0) {
        free_strings(&environment);
        fail(directory_fd, "own resource coalition unavailable (errno=%d)", error);
    }
    if (chdir(options.working_directory) == -1) {
        error = errno;
        free_strings(&environment);
        fail(directory_fd, "working directory unavailable (errno=%d)", error);
    }

    char ready[256];
    int ready_length = snprintf(
        ready, sizeof(ready),
        "pid=%ld\nunique_id=%" PRIu64 "\npid_version=%d\ncoalition_id=%" PRIu64
        "\n",
        (long)getpid(), own_identity.p_uniqueid, own_identity.p_idversion,
        coalition_id);
    if (ready_length < 0 || (size_t)ready_length >= sizeof(ready)) {
        free_strings(&environment);
        fail(directory_fd, "could not encode ready record");
    }
    error = atomic_record(directory_fd, "ready", ready, (size_t)ready_length);
    if (error != 0) {
        free_strings(&environment);
        fail(directory_fd, "could not write ready record (errno=%d)", error);
    }

    int exec_pipe[2];
    error = prepare_exec_pipe(exec_pipe);
    if (error != 0) {
        free_strings(&environment);
        fail(directory_fd, "could not create exec-status pipe (errno=%d)", error);
    }

    pid_t child_pid = fork();
    if (child_pid == -1) {
        error = errno;
        (void)close(exec_pipe[0]);
        (void)close(exec_pipe[1]);
        free_strings(&environment);
        fail(directory_fd, "could not fork Action child (errno=%d)", error);
    }
    if (child_pid == 0) {
        (void)close(exec_pipe[0]);
        child_exec(&options, arguments.entries, &environment, exec_pipe[1]);
    }

    (void)close(exec_pipe[1]);
    int exec_error = 0;
    error = await_exec(child_pid, exec_pipe[0], &options, &exec_error);
    if (error == EOWNERDEAD) {
        free_strings(&environment);
        worker_was_lost(directory_fd, child_pid, exec_pipe[0]);
    }
    (void)close(exec_pipe[0]);
    if (error == EPROTO) {
        free_strings(&environment);
        fail(directory_fd, "could not exec Action child (errno=%d)", exec_error);
    }
    if (error != 0) {
        free_strings(&environment);
        fail(directory_fd,
             "could not confirm Action child exec (errno=%d)", error);
    }
    free_strings(&environment);

    /* The exit of the child is waited for, not polled: a short Action would otherwise
     * last a whole interval. The interval only paces the check for a lost worker. */
    int exit_queue = kqueue();
    struct kevent child_exit;
    EV_SET(&child_exit, child_pid, EVFILT_PROC, EV_ADD | EV_ONESHOT, NOTE_EXIT, 0,
           NULL);
    int watching = exit_queue >= 0 &&
                   kevent(exit_queue, &child_exit, 1, NULL, 0, NULL) == 0;
    int exiting = 0;

    for (;;) {
        if (!worker_matches(&options)) {
            worker_was_lost(directory_fd, child_pid, -1);
        }

        int status;
        pid_t result = waitpid(child_pid, &status, exiting ? 0 : WNOHANG);
        if (result == child_pid) {
            int exit_code;
            if (WIFEXITED(status)) {
                exit_code = WEXITSTATUS(status);
            } else if (WIFSIGNALED(status)) {
                exit_code = 128 + WTERMSIG(status);
            } else {
                fail(directory_fd, "unexpected direct-child wait status");
            }
            record_exit_and_pause(directory_fd, exit_code);
        }
        if (result == -1 && errno != EINTR) {
            fail(directory_fd, "could not wait for direct child (errno=%d)", errno);
        }
        if (watching) {
            const struct timespec interval = {
                .tv_sec = 0,
                .tv_nsec = POLL_INTERVAL_MS * 1000000L,
            };
            struct kevent event;
            if (kevent(exit_queue, NULL, 0, &event, 1, &interval) == 1) {
                exiting = 1;
                watching = 0;
            }
        } else {
            sleep_milliseconds(POLL_INTERVAL_MS);
        }
    }
}
