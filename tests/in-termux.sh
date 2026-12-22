#!/data/data/com.termux/files/usr/bin/bash
# Runs inside Termux after install.sh. Usage: in-termux.sh DIR
# DIR holds the programs that run.sh builds.
# shellcheck disable=SC2016
cd "$1" || exit 1
G=$PREFIX/glibc
arch=$(dpkg --print-architecture)
pass=0 fail=0

ok() { pass=$((pass + 1)); }
bad() {
	fail=$((fail + 1))
	printf 'FAIL %s\n  beklenen: %s\n  gelen:    %s\n' "$1" "$2" "$3"
}
t() { # name, expected, command line run in tg mode
	local got
	got=$(tg -c "$3" 2>&1)
	if [ "$got" = "$2" ]; then ok; else bad "$1" "$2" "$got"; fi
}
has() { # name, expected part, command line run in plain Termux
	local got
	got=$(eval "$3" 2>&1)
	if [[ $got == *"$2"* ]]; then ok; else bad "$1" "*$2*" "$got"; fi
}
tty() { # command, input: what a terminal shows
	printf '%b' "$2" | tg -c "script -qec \"tg -n $1\" /dev/null" 2>&1
}

put() { printf '%b' "$2" >"$1" && chmod 700 "$1"; }
put s-bash '#!/bin/bash\necho "$BASH $# $2"; ./fixture from script'
put s-env '#!/usr/bin/env bash\necho "$BASH"'
put s-crlf '#! /bin/sh -e \necho "$-" | grep -c e'
put s-nested '#!./s-interp arg\n'
put s-interp '#!/bin/bash\necho "$@"'
put s-none 'echo no shebang $1\n'
put s-perl '#!/usr/bin/perl\nprint "perl $^O\\n";'
mkdir -p sub 'sp ace' && cp fixture 'sp ace/my prog'

echo "== programlar ve scriptler"
t 'Linux binary, arguments kept'  './fixture|a b||*'        "./fixture 'a b' '' '*'"
t 'static binary'                 './fixture-static|x'      './fixture-static x'
t 'found through PATH'            'fixture|x'               'PATH=$PWD:$PATH; fixture x'
t 'path with spaces'              'sp ace/my prog|x'        "'sp ace/my prog' x"
t 'exec -a'                       'other|x'                 '(exec -a other ./fixture x)'
t 'script #!/bin/bash'            "$(printf '/bin/bash 2 c d\n./fixture|from|script')" './s-bash a "c d"'
t 'script #!/usr/bin/env'         "$G/bin/bash"             './s-env'
t '#! with blanks and an option'  1                         './s-crlf'
t 'script run by a script'        'arg ./s-nested 1'        './s-nested 1'
t 'script without #!'             'no shebang 1'            './s-none 1'
t 'script without #!, execvp'     'no shebang 1'            './fixture execvp ./s-none 1'
t 'script #!/usr/bin/perl'        'perl linux'              './s-perl'
t '/bin/ls is glibc'              0                         "/bin/ls --version >/dev/null; echo \$?"
t '/proc/self/exe'                "$PWD/fixture 1 1"        './fixture exe'
t '/proc/self/exe after cd'       "$PWD/fixture 1 1"        'cd sub; ../fixture exe'
t 'exec /proc/self/exe'           'again|args|x y'          './fixture reexec'
t 'files below /etc'              yes                       './fixture open /etc/ssl/certs/ca-certificates.crt'
t 'system()'                      './fixture|s'             './fixture system "./fixture s"'
t 'execvp()'                      "$G/bin/bash"             './fixture execvp ./s-env'
t 'posix_spawnp() sees itself'    "$PWD/fixture 1 1"        './fixture spawn ./fixture exe'
t 'posix_spawnp() missing'        'spawn: No such file or directory' './fixture spawn nope'
t 'Termux program works'          0                         'tg -n dpkg --version >/dev/null; echo $?'
t 'Termux program starts Linux'   './fixture|x'             "$PREFIX/bin/env ./fixture x"
t 'Termux program, env script'    "$G/bin/bash"             "$PREFIX/bin/env ./s-env"
t 'Termux shell starts Linux'     './fixture|x'             "$PREFIX/bin/dash -c './fixture x; :'"
t 'Termux xargs'                  './fixture|x'             "echo x | $PREFIX/bin/xargs ./fixture"
t 'environment order'             './fixture|x'             "env -i \$(env | grep ^GLIBC_LD_PRELOAD) \$(env | grep ^LD_PRELOAD) PATH=\$PATH $PREFIX/bin/env ./fixture x"
t 'own LD_PRELOAD'                "$(printf 'preloaded\n./fixture|x')" 'LD_PRELOAD=$PWD/preload.so ./fixture x'
t 'missing command'               127                       '/usr/bin/nope 2>/dev/null; echo $?'
t 'not executable'                126                       'chmod -x s-perl; ./s-perl 2>/dev/null; echo $?'
t 'exit status'                   7                         'bash -c "exit 7"; echo $?'
t 'tools come from glibc'         "$G/bin/ls"               'command -v ls'
t 'tg -n leaves the mode'         "$PREFIX/bin/ls-"         "tg -n bash -c 'echo \$(command -v ls)-\$TG_MODE\$GLIBC_LD_PRELOAD'"
t 'tg CMD, nested'                './fixture|a b'           "tg ./fixture 'a b'"
t 'Turkish text'                  'ğüşıöç 6'                's=ğüşıöç; echo $s ${#s}'
t 'grun inside tg'                './fixture|x'             'grun ./fixture x'

