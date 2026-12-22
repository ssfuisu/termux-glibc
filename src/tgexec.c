/*
 * tgexec - the exec layer behind termux-glibc ("tg") mode.
 *
 * The same source is built twice:
 *   libtg-glibc.so   loaded into glibc processes through GLIBC_LD_PRELOAD, and
 *                    into musl ones (our musl loader reads the same variable)
 *   libtg-bionic.so  loaded into Android processes through LD_PRELOAD (-DTG_BIONIC)
 *
 * Android has no /lib/ld-linux-*.so, /bin/bash or /usr/bin/env, so the kernel
 * refuses ordinary Linux programs and scripts. Every exec*() / posix_spawn*()
 * call goes through plan_exec(), which
 *   - starts Linux glibc binaries through Termux's glibc loader,
 *   - starts Linux musl binaries through our own musl loader,
 *   - starts x86 binaries on ARM through box64, when it is installed,
 *   - maps /bin, /usr/bin, ... to $PREFIX/glibc/bin first, then $PREFIX/bin,
 *   - does the same for the interpreter in "#!" lines,
 *   - leaves everything else untouched.
 *
 * A program started through the loader sees the loader in /proc/self/exe, so
 * the glibc build also reports the real program there. Programs that find
 * their own files that way (node, bun, ...) need it.
 */
#define _GNU_SOURCE
#undef _FORTIFY_SOURCE
#include <alloca.h>
#include <elf.h>
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <spawn.h>
#include <stdarg.h>
#include <stddef.h>
#include <stdio.h>
#include <string.h>
#include <sys/prctl.h>
#include <sys/syscall.h>
#include <unistd.h>

#define PFX  "/data/data/com.termux/files/usr"
#define GPFX PFX "/glibc"
#define TG_LIB PFX "/libexec/tg"

#if defined(__aarch64__)
# define NATIVE_MACHINE EM_AARCH64
# define LDSO GPFX "/lib/ld-linux-aarch64.so.1"
# define MUSL_LDSO TG_LIB "/ld-musl-aarch64.so.1"
#elif defined(__x86_64__)
# define NATIVE_MACHINE EM_X86_64
# define LDSO GPFX "/lib/ld-linux-x86-64.so.2"
# define MUSL_LDSO TG_LIB "/ld-musl-x86_64.so.1"
#else
# error "unsupported architecture"
#endif

#define EXPORT       __attribute__((visibility("default")))
#define DEFAULT_PATH GPFX "/bin:" PFX "/bin:/system/bin"
#define SELF_EXE     "/proc/self/exe"
#define BIONIC_LIB   TG_LIB "/libtg-bionic.so"
#define BOX64        GPFX "/bin/box64"
#define GLIBC_LIB    TG_LIB "/libtg-glibc.so"
#define MAX_SHEBANGS 4
/* Room in front of argv: 2 slots per "#!" level and 4 for the loader. */
#define ARGV_ROOM    (MAX_SHEBANGS * 2 + 4)

extern char **environ;
extern void *dlsym(void *, const char *);
#define NEXT(name) ((__typeof__(&name))dlsym((void *)-1L, #name))

/* ---- libc independent helpers ------------------------------------------ */

#ifdef TG_BIONIC
extern int *__errno(void);
# define ERRNO (*__errno())
#else
# define ERRNO errno
#endif

/* Raw system calls: usable between vfork() and exec, and never hooked. */
static long raw(long n, long a, long b, long c, long d, long e)
{
#if defined(__aarch64__)
	register long x8 __asm__("x8") = n;
	register long x0 __asm__("x0") = a;
	register long x1 __asm__("x1") = b;
	register long x2 __asm__("x2") = c;
	register long x3 __asm__("x3") = d;
	register long x4 __asm__("x4") = e;
	__asm__ volatile("svc 0" : "+r"(x0)
		: "r"(x8), "r"(x1), "r"(x2), "r"(x3), "r"(x4) : "memory", "cc");
	return x0;
#else
	long ret;
	register long r10 __asm__("r10") = d;
	register long r8 __asm__("r8") = e;
	__asm__ volatile("syscall" : "=a"(ret)
		: "a"(n), "D"(a), "S"(b), "d"(c), "r"(r10), "r"(r8)
		: "rcx", "r11", "memory", "cc");
	return ret;
#endif
}

