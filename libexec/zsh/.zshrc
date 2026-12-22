# zsh in tg mode: the user's ~/.zshrc, then the tg prompt.
if [[ -n $_tg_user_zdotdir ]]; then ZDOTDIR=$_tg_user_zdotdir; else unset ZDOTDIR; fi
unset _tg_zsh _tg_user_zdotdir
HISTFILE=${ZDOTDIR:-$HOME}/.zsh_history
[[ -r ${ZDOTDIR:-$HOME}/.zshrc ]] && . "${ZDOTDIR:-$HOME}/.zshrc"

typeset -U path
path=($APP_PREFIX/libexec/tg/bin $GLIBC_PREFIX/bin $path)

_tg_preexec() {
	local words=(${(z)1})
	_tg_command=$words[1]
}
_tg_precmd() {
	local code=$? file
	rehash
	PROMPT='%F{green}%~%f tg '
	if (( code == 126 || code == 127 )) && [[ -n $_tg_command ]]; then
		file=$(whence -p -- ${(Q)_tg_command}) && command tg --why -q $file
	fi
	_tg_command=
}
preexec_functions+=(_tg_preexec)
precmd_functions=(_tg_precmd $precmd_functions)
