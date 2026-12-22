#!/bin/sh
# End-to-end test in the official Termux image. Needs docker and a gcc for the
# architecture; aarch64 on an x86_64 machine also needs qemu-user binfmt.
# Usage: tests/run.sh [x86_64|aarch64]
set -eu
cd "$(dirname "$0")/.."
arch=${1:-x86_64}
files=/data/data/com.termux/files
name=tg-test-$arch

work=$(mktemp -d)
trap 'docker rm -f "$name" >/dev/null 2>&1; rm -rf "$work"' EXIT
mkdir "$work/t"
"$arch-linux-gnu-gcc" -o "$work/t/fixture" tests/fixture.c
"$arch-linux-gnu-gcc" -static -o "$work/t/fixture-static" tests/fixture.c
"$arch-linux-gnu-gcc" -shared -fPIC -o "$work/t/preload.so" tests/preload.c
cp tests/in-termux.sh "$work/t/"
cp -r bin share lib install.sh "$work/"

case $arch in aarch64) platform=linux/arm64 ;; *) platform=linux/amd64 ;; esac
docker run -d --name "$name" --platform "$platform" "termux/termux-docker:$arch" sleep 3600 >/dev/null
docker cp "$work" "$name:$files/home/tg-src"
docker exec "$name" "$files/usr/bin/chown" -R system:system "$files/home/tg-src"
docker exec -u system "$name" "$files/usr/bin/bash" -lc \
	'apt-get update >/dev/null && bash ~/tg-src/install.sh && bash ~/tg-src/t/in-termux.sh ~/tg-src/t'