static long ret_errno(long r)
{
	if (r < 0) {
		ERRNO = (int)-r;
		return -1;
	}
	return r;
}

static int raw_open(const char *path, int flags)
{
	return (int)raw(SYS_openat, AT_FDCWD, (long)path, flags | O_CLOEXEC, 0, 0);
}

static int can_access(const char *path, int mode)
{
	return raw(SYS_faccessat, AT_FDCWD, (long)path, mode, 0, 0) == 0;
}

static int starts_with(const char *s, const char *prefix)
{
	return strncmp(s, prefix, strlen(prefix)) == 0;
}

static const char *base_name(const char *path)
{
	const char *slash = strrchr(path, '/');
	return slash ? slash + 1 : path;
}

/* Join three strings into buf; returns 0 when they do not fit. */
static int join(char *buf, size_t size, const char *a, const char *b, const char *c)
{
	size_t la = strlen(a), lb = strlen(b), lc = strlen(c);
	if (la + lb + lc >= size)
		return 0;
	memcpy(buf, a, la);
	memcpy(buf + la, b, lb);
	memcpy(buf + la + lb, c, lc + 1);
	return 1;
}

static size_t count(char *const *list)
{
	size_t n = 0;
	while (list && list[n])
		n++;
	return n;
}

/* Resolved path of an open file; empty when unknown. */
static void fd_path(int fd, char *buf)
{
	char link[32];
	int i = sizeof(link) - 1;
	link[i] = 0;
	do
		link[--i] = (char)('0' + fd % 10);
	while (fd /= 10);
	i -= 14;
	memcpy(link + i, "/proc/self/fd/", 14);
	long n = raw(SYS_readlinkat, AT_FDCWD, (long)(link + i), (long)buf, PATH_MAX - 1, 0);
	buf[n > 0 ? n : 0] = 0;
}

static const char *env_get(char *const *envp, const char *name)
{
	size_t len = strlen(name);
	for (; envp && *envp; envp++)
		if (!strncmp(*envp, name, len) && (*envp)[len] == '=')
			return *envp + len + 1;
	return NULL;
}

/* ---- the program behind /proc/self/exe --------------------------------- */

static char self_exe[PATH_MAX];

#ifndef TG_BIONIC
static int in_box64;

static int is_self_exe(const char *path)
{
	if (!self_exe[0] || !path || !starts_with(path, "/proc/"))
		return 0;
	if (!strcmp(path, SELF_EXE))
		return 1;
	long pid = 0;
	const char *p = path + 6;
	for (; *p >= '0' && *p <= '9' && pid < INT_MAX; p++)
		pid = pid * 10 + (*p - '0');
	return pid && !strcmp(p, "/exe") && pid == raw(SYS_getpid, 0, 0, 0, 0, 0);
}

/* When this process is the loader, its command line names the program:
 *   ld.so [--option [value]]... program [argument]... */
__attribute__((constructor)) static void init_self_exe(void)
{
	static const char *const with_value[] = {
		"--argv0", "--library-path", "--inhibit-rpath", "--audit", "--preload",
		"--glibc-hwcaps-prepend", "--glibc-hwcaps-mask",
	};
	char buf[2 * PATH_MAX];
	long n = raw(SYS_readlinkat, AT_FDCWD, (long)SELF_EXE, (long)buf, PATH_MAX - 1, 0);
	if (n <= 0)
		return;
	buf[n] = 0;
	in_box64 = !strcmp(buf, BOX64);
	if (!starts_with(buf, GPFX "/lib/ld") && strcmp(buf, MUSL_LDSO))
		return;
	int fd = raw_open("/proc/self/cmdline", O_RDONLY);
	if (fd < 0)
		return;
	n = raw(SYS_pread64, fd, (long)buf, sizeof(buf) - 1, 0, 0);
	raw(SYS_close, fd, 0, 0, 0, 0);
	if (n <= 0)
		return;
	buf[n] = 0;
	const char *arg = buf + strlen(buf) + 1, *end = buf + n;
	while (arg < end && starts_with(arg, "--")) {
		const char *option = arg;
		arg += strlen(arg) + 1;
		for (size_t i = 0; i < sizeof(with_value) / sizeof(*with_value); i++)
			if (arg < end && !strcmp(option, with_value[i])) {
				arg += strlen(arg) + 1;
				break;
			}
	}
	if (arg >= end || (fd = raw_open(arg, O_RDONLY)) < 0)
		return;
	fd_path(fd, self_exe);
	raw(SYS_close, fd, 0, 0, 0, 0);
	if (self_exe[0] != '/')
		self_exe[0] = 0;
	else
		raw(SYS_prctl, PR_SET_NAME, (long)base_name(self_exe), 0, 0, 0);
}
#else
static int is_self_exe(const char *path)
{
	(void)path;
	return 0;
}
#endif

