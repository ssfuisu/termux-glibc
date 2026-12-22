#!/bin/sh
# Build the test programs: build.sh ARCH OTHER_ARCH DIR
set -eu
cd "$(dirname "$0")"
cc=$1-linux-gnu-gcc other=$2-linux-gnu-gcc out=$3

$cc -o "$out/fixture" fixture.c
$cc -static -o "$out/fixture-static" fixture.c 2>/dev/null
$cc -shared -fPIC -o "$out/preload.so" preload.c
# A program that needs a library Termux has in a package.
echo | $cc -x c - -shared -Wl,-soname,libX11.so.6 -o "$out/libX11.so.6"
$cc -o "$out/needs-x11" fixture.c -Wl,--no-as-needed "$out/libX11.so.6"
rm "$out/libX11.so.6"
$other -o "$out/other-arch" fixture.c
if [ "$2" = x86_64 ]; then
	cp "$out/other-arch" "$out/x86-fixture"
	$other -static -o "$out/x86-static" fixture.c 2>/dev/null
fi

# Real musl programs from Alpine: busybox (C) and re2c (C++).
repo=https://dl-cdn.alpinelinux.org/alpine/latest-stable/main/$1
mkdir -p "$out/musl"
curl -fsSL --retry 3 "$repo/APKINDEX.tar.gz" | tar -xzO APKINDEX >"$out/APKINDEX" 2>/dev/null
for program in busybox:bin/busybox re2c:usr/bin/re2c; do
	version=$(awk -v name="P:${program%%:*}" 'BEGIN { RS = ""; FS = "\n" } {
		for (i = 1; i <= NF; i++) if ($i == name) found = 1
		for (i = 1; found && i <= NF; i++) if ($i ~ /^V:/) { print substr($i, 3); exit }
	}' "$out/APKINDEX")
	curl -fsSL --retry 3 "$repo/${program%%:*}-$version.apk" \
		| tar -xzO "${program#*:}" >"$out/musl/${program%%:*}" 2>/dev/null
	chmod 755 "$out/musl/${program%%:*}"
done
rm "$out/APKINDEX"
