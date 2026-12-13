#!/bin/bash

. /var/lib/mocaccino/live-functions.sh

CMDLINE=$(cat /proc/cmdline 2> /dev/null)

setup_desktop() {
    # setup /home persistence
    setup_home_mount
    setup_live_user "${LIVE_USER}" "1000"

    local liveinst_desktop="/usr/share/applications/liveinst.desktop"
    local liveinst_desktop_name="$(basename ${liveinst_desktop})"
    if [ -f "${liveinst_desktop}" ]; then
        [[ -d "/home/${LIVE_USER}/Desktop" ]] || \
            mkdir -p "/home/${LIVE_USER}/Desktop"
        cp "${liveinst_desktop}" "/home/${LIVE_USER}/Desktop"
        chown ${LIVE_USER}:users "/home/${LIVE_USER}/Desktop" -R
        chmod +x "/home/${LIVE_USER}/Desktop/${liveinst_desktop_name}"
    fi

    # Remove broken entries in /etc/mtab
    if [ ! -L /etc/mtab ]; then
        sed -i '/.*newroot.*/d' /etc/mtab
    fi

    return 0
}

setup_keymap() {
    local keymap_toset=
    local console_keymap=

    for word in ${CMDLINE}; do
        case ${word} in
            (console-setup/layoutcode=*|KEYMAP=*|keymap=*|vconsole.keymap=*)
                keymap_toset="${word#*=}"
                ;;
        esac
    done

    [ -n "${keymap_toset}" ] || return 0

    # The console uses different names than XKB for some layouts
    case ${keymap_toset} in
        (br)    console_keymap="br-abnt2" ;;
        (latam) console_keymap="la-latin1" ;;
        (jp)    console_keymap="jp106" ;;
        (*)     console_keymap="${keymap_toset}" ;;
    esac

    printf 'KEYMAP=%s\nXKBLAYOUT=%s\n' \
        "${console_keymap}" "${keymap_toset}" > /etc/vconsole.conf

    mkdir -p /etc/X11/xorg.conf.d
    cat > /etc/X11/xorg.conf.d/00-keyboard.conf <<XKB
Section "InputClass"
    Identifier "system-keyboard"
    MatchIsKeyboard "on"
    Option "XkbLayout" "${keymap_toset}"
EndSection
XKB
}

setup_locale() {
    local lang_toset=

    for word in ${CMDLINE}; do
        case ${word} in
            (locale=*|LANG=*|lang=*)
                lang_toset="${word#*=}"
                ;;
        esac
    done

    [ -n "${lang_toset}" ] || return 0

    local name="${lang_toset%%.*}"
    local locale="${name}.UTF-8"

    # Generate the locale if the image does not ship it
    if ! locale -a | grep -qix "${name}.utf8"; then
        localedef -i "${name}" -f UTF-8 "${locale}"
    fi

    # No LC_ALL: it would override every other locale setting
    local path
    for path in /etc/env.d/02locale /etc/locale.conf; do
        printf 'LANG=%s\nLANGUAGE=%s:en\n' "${locale}" "${name}" > "${path}"
    done

    sed -i '/^export \(LC_ALL\|LANG\|LANGUAGE\)=/d' /etc/profile.env
    printf "export LANG='%s'\nexport LANGUAGE='%s:en'\n" \
        "${locale}" "${name}" >> /etc/profile.env
}


main() {
    setup_desktop
    setup_keymap
    setup_locale
    setup_autologin
    setup_vbox
    setup_vt_autologin
    setup_display_manager
}

main