/* ---- planning an exec -------------------------------------------------- */

struct plan {
	const char *file;
	char **argv;
	char **envp;
	char path[MAX_SHEBANGS + 1][PATH_MAX]; /* mapped programs */
	char line[MAX_SHEBANGS][256];          /* "#!" lines */
	char preload[PATH_MAX];                /* a merged GLIBC_LD_PRELOAD */
	char box64_arg0[PATH_MAX];             /* argv[0] for box64 */
};

/* /usr/bin/env -> $PREFIX/glibc/bin/env, else $PREFIX/bin/env, else as is. */
static const char *map_program(const char *path, char *buf)
{
	static const char *const dirs[] = {
		"/usr/bin/", "/bin/", "/usr/local/bin/", "/usr/sbin/", "/sbin/",
	};
	if (is_self_exe(path))
		return self_exe;
	for (size_t i = 0; i < sizeof(dirs) / sizeof(*dirs); i++) {
		if (!starts_with(path, dirs[i]))
			continue;
		const char *name = path + strlen(dirs[i]);
		if (!*name || strchr(name, '/'))
			break;
		if (join(buf, PATH_MAX, GPFX, "/bin/", name) && can_access(buf, X_OK))
			return buf;
		if (join(buf, PATH_MAX, PFX, "/bin/", name) && can_access(buf, X_OK))
			return buf;
		break;
	}
	return path;
}

enum kind {
	KIND_OTHER,  /* Android, static or unknown: the kernel's business */
	KIND_SCRIPT, /* starts with "#!" */
	KIND_TERMUX, /* built for Termux's glibc, starts by itself */
	KIND_LINUX,  /* built for ordinary Linux, needs our loader */
	KIND_MUSL,   /* the same for musl (Alpine) */
	KIND_BOX64,  /* x86 program on an ARM device */
};

/* Look at the start of a program. For scripts, line gets the "#!" line. */
static enum kind inspect(const char *file, char *line, size_t line_size)
{
	union {
		char bytes[256];
		Elf64_Ehdr elf;
	} head;
	enum kind kind = KIND_OTHER;
	int fd = raw_open(file, O_RDONLY);
	if (fd < 0)
		return kind;
	long n = raw(SYS_pread64, fd, (long)&head, sizeof(head) - 1, 0, 0);
	if (n > 2 && head.bytes[0] == '#' && head.bytes[1] == '!') {
		head.bytes[n] = 0;
		char *end = strpbrk(head.bytes, "\r\n");
		if (end)
			*end = 0;
		if (join(line, line_size, head.bytes + 2, "", ""))
			kind = KIND_SCRIPT;
#ifdef __aarch64__
	/* e_machine is at the same place in 32-bit files. */
	} else if (n >= (long)sizeof(Elf32_Ehdr) && !memcmp(head.bytes, ELFMAG, SELFMAG)
		   && (head.elf.e_machine == EM_X86_64 || head.elf.e_machine == EM_386)) {
		if (can_access(BOX64, X_OK))
			kind = KIND_BOX64;
#endif
	} else if (n >= (long)sizeof(Elf64_Ehdr) && !memcmp(head.bytes, ELFMAG, SELFMAG)
		   && head.elf.e_ident[EI_CLASS] == ELFCLASS64
		   && head.elf.e_machine == NATIVE_MACHINE
		   && head.elf.e_phentsize == sizeof(Elf64_Phdr)) {
		for (int i = 0; i < head.elf.e_phnum; i++) {
			Elf64_Phdr ph;
			char interp[256];
			if (raw(SYS_pread64, fd, (long)&ph, sizeof(ph),
				(long)(head.elf.e_phoff + i * sizeof(ph)), 0) != sizeof(ph))
				break;
			if (ph.p_type != PT_INTERP)
				continue;
			if (ph.p_filesz >= sizeof(interp)
			    || raw(SYS_pread64, fd, (long)interp, (long)ph.p_filesz,
				   (long)ph.p_offset, 0) != (long)ph.p_filesz)
				break;
			interp[ph.p_filesz] = 0;
			if (starts_with(base_name(interp), "ld-linux"))
				kind = can_access(interp, X_OK) ? KIND_TERMUX : KIND_LINUX;
			else if (starts_with(base_name(interp), "ld-musl-")
				 && !can_access(interp, X_OK) && can_access(MUSL_LDSO, X_OK))
				kind = KIND_MUSL;
			break;
		}
	}
	raw(SYS_close, fd, 0, 0, 0, 0);
	return kind;
}

