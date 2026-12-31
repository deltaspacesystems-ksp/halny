#include "HalnyCore.h"
#include <dlfcn.h>
#include <fcntl.h>
#include <mach-o/loader.h>
#include <mach-o/nlist.h>
#include <mach/mach.h>
#include <pthread.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/sysctl.h>
#include <sys/types.h>
#include <unistd.h>

extern int csops(pid_t pid, unsigned int ops, void *useraddr, size_t usersize);
#define CS_OPS_STATUS 0
#define CS_DEBUGGED 0x10000000

bool halny_is_debugged(void) {
    uint32_t flags = 0;
    return csops(getpid(), CS_OPS_STATUS, &flags, sizeof(flags)) == 0 && (flags & CS_DEBUGGED);
}

bool halny_is_traced(void) {
    int mib[4] = {CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid()};
    struct kinfo_proc info = {0};
    size_t size = sizeof(info);
    return sysctl(mib, 4, &info, &size, NULL, 0) == 0 && (info.kp_proc.p_flag & P_TRACED);
}

/// Na urządzeniach z TXM samo podłączenie debugera nie wystarcza. Skrypt StikDebug musi zatwierdzić bufor JIT,
/// więc musi być podłączony w chwili startu QEMU. Warunki takie same jak w StikDebug (ProcessInfo+TXM.swift).
bool halny_needs_jit_script(void) {
    char machine[64] = {0};
    size_t size = sizeof(machine) - 1;
    sysctlbyname("hw.machine", machine, &size, NULL, 0);
    if (__builtin_available(iOS 27.0, *)) return strcmp(machine, "iPad8,11") && strcmp(machine, "iPad8,12");
    int major = 0, minor = 0;
    if (sscanf(machine, "iPhone%d,%d", &major, &minor) == 2) return major > 14 || (major == 14 && minor >= 2);
    if (sscanf(machine, "iPad%d,%d", &major, &minor) == 2) return major > 14 || (major == 14 && minor >= 5);
    return false;
}

static int (*qemu_init_fn)(int, const char **, const char **);
static int (*qemu_main_loop_fn)(void);
static void (*qemu_cleanup_fn)(int);

static pthread_t qemu_thread;
static bool launched;
static int saved_argc;
static const char **saved_argv;
static halny_exit_cb exit_cb;

static void finished(int code) {
    halny_exit_cb cb = exit_cb;
    exit_cb = NULL;
    if (cb) cb(code);
}

/// QEMU przy błędzie woła exit(). Kończymy wtedy tylko jego wątek, a nie całą aplikację.
static void on_process_exit(void) {
    if (launched && pthread_equal(pthread_self(), qemu_thread)) {
        finished(1);
        pthread_exit(NULL);
    }
}

/// Adres symbolu z tablicy symboli biblioteki, także nieeksportowanego.
static void *find_symbol(const void *inside, const char *name) {
    Dl_info info;
    if (!dladdr(inside, &info)) return NULL;
    const struct mach_header_64 *header = info.dli_fbase;
    if (header->magic != MH_MAGIC_64) return NULL;
    const struct load_command *cmd = (const void *)(header + 1);
    const struct segment_command_64 *text = NULL, *linkedit = NULL;
    const struct symtab_command *symtab = NULL;
    for (uint32_t i = 0; i < header->ncmds; i++) {
        if (cmd->cmd == LC_SEGMENT_64) {
            const struct segment_command_64 *segment = (const void *)cmd;
            if (!strcmp(segment->segname, SEG_TEXT)) text = segment;
            if (!strcmp(segment->segname, SEG_LINKEDIT)) linkedit = segment;
        } else if (cmd->cmd == LC_SYMTAB) {
            symtab = (const void *)cmd;
        }
        cmd = (const void *)((const char *)cmd + cmd->cmdsize);
    }
    if (!text || !linkedit || !symtab) return NULL;
    uintptr_t slide = (uintptr_t)header - text->vmaddr;
    uintptr_t base = slide + linkedit->vmaddr - linkedit->fileoff;
    const struct nlist_64 *symbols = (const void *)(base + symtab->symoff);
    const char *strings = (const char *)(base + symtab->stroff);
    for (uint32_t i = 0; i < symtab->nsyms; i++) {
        if ((symbols[i].n_type & N_STAB) || (symbols[i].n_type & N_TYPE) != N_SECT) continue;
        if (!strcmp(strings + symbols[i].n_un.n_strx, name)) return (void *)(slide + symbols[i].n_value);
    }
    return NULL;
}

