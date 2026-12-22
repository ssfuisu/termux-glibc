# shellcheck shell=bash
# tg --musl-lib PACKAGE|LIBRARY...: add Alpine libraries for musl programs.
tg_musl_lib() {
	[ $# -gt 0 ] || die "kullanım: tg --musl-lib AD  (ör. libstdc++.so.6)"
	local mirror=${TG_ALPINE_MIRROR:-https://dl-cdn.alpinelinux.org/alpine/latest-stable}
	local tmp repo want record name file done=' ' queue=()
	tmp=$(mktemp -d)
	# shellcheck disable=SC2064
	trap "rm -rf '$tmp'" EXIT

	# One line per package: repo, file name, then its names and what it provides.
	for repo in main community; do
		curl -fsSL "$mirror/$repo/$ARCH/APKINDEX.tar.gz" | tar -xzO APKINDEX 2>/dev/null \
			| awk -v repo="$repo" 'BEGIN { RS = ""; FS = "\n" } {
				name = version = provides = depends = ""
				for (i = 1; i <= NF; i++) {
					value = substr($i, 3)
					if ($i ~ /^P:/) name = value
					else if ($i ~ /^V:/) version = value
					else if ($i ~ /^p:/) provides = value
					else if ($i ~ /^D:/) depends = value
				}
				gsub(/=[^ ]*/, "", provides)
				print repo "|" name "-" version ".apk| " name " " provides " |" depends
			}' >>"$tmp/index" || die "Alpine paket listesi indirilemedi"
	done

	for want; do
		[[ $want == *.so* && $want != so:* ]] && want=so:$want
		queue+=("$want")
	done
	mkdir -p "$TG_LIB/musl"
	while [ ${#queue[@]} -gt 0 ]; do
		want=${queue[0]}
		queue=("${queue[@]:1}")
		record=$(awk -F'|' -v want=" $want " 'index($3, want) { print; exit }' "$tmp/index")
		[ -n "$record" ] || die "Alpine deposunda yok: ${want#so:}"
		IFS='|' read -r repo file _ depends <<<"$record"
		[[ $done != *" $file "* ]] || continue
		done+="$file "
		echo "tg: $file"
		mkdir -p "$tmp/x"
		curl -fsSL --retry 3 -o "$tmp/apk" "$mirror/$repo/$ARCH/$file" || die "indirilemedi: $file"
		tar -xzf "$tmp/apk" -C "$tmp/x" 2>/dev/null || die "açılamadı: $file"
		find "$tmp/x/lib" "$tmp/x/usr/lib" -maxdepth 1 -name '*.so*' -exec cp -Pf {} "$TG_LIB/musl/" \; 2>/dev/null
		rm -rf "$tmp/x"
		for name in $depends; do
			[[ $name != so:* || $name == so:libc.musl-* ]] || queue+=("${name%%[=<>~]*}")
		done
	done
	echo "tg: kütüphaneler hazır ($TG_LIB/musl)"
}