static void drop_env(char **envp, const char *name)
{
	size_t len = strlen(name);
	char **out = envp;
	for (; *envp; envp++)
		if (strncmp(*envp, name, len) || (*envp)[len] != '=')
			*out++ = *envp;
	*out = NULL;
}

/* The glibc loader obeys whichever of LD_PRELOAD and GLIBC_LD_PRELOAD comes
 * last, and some shells reorder the environment: keep ours at the end. When
 * the user set an LD_PRELOAD of their own for a glibc program, load both. */
static void order_preload(char **envp, enum kind kind, char *buf, size_t size)
{
	const char *ours = env_get(envp, "GLIBC_LD_PRELOAD");
	const char *user = env_get(envp, "LD_PRELOAD");
	if (!ours)
		return;
	char *entry = (char *)ours - strlen("GLIBC_LD_PRELOAD=");
	if ((kind == KIND_TERMUX || kind == KIND_LINUX) && user && *user
	    && strcmp(user, BIONIC_LIB) && !strcmp(ours, GLIBC_LIB)
	    && join(buf, size, "GLIBC_LD_PRELOAD=" GLIBC_LIB, ":", user))
		entry = buf;
	drop_env(envp, "GLIBC_LD_PRELOAD");
	size_t n = count(envp);
	envp[n] = entry;
	envp[n + 1] = NULL;
}

/* argv_buf needs count(argv) + ARGV_ROOM + 2 slots, envp_buf count(envp) +
 * 2. Everything lives on the caller's stack because the caller may be
 * a vfork() child. */
static void plan_exec(struct plan *p, const char *file, char *const *argv, char *const *envp,
		      char **argv_buf, char **envp_buf)
{
	size_t argc = count(argv), envc = count(envp);
	char **args = argv_buf + ARGV_ROOM;
	char *argv0;

	if (argc)
		memcpy(args, argv, argc * sizeof(*args));
	else
		args[0] = (char *)file, argc = 1;
	args[argc] = NULL;
	if (envc)
		memcpy(envp_buf, envp, envc * sizeof(*envp_buf));
	envp_buf[envc] = NULL;
	argv0 = args[0];

	file = map_program(file, p->path[0]);
	for (int level = 0; can_access(file, X_OK); level++) {
		char *line = level < MAX_SHEBANGS ? p->line[level] : NULL;
		enum kind kind = line ? inspect(file, line, sizeof(p->line[0])) : KIND_OTHER;

		if (kind == KIND_SCRIPT) {
			char *interp = line + strspn(line, " \t");
			char *arg = interp + strcspn(interp, " \t");
			if (*arg)
				*arg++ = 0;
			arg += strspn(arg, " \t");
			for (char *end = arg + strlen(arg); end > arg && strchr(" \t", end[-1]);)
				*--end = 0;
			if (!*interp)
				break;
			*args = (char *)file;
			if (*arg)
				*--args = arg;
			*--args = interp;
			argv0 = interp;
			file = map_program(interp, p->path[level + 1]);
			continue;
		}
		order_preload(envp_buf, kind, p->preload, sizeof(p->preload));
		drop_env(envp_buf, "BOX64_ARG0"); /* meant for one program only */
		if (kind == KIND_BOX64) {
			if (strcmp(argv0, file)
			    && join(p->box64_arg0, sizeof(p->box64_arg0), "BOX64_ARG0=", argv0, "")) {
				envc = count(envp_buf);
				envp_buf[envc] = p->box64_arg0;
				envp_buf[envc + 1] = NULL;
			}
			*args = (char *)file;
			*--args = (char *)BOX64;
			file = BOX64;
		} else if (kind == KIND_LINUX || kind == KIND_MUSL) {
			const char *loader = kind == KIND_MUSL ? MUSL_LDSO : LDSO;
			/* The loader would look up a bare name as a library. */
			if (!strchr(file, '/')) {
				char *dot = p->path[MAX_SHEBANGS];
				if (!join(dot, PATH_MAX, "./", file, ""))
					break;
				file = dot;
			}
			*args = (char *)file;
			*--args = argv0;
			*--args = (char *)"--argv0";
			*--args = (char *)loader;
			file = loader;
		} else if ((starts_with(file, "/system/") && strcmp(file, "/system/bin/sh"))
			   || starts_with(file, "/apex/") || starts_with(file, "/vendor/")) {
			/* Android's own programs do not expect Termux libraries. */
			drop_env(envp_buf, "LD_PRELOAD");
			drop_env(envp_buf, "LD_LIBRARY_PATH");
		}
		break;
	}
	p->file = file;
	p->argv = args;
	p->envp = envp_buf;
}

