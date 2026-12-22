#!/bin/sh
# Rebuild lib/<arch>/ on a Linux machine: build.sh [--musl] [ARCH...]
# --musl also rebuilds the musl loader, which rarely changes.
# Needs gcc for each architecture (gcc-aarch64-linux-gnu, ...).
set -eu
cd "$(dirname "$0")"

musl=no
if [ "${1-}" = --musl ]; then
	musl=yes
	shift
fi
[ $# -gt 0 ] || set -- aarch64 x86_64
[ $musl = no ] || ./build-musl.sh "$@"

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

for arch; do
	cc=$arch-linux-gnu-gcc
	out=../lib/$arch
	mkdir -p "$out"
	# No system library is linked in: symbols stay unversioned, so any glibc
	# (or bionic) release can load the result. 16K pages: Android 15+ devices.
	flags="-std=gnu11 -O2 -Wall -Wextra -Wno-nonnull-compare -fPIC -shared -nostdlib -fvisibility=hidden
		-fno-stack-protector -fno-builtin -U_FORTIFY_SOURCE -ffile-prefix-map=$PWD=. -s
		-Wl,-z,max-page-size=16384 -Wl,-z,now -Wl,--hash-style=both -Wl,--build-id=none"

	# Android wants its libraries named; empty stand-ins are enough to link.
	for lib in c dl; do
		echo | $cc -x c - -shared -nostdlib -Wl,-soname,lib$lib.so -o "$tmp/lib$lib.so"
	done
	# shellcheck disable=SC2086
	$cc $flags tgexec.c -Wl,-soname,libtg-glibc.so -o "$out/libtg-glibc.so"
	# shellcheck disable=SC2086
	$cc $flags -DTG_BIONIC tgexec.c -Wl,-soname,libtg-bionic.so -Wl,--no-as-needed \
		"$tmp/libc.so" "$tmp/libdl.so" -o "$out/libtg-bionic.so"
done

cd ../lib
sha256sum ./*/*.so* | tee SHA256SUMS