/// QEMU blokuje zapis stanu, gdy maszyna ma kartę virgl, bo nie umie zapisać jej zasobów.
/// Agent odłącza sterownik przed zapisem, więc karta jest wtedy pusta i nie ma czego zapisywać.
/// Zdejmujemy tylko tę jedną blokadę. Jeśli jest jakakolwiek inna, zapis nadal zostanie odrzucony.
static void allow_idle_gpu_migration(void) {
    struct blocker { char **error; struct blocker *next; };
    struct blocker **list = find_symbol((const void *)qemu_init_fn, "_migration_blockers");
    if (!list || !*list || (*list)->next) return;
    char **error = (*list)->error;
    if (error && *error && !strcmp(*error, "virgl is not yet migratable")) *list = NULL;
}

static void *qemu_main(void *arg) {
    const char *envp[] = {NULL};
    pthread_setname_np("qemu");
    qemu_init_fn(saved_argc, saved_argv, envp);
    // Tu wątek nadal trzyma główną blokadę QEMU, więc zmiana jest bezpieczna.
    allow_idle_gpu_migration();
    int status = qemu_main_loop_fn();
    qemu_cleanup_fn(status);
    finished(0);
    return NULL;
}

int halny_qemu_launch(const char *dylib, int argc, const char *const *argv,
                      halny_exit_cb on_exit, char *err, size_t errlen) {
    if (launched) {
        snprintf(err, errlen, "QEMU działało już w tym procesie");
        return -1;
    }
    void *lib = dlopen(dylib, RTLD_LOCAL | RTLD_NOW);
    if (lib) {
        qemu_init_fn = dlsym(lib, "qemu_init");
        qemu_main_loop_fn = dlsym(lib, "qemu_main_loop");
        qemu_cleanup_fn = dlsym(lib, "qemu_cleanup");
    }
    if (!lib || !qemu_init_fn || !qemu_main_loop_fn || !qemu_cleanup_fn) {
        const char *e = dlerror();
        snprintf(err, errlen, "%s", e ? e : "niekompletna biblioteka QEMU");
        return -1;
    }
    saved_argc = argc;
    saved_argv = calloc((size_t)argc + 1, sizeof(char *));
    for (int i = 0; i < argc; i++) saved_argv[i] = strdup(argv[i]);
    exit_cb = on_exit;
    signal(SIGPIPE, SIG_IGN);
    atexit(on_process_exit);

    pthread_attr_t attr;
    pthread_attr_init(&attr);
    pthread_attr_set_qos_class_np(&attr, QOS_CLASS_USER_INTERACTIVE, 0);
    pthread_attr_setstacksize(&attr, 8 << 20);
    launched = true;
    int rc = pthread_create(&qemu_thread, &attr, qemu_main, NULL);
    pthread_attr_destroy(&attr);
    if (rc) {
        launched = false;
        snprintf(err, errlen, "pthread_create: %s", strerror(rc));
        return -1;
    }
    return 0;
}

int halny_socketpair(int *host, int *guest) {
    int fds[2];
    if (socketpair(AF_UNIX, SOCK_STREAM, 0, fds) != 0) return -1;
    int one = 1, size = 1 << 18;
    for (int i = 0; i < 2; i++) {
        setsockopt(fds[i], SOL_SOCKET, SO_NOSIGPIPE, &one, sizeof(one));
        setsockopt(fds[i], SOL_SOCKET, SO_SNDBUF, &size, sizeof(size));
        setsockopt(fds[i], SOL_SOCKET, SO_RCVBUF, &size, sizeof(size));
        fcntl(fds[i], F_SETFD, FD_CLOEXEC);
    }
    *host = fds[0];
    *guest = fds[1];
    return 0;
}

void halny_redirect_stderr(const char *path) {
    int fd = open(path, O_WRONLY | O_CREAT | O_TRUNC, 0644);
    if (fd < 0) return;
    dup2(fd, STDERR_FILENO);
    close(fd);
    setvbuf(stderr, NULL, _IOLBF, 0);
}

uint64_t halny_footprint(void) {
    task_vm_info_data_t info;
    mach_msg_type_number_t count = TASK_VM_INFO_COUNT;
    if (task_info(mach_task_self(), TASK_VM_INFO, (task_info_t)&info, &count) != KERN_SUCCESS) return 0;
    return info.phys_footprint;
}