#define PLAN(p, file, argv, envp)                                                          \
	struct plan p;                                                                     \
	plan_exec(&p, file, argv, envp,                                                    \
		  alloca((count(argv) + ARGV_ROOM + 2) * sizeof(char *)),                  \
		  alloca((count(envp) + 2) * sizeof(char *)))

static int do_exec(const char *file, char *const *argv, char *const *envp)
{
	if (!file) {
		ERRNO = EFAULT;
		return -1;
	}
	PLAN(p, file, argv, envp);
	return (int)ret_errno(raw(SYS_execve, (long)p.file, (long)p.argv, (long)p.envp, 0, 0));
}

/* Next "dir/name" candidate from a PATH value, or NULL at its end. */
static const char *next_candidate(const char **path, const char *name, char *buf)
{
	while (*path) {
		size_t dir = strcspn(*path, ":"), len = strlen(name);
		const char *start = *path;
		*path = start[dir] ? start + dir + 1 : NULL;
		if (dir + len + 3 > PATH_MAX)
			continue;
		if (!dir)
			buf[dir++] = '.';
		else
			memcpy(buf, start, dir);
		buf[dir] = '/';
		memcpy(buf + dir + 1, name, len + 1);
		return buf;
	}
	return NULL;
}

static int exec_or_sh(const char *file, char *const *argv, char *const *envp)
{
	int r = do_exec(file, argv, envp);
	if (ERRNO != ENOEXEC)
		return r;
	/* A script without "#!": POSIX says execvp() runs it with sh. */
	size_t argc = count(argv);
	char **args = alloca((argc + 3) * sizeof(*args));
	args[0] = (char *)"sh";
	args[1] = (char *)file;
	for (size_t i = 1; i < argc; i++)
		args[i + 1] = argv[i];
	args[argc ? argc + 1 : 2] = NULL;
	return do_exec("/bin/sh", args, envp);
}

static int do_execvpe(const char *name, char *const *argv, char *const *envp)
{
	if (!name || !*name) {
		ERRNO = ENOENT;
		return -1;
	}
	if (strchr(name, '/'))
		return exec_or_sh(name, argv, envp);
	const char *path = env_get(environ, "PATH");
	if (!path)
		path = DEFAULT_PATH;
	char buf[PATH_MAX];
	const char *file;
	int denied = 0;
	ERRNO = ENOENT;
	while ((file = next_candidate(&path, name, buf))) {
		exec_or_sh(file, argv, envp);
		if (ERRNO == EACCES)
			denied = 1;
		else if (ERRNO != ENOENT && ERRNO != ENOTDIR && ERRNO != ESTALE
			 && ERRNO != ENODEV && ERRNO != ETIMEDOUT)
			return -1;
	}
	if (denied)
		ERRNO = EACCES;
	return -1;
}

/* ---- exec family ------------------------------------------------------- */

EXPORT int execve(const char *file, char *const argv[], char *const envp[])
{
	return do_exec(file, argv, envp);
}

EXPORT int execv(const char *file, char *const argv[])
{
	return do_exec(file, argv, environ);
}

