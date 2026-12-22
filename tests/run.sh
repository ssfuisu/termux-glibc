#!/bin/sh
# End-to-end test in the official Termux image: tests/run.sh [x86_64|aarch64]
# Needs docker, curl, gcc for both architectures (gcc-aarch64-linux-gnu,
# gcc-x86-64-linux-gnu) and, to test the other architecture, qemu-user binfmt.
# IMAGE and DOCKER_ARGS replace the image and add "docker run" options.
set -eu
cd "$(dirname "$0")/.."
arch=${1:-x86_64}
files=/data/data/com.termux/files
name=tg-test-$arch
case $arch in
	aarch64) platform=linux/arm64 other=x86_64 ;;
	*) platform=linux/amd64 other=aarch64 ;;
esac

work=$(mktemp -d)
trap 'docker rm -f "$name" >/dev/null 2>&1; rm -rf "$work"' EXIT
mkdir "$work/t"
tests/build.sh "$arch" "$other" "$work/t"
cp -r bin libexec lib install.sh tests "$work/"

# shellcheck disable=SC2086
docker run -d --name "$name" --platform "$platform" ${DOCKER_ARGS-} \
	"${IMAGE:-termux/termux-docker:$arch}" sleep 3600 >/dev/null
docker cp -q "$work" "$name:$files/home/tg-src"
docker exec "$name" "$files/usr/bin/chown" -R system:system "$files/home/tg-src"
docker exec -u system "$name" "$files/usr/bin/bash" -lc '
	set -e
	export DEBIAN_FRONTEND=noninteractive
	{ apt-get update && apt-get install -y tmux zsh fish; } >/dev/null
	bash ~/tg-src/install.sh
	bash ~/tg-src/tests/in-termux.sh ~/tg-src/t'
