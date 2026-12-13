# MocaccinoOS Bash colors
# Install as /etc/bash/bashrc.d/90-mocaccino-colors.bash

# Only on truecolor terminals; the TTY and others keep Gentoo defaults
if [[ ${COLORTERM} == @(truecolor|24bit) ]]; then
    caramel='38;2;203;155;122'
    cream='38;2;231;213;184'
    sage='38;2;169;183;160'
    red='38;2;217;130;120'
    muted='38;2;148;127;112'

    LS_COLORS="di=1;${caramel}:fi=${cream}:ex=1;${sage}:ln=3;${cream}:or=1;${red}"
    for e in tar gz xz zst bz2 zip 7z iso; do LS_COLORS+=":*.${e}=${red}"; done
    for e in png jpg jpeg gif svg webp mp3 flac mp4 mkv; do LS_COLORS+=":*.${e}=${muted}"; done
    export LS_COLORS

    if [[ ${EUID} -eq 0 ]]; then
        PS1="\[\e[1;${red}m\]\h \[\e[${caramel}m\]\w \\\$\[\e[0m\] "
    else
        PS1="\[\e[1;${sage}m\]\u@\h \[\e[${caramel}m\]\w \\\$\[\e[0m\] "
    fi

    unset caramel cream sage red muted e
fi
