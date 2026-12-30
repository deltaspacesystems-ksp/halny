# Adres i token API modelu; zapisuje je halny-agent na polecenie aplikacji.
[ -r /run/halny.env ] && . /run/halny.env
export COLORTERM=truecolor
export EDITOR=${EDITOR:-nano}
if [ -n "${BASH_VERSION:-}" ]; then
    PS1='\[\e[1;36m\]\h\[\e[0m\] \[\e[1;34m\]\w\[\e[0m\] \[\e[1;35m\]❯\[\e[0m\] '
fi
alias ls='ls --color=auto' ll='ls -lah --color=auto'
