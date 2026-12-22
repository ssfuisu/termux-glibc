#!/data/data/com.termux/files/usr/bin/bash
# Runs inside Termux after install.sh. Usage: in-termux.sh DIR
# DIR holds what run.sh builds: fixture, fixture-static and preload.so.
cd "$1" || exit 1
G=$PREFIX/glibc
pass=0 fail=0

t() { # name, expected, command line run in tg mode
	local got
	got=$(tg -c "$3" 2>&1)
	if [ "$got" = "$2" ]; then
		pass=$((pass + 1))
	else
		fail=$((fail + 1))
		printf 'FAIL %s\n  beklenen: %s\n  gelen:    %s\n' "$1" "$2" "$got"
	fi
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
t '/etc/resolv.conf'              yes                       './fixture resolv'
t 'system()'                      './fixture|s'             './fixture system "./fixture s"'
t 'execvp()'                      "$G/bin/bash"             './fixture execvp ./s-env'
t 'posix_spawnp() sees itself'    "$PWD/fixture 1 1"        './fixture spawn ./fixture exe'
t 'posix_spawnp() missing'        'spawn: No such file or directory' './fixture spawn nope'
t 'Termux program works'          0                         'dpkg --version >/dev/null; echo $?'
t 'Termux program starts Linux'   './fixture|x'             "$PREFIX/bin/env ./fixture x"
t 'Termux program, env script'    "$G/bin/bash"             "$PREFIX/bin/env ./s-env"
t 'Termux shell starts Linux'     './fixture|x'             "$PREFIX/bin/dash -c './fixture x; :'"
t 'Termux xargs'                  './fixture|x'             "echo x | $PREFIX/bin/xargs ./fixture"
t 'environment order'              './fixture|x'             "env -i \$(env | grep ^GLIBC_LD_PRELOAD) \$(env | grep ^LD_PRELOAD) PATH=\$PATH $PREFIX/bin/env ./fixture x"
t 'own LD_PRELOAD'                "$(printf 'preloaded\n./fixture|x')" 'LD_PRELOAD=$PWD/preload.so ./fixture x'
t 'missing command'               127                       '/usr/bin/nope 2>/dev/null; echo $?'
t 'not executable'                126                       'chmod -x s-perl; ./s-perl 2>/dev/null; echo $?'
t 'exit status'                   7                         'bash -c "exit 7"; echo $?'
t 'tools come from glibc'         "$G/bin/ls"               'command -v ls'
t 'tg -n leaves the mode'         "$PREFIX/bin/ls-"         "tg -n bash -c 'echo \$(command -v ls)-\$TG_MODE\$GLIBC_LD_PRELOAD'"
t 'tg CMD, nested'                './fixture|a b'           "tg ./fixture 'a b'"
t 'Turkish text'                  'ğüşıöç 6'                's=ğüşıöç; echo $s ${#s}'
t 'grun inside tg'                './fixture|x'             'grun ./fixture x'

# The interactive prompt, on a real terminal.
prompt=$(printf 'cd ~\nexit\n' | tg -c "script -qec 'tg -n tg' /dev/null" 2>&1)
case $prompt in
	*$'\e[0;32m~\e[0m \e[0;97mtg\e[0m '*) pass=$((pass + 1)) ;;
	*) fail=$((fail + 1)); printf 'FAIL prompt: %q\n' "$prompt" ;;
esac

echo "$pass geçti, $fail başarısız"
[ $fail = 0 ]