echo "== musl"
t 'musl program'                  'a  b'                    './musl/busybox echo "a  b"'
t 'musl program, argv[0]'         'x y'                     '(exec -a echo ./musl/busybox x y)'
t 'musl /proc/self/exe'           "$PWD/musl/busybox"       './musl/busybox readlink /proc/self/exe'
t 'musl program starts Linux'     './fixture|x'             './musl/busybox env ./fixture x'
t 'musl system shell'             "$G/bin/bash"             './musl/busybox xargs ./s-env </dev/null'
t 'musl DNS'                      0                         './musl/busybox nslookup -type=a localhost 2>&1 | grep -c "127.0.0.1:53\\|can.t open"'

has 'musl C++ needs a library'     'tg --musl-lib libstdc++.so.6' 'tg --why ./musl/re2c'
has 'tg --musl-lib'                'hazır'                  'tg --musl-lib libstdc++.so.6'
has 'only what is needed'          '[ld-musl libgcc_s libstdc++ ]' 'echo "[ld-musl $(cd $PREFIX/libexec/tg/musl; ls *.so.[0-9] | sed "s/\\.so.*//" | tr "\n" " ")]"'
t 'musl C++ program'               0                        './musl/re2c --version >/dev/null; echo $?'

if [ "$arch" = aarch64 ]; then
	echo "== x86"
	t 'x86_64 program'            './x86-fixture|a b'       "./x86-fixture 'a b'"
	t 'x86_64 static program'     './x86-static|x'          './x86-static x'
	t 'x86_64 argv[0]'            'other|x'                 '(exec -a other ./x86-fixture x)'
	t 'x86_64 through PATH'       'x86-fixture|x'           'PATH=$PWD:$PATH; x86-fixture x'
	t 'x86_64 starts a script'    "$G/bin/bash"             './x86-fixture execvp ./s-env'
	t 'x86_64 starts arm64'       './fixture|x'             './x86-fixture execvp ./fixture x'
	# box64 shows its own, longer path here
	t 'argv[0] does not leak'     'x86-fixture|x'           '(exec -a other ./x86-fixture execvp ./x86-fixture x) | sed "s|.*/||"'
fi

echo "== proot"
if ! proot -b /:/mnt true 2>/dev/null; then
	echo "(atlandı: proot bu ortamda çalışmıyor)"
else
t 'static, no proot'              no                        './fixture-static open /etc/ssl/certs/ca-certificates.crt'
t 'static in proot'               yes                       'tg -p ./fixture-static open /etc/ssl/certs/ca-certificates.crt'
t 'static starts env script'      "$G/bin/bash"             'tg -p ./fixture-static execvp ./s-env'
t 'Linux binary in proot'         './fixture|a b'           "tg -p ./fixture 'a b'"
fi

echo "== tg --why"
printf 'MZ\220\0' >w.exe; printf '<!DOCTYPE html>\n' >w.html; : >w.empty; printf '#!/usr/bin/env nosuchtool\n' >w.sh
chmod 700 w.*
has 'fine program'                'görünmüyor'              'tg --why ./fixture'
has 'not executable'              'chmod +x'                'tg --why ./s-perl'
has 'Windows program'             'Windows'                 'tg --why ./w.exe'
has 'web page'                    'web sayfası'             'tg --why ./w.html'
has 'empty file'                  'boş'                     'tg --why ./w.empty'
has 'missing interpreter'         'pkg install nosuchtool'  'tg --why ./w.sh'
has 'missing library'             'pkg install libx11-glibc' 'tg --why ./needs-x11'
has 'quiet when fine'             '[]'                      'echo "[$(tg --why -q ./fixture)]"'
[ "$arch" = aarch64 ] || has 'other processor' 'AArch64'    'tg --why ./other-arch'

