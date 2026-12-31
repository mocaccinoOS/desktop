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


setup_firefox_locale() {
    local raw_locale=""
    local locale=""
    local firefox_locale=""
    local policy_dir="/etc/firefox/policies"
    local policy_file="${policy_dir}/policies.json"
    local tmp_file=""

    # Skip configuration when Firefox is not installed.
    if ! command -v firefox >/dev/null 2>&1; then
        echo "Firefox is not installed; skipping locale configuration."
        return 0
    fi

    # Prefer the locale selected through the boot entry.
    for word in ${CMDLINE}; do
        case "${word}" in
            locale=*)
                raw_locale="${word#locale=}"
                ;;
        esac
    done

    # Fall back to the system locale.
    if [ -z "${raw_locale}" ] && [ -r /etc/locale.conf ]; then
        raw_locale=$(sed -n 's/^LANG=//p' /etc/locale.conf | head -n 1)
        raw_locale="${raw_locale%\"}"
        raw_locale="${raw_locale#\"}"
        raw_locale="${raw_locale%\'}"
        raw_locale="${raw_locale#\'}"
    fi

    # Fall back to the environment.
    [ -n "${raw_locale}" ] || raw_locale="${LANG:-}"

    [ -n "${raw_locale}" ] || {
        echo "No system locale found; skipping Firefox locale configuration."
        return 0
    }

    # Normalize locale by removing encoding and modifiers.
    locale="${raw_locale%%@*}"
    locale="${locale%%.*}"

    # Map system locale to Firefox locale.
    case "${locale}" in
        pt_BR) firefox_locale="pt-BR" ;;
        es_AR) firefox_locale="es-AR" ;;
        es_ES) firefox_locale="es-ES" ;;
        de_DE) firefox_locale="de" ;;
        fr_FR) firefox_locale="fr" ;;
        it_IT) firefox_locale="it" ;;
        zh_CN) firefox_locale="zh-CN" ;;
        ja_JP) firefox_locale="ja" ;;
        en_US) firefox_locale="en-US" ;;
        en_GB) firefox_locale="en-GB" ;;
        *)
            echo "No Firefox locale mapping for ${raw_locale}; skipping."
            return 0
            ;;
    esac

    mkdir -p "${policy_dir}" || return 1

    # Do not overwrite existing Firefox policies.
    if [ -f "${policy_file}" ]; then
        echo "Existing Firefox policies detected; skipping locale configuration."
        return 0
    fi

    # Write policy atomically.
    tmp_file=$(mktemp "${policy_dir}/.policies.XXXXXX") || return 1

    if ! cat > "${tmp_file}" <<EOF
{
    "policies": {
        "RequestedLocales": [
            "${firefox_locale}",
            "en-US"
        ]
    }
}
EOF
    then
        rm -f "${tmp_file}"
        return 1
    fi

    chmod 644 "${tmp_file}" || {
        rm -f "${tmp_file}"
        return 1
    }

    mv -f "${tmp_file}" "${policy_file}" || {
        rm -f "${tmp_file}"
        return 1
    }

    echo "Firefox locale configured: ${firefox_locale}"
}

main() {
    setup_desktop
    setup_keymap
    setup_locale
    setup_firefox_locale
    setup_autologin
    setup_vbox
    setup_vt_autologin
    setup_display_manager
}

main