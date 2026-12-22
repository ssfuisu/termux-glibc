#!/data/data/com.termux/files/usr/bin/bash
# termux-glibc kurucusu:
#   curl -fsSL https://raw.githubusercontent.com/ssfuisu/termux-glibc/main/install.sh | bash

TG_VERSION=1.1.0

# Everything is in main() so a download that is cut short runs nothing.
main() {
	set -euo pipefail

	local repo=ssfuisu/termux-glibc ref=${TG_REF:-main}
	local pfx=/data/data/com.termux/files/usr
	local dest=$pfx/libexec/tg arch src='' f

	say() { printf '\033[0;32m==>\033[0m %s\n' "$*"; }
	die() {
		printf '\033[0;31mHata:\033[0m %s\n' "$*" >&2
		exit 1
	}

	[ "${PREFIX-}" = "$pfx" ] && [ -x "$pfx/bin/apt" ] || die "bu araç sadece Termux içinde çalışır"
	[ "$(id -u)" != 0 ] || die "root ile değil, normal Termux kullanıcısıyla çalıştır"
	[ "${TG_MODE-}" != 1 ] || die "önce exit ile glibc modundan çık"
	case "${TERMUX_APK_RELEASE-} ${TERMUX_VERSION-}" in
		*GOOGLE_PLAY* | *googleplay*)
			die "Google Play sürümü glibc çalıştıramaz; Termux'u F-Droid veya GitHub'dan kur" ;;
	esac
	arch=$(dpkg --print-architecture)
	case $arch in
		aarch64 | x86_64) ;;
		*) die "desteklenmeyen mimari: $arch (aarch64 veya x86_64 gerekli)" ;;
	esac
	if [ -e "$pfx/bin/tg" ] && ! grep -q termux-glibc "$pfx/bin/tg"; then
		die "$pfx/bin/tg başka bir programa ait, üzerine yazmıyorum"
	fi

	install_packages

	# Run from a checkout: use its files. Otherwise download the release.
	tmp=$(mktemp -d)
	trap 'rm -rf "$tmp"' EXIT
	if [ -n "${BASH_SOURCE[0]-}" ] && [ -f "$(dirname "${BASH_SOURCE[0]}")/libexec/tgrc" ]; then
		src=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
	else
		say "tg $TG_VERSION indiriliyor ($ref)"
		curl -fsSL --retry 3 -o "$tmp/tg.tar.gz" "https://codeload.github.com/$repo/tar.gz/$ref" \
			|| die "indirilemedi: $ref"
		mkdir "$tmp/src"
		tar -xzf "$tmp/tg.tar.gz" -C "$tmp/src" --strip-components=1 || die "arşiv açılamadı"
		src=$tmp/src
	fi
	(cd "$src/lib" && grep "/$arch/" SHA256SUMS | sha256sum -c --quiet) || die "dosya doğrulaması başarısız"

	# Rename into place: running programs may have the old files mapped.
	mkdir -p "$dest/bin" "$dest/zsh" "$dest/musl"
	put() { # mode, source, destination
		install -m "$1" "$2" "$3.new"
		mv -f "$3.new" "$3"
	}
	for f in tgrc tg.fish zsh/.zshenv zsh/.zshrc pkg.sh why.sh get.sh musl_lib.sh; do
		put 600 "$src/libexec/$f" "$dest/$f"
	done
	put 700 "$src/libexec/shell" "$dest/shell"
	for f in pkg apt apt-get dpkg; do
		put 700 "$src/libexec/bin/pkg" "$dest/bin/$f"
	done
	put 600 "$src/lib/$arch/libtg-glibc.so" "$dest/libtg-glibc.so"
	put 600 "$src/lib/$arch/libtg-bionic.so" "$dest/libtg-bionic.so"
	put 700 "$src/lib/$arch/ld-musl-$arch.so.1" "$dest/ld-musl-$arch.so.1"
	put 700 "$src/bin/tg" "$pfx/bin/tg"

	say "Kontrol ediliyor"
	"$pfx/bin/tg" --doctor || die "kurulum tamamlandı ama kontrol başarısız oldu"
	say "Hazır! glibc moduna girmek için: tg   (çıkmak için: exit)"
}

install_packages() {
	local want=(
		glibc-runner bash-glibc coreutils-glibc util-linux-glibc findutils-glibc grep-glibc
		sed-glibc tar-glibc which-glibc less-glibc curl-glibc ca-certificates-glibc
		gcc-libs-glibc zlib-glibc openssl-glibc proot unzip
	)
	[ "$arch" != aarch64 ] || want+=(box64-glibc)
	local missing=() p
	export DEBIAN_FRONTEND=noninteractive
	installed() { [ "$(dpkg-query -W -f '${db:Status-Status}' "$1" 2>/dev/null)" = installed ]; }

	for p in "${want[@]}"; do
		installed "$p" || missing+=("$p")
	done
	if [ ${#missing[@]} = 0 ]; then
		say "Gerekli paketler zaten kurulu"
		return
	fi
	if ! installed glibc-repo; then
		say "glibc deposu ekleniyor"
		pkg install -y glibc-repo </dev/null || die "glibc-repo kurulamadı"
	fi
	say "Paketler kuruluyor: ${missing[*]}"
	apt-get update </dev/null || die "paket listesi güncellenemedi"
	apt-get install -y -o Dpkg::Options::=--force-confold "${missing[@]}" </dev/null \
		|| die "paketler kurulamadı; 'pkg upgrade' yapıp tekrar dene"
}

main "$@"