echo "== tg get"
mkdir -p api/repos/me/tool/releases pack/tool-1.0/bin
cp fixture pack/tool-1.0/bin/tool; cp fixture pack/tool-1.0/bin/tool-helper; cp preload.so pack/tool-1.0/libx.so
tar -czf "tool-linux-$arch.tar.gz" -C pack tool-1.0
cp fixture "solo-linux-$arch"
sum=$(sha256sum "tool-linux-$arch.tar.gz" | cut -d' ' -f1)
release() { # digest
	cat >api/repos/me/tool/releases/latest <<-JSON
	{
	  "tag_name": "v1.0",
	  "assets": [
	    {
	      "digest": "sha256:0000",
	      "browser_download_url": "file://$PWD/tool-darwin-$arch.tar.gz"
	    },
	    {
	      "digest": null,
	      "browser_download_url": "file://$PWD/tool-linux-$arch.tar.gz.sha256"
	    },
	    {
	      "digest": "sha256:$1",
	      "browser_download_url": "file://$PWD/tool-linux-$arch.tar.gz"
	    }
	  ]
	}
	JSON
}
export TG_GITHUB_API=file://$PWD/api
release 1111
has 'bad digest refused'          'doğrulaması başarısız'   'tg get me/tool'
has 'nothing left behind'         '[]'                      'echo "[$(tg get)]"'
release "$sum"
has 'install'                     'hazır: tool'             'tg get me/tool'
has 'install again'               'hazır: tool-helper'      'tg get https://github.com/me/tool'
t   'run it by name'              'tool|x'                  'tool x'
has 'bare program from a URL'     'hazır: solo'             "tg get file://$PWD/solo-linux-$arch"
has 'list'                        'me/tool (v1.0)'          'tg get'
has 'remove'                      'silindi'                 'tg get -r tool'
t   'gone after remove'           ''                        'type -P tool tool-helper'
has 'remove unknown'              'kurulmamış'              'tg get -r ../..'
unset TG_GITHUB_API

echo "== kabuklar"
prompt=$'\e[0;32m~\e[0m \e[0;97mtg\e[0m '
has 'prompt'                      "$prompt"                 "tty tg 'cd ~\nexit\n'"
has 'bash inside tg'              "$prompt"                 "tty tg 'cd ~; PS1=; bash\nexit\nexit\n'"
has 'explains a failed command'   'Windows'                 "tty tg './w.exe\nexit\n'"
has 'explains tg CMD'             'Windows'                 "tty 'tg ./w.exe' ''"
has 'commands on stdin'           './fixture|x'             "echo './fixture x' | tg"
has '$SHELL -c'                   './fixture|x'             "tg -c '\$SHELL -c \"./fixture x\"'"
if command -v tmux >/dev/null; then
	tg -c 'tmux -L tgtest -f /dev/null new-session -d -x 80 -y 24 -c ~; sleep 1; tmux -L tgtest send-keys "$OLDPWD/fixture mux" Enter' 
	tg -c "tmux -L tgtest send-keys '$PWD/fixture mux' Enter"
	sleep 1
	has 'tmux'                    "~ tg $PWD/fixture mux"   'tg -c "tmux -L tgtest capture-pane -pJ"'
	has 'tmux runs Linux'         'fixture|mux'             'tg -c "tmux -L tgtest capture-pane -pJ; tmux -L tgtest kill-server"'
fi
if command -v zsh >/dev/null; then
	has 'zsh prompt'              $'\e[32m~\e[39m tg '      "tty 'tg -s zsh' 'cd ~\nexit\n'"
	has 'zsh runs Linux'          './fixture|z'             "tty 'tg -s zsh' './fixture z\nexit\n'"
	has 'zsh explains'            'Windows'                 "tty 'tg -s zsh' './w.exe\nexit\n'"
fi
if command -v fish >/dev/null; then
	has 'fish runs Linux'         './fixture|f'             "tg -c '$PREFIX/bin/fish -c \"./fixture f\"'"
	has 'fish set-up'             "$G/bin/ls"               "tg -c \"$PREFIX/bin/fish -C 'source $PREFIX/libexec/tg/tg.fish' -c 'command -s ls'\""
	has 'fish prompt'             ' tg '                    "tg -c \"$PREFIX/bin/fish -C 'source $PREFIX/libexec/tg/tg.fish' -c 'fish_prompt'\""
fi

echo "$pass geçti, $fail başarısız"
[ $fail = 0 ]
