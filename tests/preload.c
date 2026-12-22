#include <unistd.h>

__attribute__((constructor)) static void hello(void)
{
	(void)!write(1, "preloaded\n", 10);
}
