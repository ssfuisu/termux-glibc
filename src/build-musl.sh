#!/bin/sh
# Build lib/<arch>/ld-musl-<arch>.so.1: the loader and libc for programs made
# for musl (Alpine). musl reads /etc and /bin directly, which Android does not
# have, so those paths are pointed at Termux.
# Usage: build-musl.sh ARCH...   Needs ARCH-linux-gnu-gcc, make and curl.
set -eu
here=$(cd "$(dirname "$0")" && pwd)

version=1.2.6
sha256=d585fd3b613c66151fc3249e8ed44f77020cb5e6c1e635a616d3f9f82460512a
prefix=/data/data/com.termux/files/usr

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
cd "$tmp"
for url in "https://musl.libc.org/releases/musl-$version.tar.gz" \
	"http://archive.ubuntu.com/ubuntu/pool/universe/m/musl/musl_$version.orig.tar.gz"; do
	curl -fsSL --connect-timeout 10 -m 60 -o musl.tar.gz "$url" && break
done
echo "$sha256  musl.tar.gz" | sha256sum -c --quiet
tar xzf musl.tar.gz
cd "musl-$version"

edit() { # expression, file...: fail when a file has nothing to replace
	expr=$1
	shift
	for f; do
		cp "$f" "$f.orig"
		sed -i "$expr" "$f"
		! cmp -s "$f" "$f.orig" || { echo "build-musl: nothing changed in $f" >&2; exit 1; }
	done
}
edit "s|\"/etc/|\"$prefix/glibc/etc/|" src/network/getnameinfo.c src/network/lookup_serv.c \
	src/network/lookup_name.c src/network/resolvconf.c
edit "s|\"/bin/sh\"|\"$prefix/glibc/bin/sh\"|" src/process/system.c src/misc/wordexp.c src/stdio/popen.c
edit "s|\"/lib:/usr/local/lib:/usr/lib\"|\"$prefix/libexec/tg/musl\"|" ldso/dynlink.c
# LD_PRELOAD belongs to Android programs in tg mode, see bin/tg.
edit 's|getenv("LD_PRELOAD")|getenv("GLIBC_LD_PRELOAD")|' ldso/dynlink.c

build() {
	mkdir "build-$1"
	cd "build-$1"
	../configure --target="$1" CC="$1-linux-gnu-gcc" CROSS_COMPILE="$1-linux-gnu-" \
		CFLAGS="-w -ffile-prefix-map=$tmp=." \
		LDFLAGS="-Wl,-z,max-page-size=16384 -Wl,--build-id=none -s"
	make -j"$(nproc)" lib/libc.so
	mkdir -p "$here/../lib/$1"
	cp lib/libc.so "$here/../lib/$1/ld-musl-$1.so.1"
}
for arch; do
	(build "$arch") >"$arch.log" 2>&1 || { cat "$arch.log" >&2; exit 1; }
done
cp COPYRIGHT "$here/../lib/COPYRIGHT.musl"
