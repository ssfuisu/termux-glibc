# shellcheck shell=bash
# tg get: install Linux programs from GitHub releases (or any URL).
# Files go to $PREFIX/opt/tg/NAME, links to $PREFIX/opt/tg/bin (on PATH in tg mode).
OPT=$PFX/opt/tg

tg_get() {
	case ${1-} in
		'') get_list ;;
		-r | --remove)
			[ -n "${2-}" ] || die "kullanım: tg get -r AD"
			get_remove "$2"
			;;
		-*) die "bilinmeyen seçenek: $1" ;;
		*) get_install "$1" ;;
	esac
}

get_list() {
	local dir link
	for dir in "$OPT"/*/; do
		dir=${dir%/}
		[ -f "$dir/.tg-source" ] || continue
		printf '%-20s %s\n' "${dir##*/}" "$(cat "$dir/.tg-source")"
		for link in "$OPT"/bin/*; do
			[[ $(readlink "$link") != "$dir"/* ]] || printf '    %s\n' "${link##*/}"
		done
	done
}

get_unlink() { # directory
	local link
	for link in "$OPT"/bin/*; do
		[[ $(readlink "$link") != "$1"/* ]] || rm -f "$link"
	done
}

get_remove() {
	[[ $1 != */* && $1 != .* && -f $OPT/$1/.tg-source ]] || die "'$1' tg get ile kurulmamış"
	get_unlink "$OPT/$1"
	rm -rf "${OPT:?}/$1"
	echo "tg: $1 silindi"
}

# "URL digest" lines from GitHub's release JSON, one field per line there.
get_assets() {
	awk -F'"' '
		$2 == "digest" { digest = $4 }
		$2 == "browser_download_url" { print $4, digest; digest = "" }'
}

# Pick the asset for this machine from get_assets output.
get_pick() { # architecture pattern
	grep -iE 'linux|\.appimage' | grep -iE "(^|[^a-z0-9])($1)([^a-z0-9]|\$)" \
		| grep -viE '\.(sha[0-9]*(sum)?|md5|asc|sig|sigstore|minisig|pem|crt|json|jsonl|txt|sbom|spdx|deb|rpm|apk|pkg|zsync|appimage)( |$)|android|darwin|windows' \
		| awk '{
			name = tolower($1); sub(/.*\//, "", name)
			score = 0
			if (name ~ /gnu|glibc/) score += 2
			if (name ~ /musl/) score -= 1
			if (name ~ /\.(tar\.[a-z0-9]+|tgz|txz|tbz2?)$/) score += 1
			if (name ~ /debug|symbols|dbg|source|src/) score -= 5
			print score, length(name), $0
		}' | sort -k1,1nr -k2,2n | head -n 1 | cut -d' ' -f3-
}

