# zsh was pointed here by libexec/tg/shell; hand over to the user's own files.
_tg_zsh=$ZDOTDIR
if [[ -n $TG_ZDOTDIR ]]; then export ZDOTDIR=$TG_ZDOTDIR; else unset ZDOTDIR; fi
unset TG_ZDOTDIR
[[ -r ${ZDOTDIR:-$HOME}/.zshenv ]] && . "${ZDOTDIR:-$HOME}/.zshenv"
_tg_user_zdotdir=${ZDOTDIR-}
ZDOTDIR=$_tg_zsh
