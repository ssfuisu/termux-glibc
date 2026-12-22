# shellcheck shell=bash
# tg --why [-q] PROGRAM: explain why a program does not start.
# -q prints only problems (used after a command failed with 126 or 127).

# "library package" lines for every library in the Termux glibc repository.
library_index() {
	local index=$PFX/var/cache/tg/libraries url tmp
	if [ -z "$(find "$index" -mtime -7 2>/dev/null)" ]; then
		url=$(awk '$1 == "deb" && /termux-glibc/ { print $2; exit }' "$PFX"/etc/apt/sources.list.d/* 2>/dev/null)
		url=${url:-https://packages-cf.termux.dev/apt/termux-glibc}
		mkdir -p "${index%/*}"
		tmp=$(mktemp "$index.XXXXXX") || return
		if curl -fsSL -m 30 "${url%/}/dists/glibc/Contents-$ARCH.gz" \
			| gzip -dc 2>/dev/null \
			| sed -nE 's|^.*/usr/glibc/lib/([^/ ]+\.so[^/ ]*) +(.*/)?([^/ ]+)$|\1 \3|p' >"$tmp" && [ -s "$tmp" ]; then
			mv -f "$tmp" "$index"
		else
			rm -f "$tmp"
		fi
	fi
	[ -r "$index" ] && cat "$index"
}

tg_why() {
	local quiet=0 name file problems=0
	if [ "${1-}" = -q ]; then
		quiet=1
		shift
	fi
	name=${1-}
	[ -n "$name" ] || die "kullanım: tg --why PROGRAM"

	info() { ((quiet)) || printf '%s\n' "$*"; }
	problem() {
		problems=1
		printf '\033[0;33mtg:\033[0m %s\n' "$*"
	}
	finish() {
		((problems)) || info "Bir sorun görünmüyor."
		return $problems
	}

	if [[ $name == */* ]]; then file=$name; else file=$(type -P -- "$name"); fi
	if [ -z "$file" ] || [ ! -e "$file" ]; then
		((quiet)) && return 1
		die "'$name' bulunamadı"
	fi
	if [ -d "$file" ]; then
		problem "$file bir klasör, program değil."
		finish
		return
	fi
	info "$(readlink -f -- "$file")"

	case $(readlink -f -- "$file") in
		/sdcard/* | /storage/* | /mnt/*)
			problem "Android bu klasörden program çalıştırmaz. Önce kopyala: cp '$file' ~/" ;;
		*) [ -x "$file" ] || problem "Çalıştırma izni yok: chmod +x '$file'" ;;
	esac

	local magic
	magic=$(head -c 4 -- "$file" | od -An -tx1 | tr -d ' \n')
	case $magic in
		7f454c46) why_elf "$file" ;;
		2321*) why_script "$file" ;;
		'') problem "Dosya boş; indirme yarım kalmış olabilir." ;;
		4d5a*) problem "Bu bir Windows programı (.exe). Linux $ARCH sürümünü indir." ;;
		cffaedfe | cafebabe) problem "Bu bir macOS programı. Linux $ARCH sürümünü indir." ;;
		1f8b* | 504b0304 | fd377a58 | 28b52ffd | 425a68*)
			problem "Bu bir arşiv, program değil. Önce aç (tar xf, unzip ...)." ;;
		*)
			if head -c 512 -- "$file" | tr -d '\0' | grep -qiE '<!doctype|<html'; then
				problem "Bu bir web sayfası, program değil. İndirme adresi yanlış."
			else
				info "Tür: düz dosya"
			fi
			;;
	esac
	finish
}

why_script() {
	local line interp
	line=$(head -n 1 -- "$1" | tr -d '\r')
	read -r interp _ <<<"${line#??}"
	info "Tür: script ($interp)"
	case $interp in
		/bin/* | /usr/bin/* | /usr/local/bin/* | /sbin/* | /usr/sbin/*)
			if [[ $interp == */env ]]; then
				read -r _ interp _ <<<"${line#??}"
				[[ $interp != -* && -n $interp ]] || return
			fi
			interp=${interp##*/}
			type -P -- "$interp" >/dev/null || problem "Bu script '$interp' istiyor, kurulu değil: pkg install $interp"
			;;
		*) [ -x "$interp" ] || problem "Scriptin yorumlayıcısı yok: $interp" ;;
	esac
}

why_elf() {
	local file=$1 elf machine interp native output missing found library package packages=()
	elf=$(LC_ALL=C "$GPFX/bin/readelf" -hlW -- "$file" 2>/dev/null)
	machine=$(sed -n 's/^ *Machine: *//p' <<<"$elf")
	interp=$(sed -n 's/^.*program interpreter: \(.*\)\]$/\1/p' <<<"$elf")
	case $ARCH in aarch64) native=AArch64 ;; *) native='Advanced Micro Devices X86-64' ;; esac

	if [ "$machine" != "$native" ]; then
		info "Tür: $machine programı"
		case $ARCH:$machine in
			aarch64:*X86-64 | aarch64:*80386)
				[ -x "$GPFX/bin/box64" ] || problem "Bu bir x86 (PC) programı. Çalıştırmak için: pkg install box64-glibc"
				;;
			*) problem "Bu program başka bir işlemci için ($machine). Linux $ARCH sürümünü indir." ;;
		esac
		return
	fi

	case ${interp##*/} in
		'')
			info "Tür: statik program (DNS sorunu yaşarsa veya başka program başlatamazsa: tg -p)"
			return
			;;
		linker64 | linker)
			info "Tür: Android (bionic) programı"
			return
			;;
		ld-musl-*)
			info "Tür: Linux programı (musl)"
			output=$("$TG_LIB/ld-musl-$ARCH.so.1" --list "$file" 2>&1)
			missing=$(sed -n 's/^Error loading shared library \([^:]*\):.*/\1/p' <<<"$output" | sort -u)
			for library in $missing; do
				problem "$library eksik: tg --musl-lib $library"
			done
			return
			;;
		ld-linux*) info "Tür: Linux programı (glibc)" ;;
		*)
			problem "Bilinmeyen yükleyici: $interp"
			return
			;;
	esac

	# What ldd does; "ld.so --list" stops at the first missing library.
	output=$(LD_TRACE_LOADED_OBJECTS=1 LD_WARN=yes "$GPFX/bin/ld.so" "$file" 2>&1)
	while read -r library; do
		found=$(sed -n "s/.*version \`\(.*\)' not found.*/\1/p" <<<"$library")
		problem "Program daha yeni bir kütüphane istiyor (${found:-?}): pkg upgrade"
		break
	done < <(grep "version \`.*' not found" <<<"$output")

	missing=$(sed -n 's/^[[:space:]]*\([^ ]*\) => not found.*/\1/p' <<<"$output" | sort -u)
	[ -n "$missing" ] || return
	local index
	index=$(library_index)
	for library in $missing; do
		package=$(awk -v l="$library" '$1 == l { print $2; exit }' <<<"$index")
		if [ -n "$package" ]; then
			problem "$library eksik ($package)"
			[[ " ${packages[*]} " == *" $package "* ]] || packages+=("$package")
		else
			problem "$library eksik ve depoda yok. Programla geldiyse: LD_LIBRARY_PATH=KLASÖR $file"
		fi
	done
	[ ${#packages[@]} = 0 ] || problem "Kurmak için: pkg install ${packages[*]}"
}