get_install() {
	local spec=$1 name url='' digest='' tag='' json assets api own
	case $ARCH in aarch64) own='aarch64|arm64|armv8' ;; *) own='x86[_-]64|amd64|x64' ;; esac

	if [[ $spec =~ ^https?://github\.com/([^/]+/[^/]+)/?$ ]]; then
		spec=${BASH_REMATCH[1]%.git}
	fi
	if [[ $spec =~ ^(https?|file):// ]]; then
		url=$spec
		name=${url##*/}
		name=${name%%[?#]*}
		name=$(sed -E 's/\.(tar\.[a-z0-9]+|tgz|txz|zip|gz|xz)$//; s/[-_.]?(v?[0-9]+\.[0-9]|linux|aarch64|arm64|x86_64|amd64).*$//' <<<"$name")
	elif [[ $spec =~ ^([A-Za-z0-9_.-]+)/([A-Za-z0-9_.-]+)(@([A-Za-z0-9_./+-]+))?$ ]]; then
		name=${BASH_REMATCH[2]}
		tag=${BASH_REMATCH[4]}
		api=${TG_GITHUB_API:-https://api.github.com}/repos/${BASH_REMATCH[1]}/$name/releases/${tag:+tags/}${tag:-latest}
		json=$(curl -fsSL "$api") || die "$spec için yayın (release) bulunamadı"
		assets=$(get_assets <<<"$json")
		tag=$(awk -F'"' '$2 == "tag_name" { print $4; exit }' <<<"$json")
		read -r url digest < <(get_pick "$own" <<<"$assets")
		if [ -z "$url" ] && [ "$ARCH" = aarch64 ]; then
			read -r url digest < <(get_pick 'x86[_-]64|amd64|x64' <<<"$assets")
			[ -z "$url" ] || echo "tg: arm64 sürümü yok, x86_64 sürümü box64 ile çalışacak"
		fi
		[ -n "$url" ] || die "$spec: bu cihaza uygun Linux dosyası yok"
	else
		die "kullanım: tg get SAHİP/PROJE[@SÜRÜM] veya tg get https://..."
	fi
	[[ $name =~ ^[A-Za-z0-9_][A-Za-z0-9_.+-]*$ && $name != bin ]] || die "adresten program adı çıkarılamadı"
	[ ! -e "$OPT/$name" ] || [ -f "$OPT/$name/.tg-source" ] || die "$OPT/$name zaten var"

	mkdir -p "$OPT/bin"
	local tmp file
	tmp=$(mktemp -d "$OPT/.new.XXXXXX")
	# shellcheck disable=SC2064
	trap "rm -rf '$tmp'" EXIT
	file=${url##*/}
	file=${file%%[?#]*}
	echo "tg: indiriliyor: $file"
	curl -fL --retry 3 --progress-bar -o "$tmp/$file" "$url" || die "indirilemedi: $url"
	if [[ $digest == sha256:* ]]; then
		echo "${digest#sha256:}  $tmp/$file" | sha256sum -c --quiet || die "dosya doğrulaması başarısız"
	fi
	get_unpack "$tmp" "$file" "$name"

	local programs=()
	mapfile -t programs < <(get_programs "$tmp")
	[ ${#programs[@]} -gt 0 ] || die "arşivin içinde çalıştırılabilir program yok"
	echo "$spec${tag:+ ($tag)}" >"$tmp/.tg-source"

	# A single program called e.g. tool-linux-arm64 gets the project's name.
	local link program base
	if [ -d "$OPT/$name" ]; then
		get_unlink "$OPT/$name"
		rm -rf "${OPT:?}/$name"
	fi
	chmod 700 "$tmp"
	mv "$tmp" "$OPT/$name"
	for program in "${programs[@]}"; do
		base=${program##*/}
		link=$base
		if [ ${#programs[@]} = 1 ] && [[ $base =~ (linux|aarch64|arm64|x86_64|amd64) ]]; then
			link=$name
		fi
		if [ -e "$OPT/bin/$link" ] || [ -L "$OPT/bin/$link" ]; then
			echo "tg: $link atlandı, başka bir projeden kurulu" >&2
			continue
		fi
		chmod u+x "$OPT/$name/$program"
		ln -s "$OPT/$name/$program" "$OPT/bin/$link"
		echo "tg: hazır: $link"
	done
}

get_unpack() { # directory, file, name for a bare program
	local dir=$1 file=$2
	case $file in
		*.tar.* | *.tgz | *.txz | *.tbz | *.tbz2) tar -xf "$dir/$file" -C "$dir" --no-same-owner || die "arşiv açılamadı" ;;
		*.zip)
			command -v unzip >/dev/null || die "unzip kurulu değil: pkg install unzip"
			unzip -q "$dir/$file" -d "$dir" || die "arşiv açılamadı"
			;;
		*.gz | *.xz | *.bz2 | *.zst)
			case $file in *.gz) gzip -dc "$dir/$file" ;; *.xz) xz -dc "$dir/$file" ;; *.bz2) bzip2 -dc "$dir/$file" ;; *) zstd -dc "$dir/$file" ;; esac \
				>"$dir/$3" || die "dosya açılamadı"
			;;
		*) return ;;
	esac
	rm -f "${dir:?}/$file"
}

# Programs below a directory: ELF programs, and scripts in bin/ folders.
get_programs() {
	local path magic
	cd "$1" || return
	find . -type f ! -name '*.so' ! -name '*.so.*' ! -name '*.o' ! -name '*.a' ! -name '*.node' -printf '%P\n' | sort \
		| while IFS= read -r path; do
			magic=$(head -c 4 -- "$path" | od -An -tx1 | tr -d ' \n')
			case $magic in
				7f454c46) [ -x "$path" ] || [[ $path != */* ]] || continue ;;
				2321*) [ -x "$path" ] && [[ /$path == */bin/* ]] || continue ;;
				*) continue ;;
			esac
			printf '%s\n' "$path"
		done
}