EXPORT int execvp(const char *name, char *const argv[])
{
	return do_execvpe(name, argv, environ);
}

EXPORT int execvpe(const char *name, char *const argv[], char *const envp[])
{
	return do_execvpe(name, argv, envp);
}

/* Collect the arguments of execl*() into args, leaving ap after the NULL. */
#define COLLECT(args, first, ap)                                                           \
	va_list ap;                                                                        \
	size_t n_##args = 1;                                                               \
	va_start(ap, first);                                                               \
	while (first && va_arg(ap, char *))                                                \
		n_##args++;                                                                \
	va_end(ap);                                                                        \
	char **args = alloca((n_##args + 1) * sizeof(char *));                             \
	args[0] = (char *)first;                                                           \
	va_start(ap, first);                                                               \
	for (size_t i = 1; first && i <= n_##args; i++)                                    \
		args[i] = va_arg(ap, char *)

EXPORT int execl(const char *file, const char *arg, ...)
{
	COLLECT(args, arg, ap);
	va_end(ap);
	return do_exec(file, args, environ);
}

EXPORT int execlp(const char *name, const char *arg, ...)
{
	COLLECT(args, arg, ap);
	va_end(ap);
	return do_execvpe(name, args, environ);
}

EXPORT int execle(const char *file, const char *arg, ...)
{
	COLLECT(args, arg, ap);
	char *const *envp = va_arg(ap, char *const *);
	va_end(ap);
	return do_exec(file, args, envp);
}

EXPORT int fexecve(int fd, char *const argv[], char *const envp[])
{
	char real[PATH_MAX];
	if (fd < 0) {
		ERRNO = EINVAL;
		return -1;
	}
	fd_path(fd, real);
	if (real[0] == '/' && can_access(real, X_OK))
		return do_exec(real, argv, envp);
	return (int)ret_errno(raw(SYS_execveat, fd, (long)"", (long)argv, (long)envp, AT_EMPTY_PATH));
}

/* ---- posix_spawn ------------------------------------------------------- */

typedef int spawn_fn(pid_t *, const char *, const posix_spawn_file_actions_t *,
		     const posix_spawnattr_t *, char *const[], char *const[]);

static int do_spawn(pid_t *pid, const char *file, const posix_spawn_file_actions_t *actions,
		    const posix_spawnattr_t *attr, char *const *argv, char *const *envp)
{
	spawn_fn *next = NEXT(posix_spawn);
	if (!next)
		return ENOSYS;
	PLAN(p, file, argv, envp);
	return next(pid, p.file, actions, attr, p.argv, p.envp);
}

EXPORT int posix_spawn(pid_t *pid, const char *file, const posix_spawn_file_actions_t *actions,
		       const posix_spawnattr_t *attr, char *const argv[], char *const envp[])
{
	return do_spawn(pid, file, actions, attr, argv, envp);
}

EXPORT int posix_spawnp(pid_t *pid, const char *name, const posix_spawn_file_actions_t *actions,
			const posix_spawnattr_t *attr, char *const argv[], char *const envp[])
{
	if (!*name)
		return ENOENT;
	if (strchr(name, '/'))
		return do_spawn(pid, name, actions, attr, argv, envp);
	const char *path = env_get(environ, "PATH");
	if (!path)
		path = DEFAULT_PATH;
	char buf[PATH_MAX];
	const char *file;
	while ((file = next_candidate(&path, name, buf))) {
		int fd = raw_open(file, O_RDONLY | O_DIRECTORY);
		if (fd >= 0)
			raw(SYS_close, fd, 0, 0, 0, 0);
		else if (can_access(file, X_OK))
			return do_spawn(pid, file, actions, attr, argv, envp);
	}
	return ENOENT;
}

/* ---- file access from Linux programs ----------------------------------- */

#ifndef TG_BIONIC

/* /proc/self/exe -> the real program. Files under /etc and /usr that Android
 * does not have (resolv.conf, CA certificates, ...) -> $PREFIX/glibc. */
static const char *map_file(const char *path, char *buf)
{
	if (!path || path[0] != '/')
		return path;
	if (is_self_exe(path))
		return self_exe;
	const char *rest = starts_with(path, "/etc/") ? path : starts_with(path, "/usr/") ? path + 4 : NULL;
	if (rest && !can_access(path, F_OK) && join(buf, PATH_MAX, GPFX, rest, "") && can_access(buf, F_OK))
		return buf;
	return path;
}

static int do_openat(int dir, const char *path, int flags, mode_t mode)
{
	char buf[PATH_MAX];
	if ((flags & (O_ACCMODE | O_CREAT)) == O_RDONLY)
		path = map_file(path, buf);
	return (int)ret_errno(raw(SYS_openat, dir, (long)path, flags, mode, 0));
}

#define OPEN_MODE(flags, mode)                                                             \
	mode_t mode = 0;                                                                   \
	if ((flags) & (O_CREAT | __O_TMPFILE)) {                                           \
		va_list ap;                                                                \
		va_start(ap, flags);                                                       \
		mode = va_arg(ap, mode_t);                                                 \
		va_end(ap);                                                                \
	}

EXPORT int open(const char *path, int flags, ...)
{
	OPEN_MODE(flags, mode)
	return do_openat(AT_FDCWD, path, flags, mode);
}

EXPORT int openat(int dir, const char *path, int flags, ...)
{
	OPEN_MODE(flags, mode)
	return do_openat(dir, path, flags, mode);
}

EXPORT int __open_2(const char *path, int flags)
{
	return do_openat(AT_FDCWD, path, flags, 0);
}

EXPORT int __openat_2(int dir, const char *path, int flags)
{
	return do_openat(dir, path, flags, 0);
}

/* Only 64-bit targets are supported, where the *64 names are the same calls. */
EXPORT int open64(const char *, int, ...) __attribute__((alias("open")));
EXPORT int openat64(int, const char *, int, ...) __attribute__((alias("openat")));
EXPORT int __open64_2(const char *, int) __attribute__((alias("__open_2")));
EXPORT int __openat64_2(int, const char *, int) __attribute__((alias("__openat_2")));

EXPORT FILE *fopen(const char *path, const char *mode)
{
	char buf[PATH_MAX];
	__typeof__(&fopen) next = NEXT(fopen);
	return next(mode[0] == 'r' && !strchr(mode, '+') ? map_file(path, buf) : path, mode);
}

EXPORT FILE *fopen64(const char *, const char *) __attribute__((alias("fopen")));

EXPORT ssize_t readlinkat(int dir, const char *path, char *buf, size_t size)
{
	if (is_self_exe(path)) {
		size_t len = strlen(self_exe);
		if (len > size)
			len = size;
		memcpy(buf, self_exe, len);
		return (ssize_t)len;
	}
	return ret_errno(raw(SYS_readlinkat, dir, (long)path, (long)buf, (long)size, 0));
}

EXPORT ssize_t readlink(const char *path, char *buf, size_t size)
{
	return readlinkat(AT_FDCWD, path, buf, size);
}

EXPORT ssize_t __readlink_chk(const char *path, char *buf, size_t size, size_t buf_size)
{
	return readlinkat(AT_FDCWD, path, buf, size < buf_size ? size : buf_size);
}

EXPORT ssize_t __readlinkat_chk(int dir, const char *path, char *buf, size_t size, size_t buf_size)
{
	return readlinkat(dir, path, buf, size < buf_size ? size : buf_size);
}

EXPORT char *realpath(const char *path, char *resolved)
{
	__typeof__(&realpath) next = NEXT(realpath);
	return next(is_self_exe(path) ? self_exe : path, resolved);
}

EXPORT char *__realpath_chk(const char *path, char *resolved, size_t size)
{
	(void)size;
	return realpath(path, resolved);
}

EXPORT char *canonicalize_file_name(const char *path)
{
	return realpath(path, NULL);
}

/* box64 0.4.4 reads 52 bytes into a 20 byte buffer (FileIsShell) whenever an
 * x86 program starts something that is not x86, and glibc aborts it. Reading
 * nothing instead makes box64 leave the program to execve(), hence to us. */
EXPORT size_t __fread_chk(void *buf, size_t buf_size, size_t size, size_t n, FILE *f)
{
	size_t total;
	if (!__builtin_mul_overflow(size, n, &total) && total <= buf_size)
		return fread(buf, size, n, f);
	if (in_box64)
		return 0;
	return NEXT(__fread_chk)(buf, buf_size, size, n, f);
}

#endif
