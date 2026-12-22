# fish in tg mode: loaded after the user's own config.fish.
set -l front $APP_PREFIX/libexec/tg/bin $GLIBC_PREFIX/bin
for dir in $PATH
    contains -- $dir $front; or set -a front $dir
end
set -gx PATH $front

function fish_prompt
    set_color green
    echo -n (prompt_pwd)
    set_color normal
    echo -n ' tg '
end

function _tg_after --on-event fish_postexec
    set -l code $status
    contains -- $code 126 127; or return
    set -l file (command -s -- (string split -f1 ' ' -- (string trim -- $argv[1])))
    and command tg --why -q $file
end
