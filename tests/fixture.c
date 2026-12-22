/* An ordinary Linux program: reports how it was started and starts others. */
#define _GNU_SOURCE
#include <fcntl.h>
#include <gnu/libc-version.h>
#include <limits.h>
#include <spawn.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/wait.h>
#include <unistd.h>

extern char **environ;

int main(int argc, char **argv)
{
	const char *mode = argc > 1 ? argv[1] : "";
	if (!strcmp(mode, "exe")) {
		char link[PATH_MAX] = "", real[PATH_MAX] = "", magic[4] = "";
		ssize_t n = readlink("/proc/self/exe", link, sizeof(link) - 1);
		link[n > 0 ? n : 0] = 0;
		int fd = open("/proc/self/exe", O_RDONLY);
		int ok = read(fd, magic, 4) == 4 && !memcmp(magic, "\177ELF", 4);
		off_t size = lseek(fd, 0, SEEK_END);
		FILE *f = fopen(argv[0], "r");
		fseek(f, 0, SEEK_END);
		printf("%s %d %d\n", link, realpath("/proc/self/exe", real) && !strcmp(link, real),
		       ok && size == ftell(f));
	} else if (!strcmp(mode, "resolv")) {
		puts(fopen("/etc/resolv.conf", "r") ? "yes" : "no");
	} else if (!strcmp(mode, "system")) {
		return system(argv[2]) != 0;
	} else if (!strcmp(mode, "reexec")) {
		execl("/proc/self/exe", "again", "args", "x y", (char *)NULL);
		perror("reexec");
	} else if (!strcmp(mode, "execvp")) {
		execvp(argv[2], argv + 2);
		perror("execvp");
	} else if (!strcmp(mode, "spawn")) {
		pid_t pid;
		int status, err = posix_spawnp(&pid, argv[2], NULL, NULL, argv + 2, environ);
		if (err)
			return printf("spawn: %s\n", strerror(err)), 1;
		waitpid(pid, &status, 0);
		return WEXITSTATUS(status);
	} else {
		printf("%s", argv[0]);
		for (int i = 1; i < argc; i++)
			printf("|%s", argv[i]);
		puts(*gnu_get_libc_version() ? "" : "?");
	}
	return 0;
}
