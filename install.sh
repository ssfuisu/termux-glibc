#!/data/data/com.termux/files/usr/bin/bash
# termux-glibc kurucusu:
#   curl -fsSL https://raw.githubusercontent.com/ssfuisu/termux-glibc/main/install.sh | bash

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

	# Run from a checkout: use its files. Otherwise download them.
	if [ -n "${BASH_SOURCE[0]-}" ] && [ -f "$(dirname "${BASH_SOURCE[0]}")/share/tgrc" ]; then
		src=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
	fi
	tmp=$(mktemp -d)
	trap 'rm -rf "$tmp"' EXIT
	say "tg dosyaları alınıyor"
	for f in bin/tg share/tgrc lib/SHA256SUMS "lib/$arch/libtg-glibc.so" "lib/$arch/libtg-bionic.so"; do
		mkdir -p "$tmp/$(dirname "$f")"
		if [ -n "$src" ]; then
			cp "$src/$f" "$tmp/$f"
		else
			curl -fsSL --retry 3 -o "$tmp/$f" "https://raw.githubusercontent.com/$repo/$ref/$f" \
				|| die "indirilemedi: $f"
		fi
	done
	(cd "$tmp/lib" && grep "/$arch/" SHA256SUMS | sha256sum -c --quiet) || die "dosya doğrulaması başarısız"

	# Rename into place: running programs may have the old files mapped.
	mkdir -p "$dest"
	put() {
		install -m "$1" "$2" "$3.new"
		mv -f "$3.new" "$3"
	}
	put 600 "$tmp/lib/$arch/libtg-glibc.so" "$dest/libtg-glibc.so"
	put 600 "$tmp/lib/$arch/libtg-bionic.so" "$dest/libtg-bionic.so"
	put 600 "$tmp/share/tgrc" "$dest/tgrc"
	put 700 "$tmp/bin/tg" "$pfx/bin/tg"

	say "Kontrol ediliyor"
	"$pfx/bin/tg" --doctor || die "kurulum tamamlandı ama kontrol başarısız oldu"
	say "Hazır! glibc moduna girmek için: tg   (çıkmak için: exit)"
}

install_packages() {
	local want=(
		glibc-runner bash-glibc coreutils-glibc util-linux-glibc findutils-glibc grep-glibc
		sed-glibc tar-glibc which-glibc less-glibc curl-glibc ca-certificates-glibc
		gcc-libs-glibc zlib-glibc openssl-glibc
	)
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
