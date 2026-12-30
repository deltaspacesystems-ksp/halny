# Adres i token API modelu przekazane przez aplikację w linii poleceń jądra.
_h=$(sed -n 's/.*halny\.ai=\([^ ]*\).*/\1/p' /proc/cmdline 2>/dev/null)
if [ -n "$_h" ]; then
    export OPENAI_BASE_URL="http://10.0.2.2:${_h%%:*}/v1"
    export OPENAI_API_KEY="${_h#*:}"
fi
unset _h
export COLORTERM=truecolor
export EDITOR=${EDITOR:-nano}
if [ -n "${BASH_VERSION:-}" ]; then
    PS1='\[\e[1;36m\]\h\[\e[0m\] \[\e[1;34m\]\w\[\e[0m\] \[\e[1;35m\]❯\[\e[0m\] '
fi
alias ls='ls --color=auto' ll='ls -lah --color=auto'
