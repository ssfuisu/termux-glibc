# shellcheck shell=bash
# tg --pkg pkg|apt|apt-get|dpkg ARG...
#
# The package manager must not run on the glibc it may be replacing, so it
# runs in the plain Termux environment. "install" prefers NAME-glibc packages.
tg_pkg() {
	local tool=$1 installing=0 arg args=()
	shift
	leave_glibc
	[ "$tool" != dpkg ] || exec dpkg "$@"
	for arg; do
		if [[ $arg == -* ]]; then
			:
		elif ((!installing)); then
			case $arg in
				i | in | ins | inst | insta | instal | install | add | reinstall) installing=1 ;;
				*) exec "$tool" "$@" ;;
			esac
		elif [[ $arg =~ ^[a-z0-9][a-z0-9+.-]*$ && $arg != *-glibc ]] \
			&& apt-cache show "$arg-glibc" &>/dev/null; then
			echo "tg: $arg -> $arg-glibc (Termux sürümü için: tg -n $tool install $arg)" >&2
			arg=$arg-glibc
		fi
		args+=("$arg")
	done
	exec "$tool" "${args[@]}"
}
