#!/bin/bash

GDM_FILE="/usr/share/gdm/defaults.conf"
CUSTOM_GDM_FILE="/etc/gdm/custom.conf"
LXDM_FILE="/etc/lxdm/lxdm.conf"
LIGHTDM_FILE="/etc/lightdm/lightdm.conf"
SDDM_FILE="/etc/sddm.conf.d/01gentoo.conf"
COSMIC_GREETER_FILE="/etc/greetd/cosmic-greeter.toml"

LIVE_USER_GROUPS="audio bumblebee cdrom cdrw clamav console games \
kvm lp lpadmin messagebus plugdev portage pulse pulse-access pulse-rt \
scanner usb users uucp vboxguest vboxusers video wheel"
LIVE_USER=mocaccino
LIVE_PERSISTENT_HOME_LABEL="live:/home"

setup_autologin() {
    # GDM - GNOME
    if [ -f "${GDM_FILE}" ]; then
        sed -i "s/^AutomaticLoginEnable=.*/AutomaticLoginEnable=true/" ${GDM_FILE}
        sed -i "s/^AutomaticLogin=.*/AutomaticLogin=${LIVE_USER}/" ${GDM_FILE}

        sed -i "s/^TimedLoginEnable=.*/TimedLoginEnable=true/" ${GDM_FILE}
        sed -i "s/^TimedLogin=.*/TimedLogin=${LIVE_USER}/" ${GDM_FILE}
        sed -i "s/^TimedLoginDelay=.*/TimedLoginDelay=0/" ${GDM_FILE}

        # It seems that restart of the getty@tty1.service (inside setup_vt_autologin)
        # block gdm bootstrap
        sed -i "s/^Conflicts=getty@t.*//g" ${GDM_FILE}

    elif [ -f "${CUSTOM_GDM_FILE}" ]; then
        # FIXME: if this is called multiple times, it generates duplicated entries
        sed -i "s:\[daemon\]:\[daemon\]\nAutomaticLoginEnable=true\nAutomaticLogin=${LIVE_USER}\nTimedLoginEnable=true\nTimedLogin=${LIVE_USER}\nTimedLoginDelay=0:" \
            "${CUSTOM_GDM_FILE}"
        # change other entries there
        sed -i "s/^TimedLogin=.*/TimedLogin=${LIVE_USER}/" "${CUSTOM_GDM_FILE}"
        sed -i "s/^AutomaticLogin=.*/AutomaticLogin=${LIVE_USER}/" "${CUSTOM_GDM_FILE}"
        sed -i "s/^Conflicts=getty@t.*//g" /lib/systemd/system/gdm.service
    fi

    # LXDM
    if [ -f "$LXDM_FILE" ]; then
        sed -i "s/autologin=.*/autologin=${LIVE_USER}/" $LXDM_FILE
        sed -i "/^#.*autologin=/ s/^#//" $LXDM_FILE
    fi

    # SDDM
    if [ -f "$SDDM_FILE" ]; then
        sed -i "s/^User=.*/User=${LIVE_USER}/" $SDDM_FILE
        sed -i "s/^Session=.*/Session=plasma/" $SDDM_FILE
        sed -i "s/^Conflicts=getty@t.*//g" /lib/systemd/system/sddm.service

        # This fix shutdown issue with sddm
        # systemctl stop getty@tty1
    fi

    # COSMIC Greeter
    if [ -f "$COSMIC_GREETER_FILE" ]; then
        setup_greet

        # The cosmic-greeter-daemon caches user data at startup. Since the live
        # user is created after the daemon first starts, we must restart it so
        # it discovers the new account before greetd attempts the autologin.
        if systemd_running; then
            systemctl restart cosmic-greeter-daemon.service || true
        fi
    fi

    # LightDM
    if [ -f "$LIGHTDM_FILE" ]; then
        sed -i "s/autologin-user=.*/autologin-user=${LIVE_USER}/" $LIGHTDM_FILE
        sed -i "/^#.*autologin-user=/ s/^#//" $LIGHTDM_FILE
        sed -i "s/autologin-session=.*/autologin-session=default/" $LIGHTDM_FILE
        sed -i "/^#.*autologin-session=/ s/^#//" $LIGHTDM_FILE
    fi

    fixup_gnome_autologin_session
}

disable_autologin() {
    # GDM - GNOME
    if [ -f "${GDM_FILE}" ]; then
        sed -i "/^AutomaticLoginEnable=.*/d" ${CUSTOM_GDM_FILE}
        sed -i "/^AutomaticLogin=.*/d" ${CUSTOM_GDM_FILE}
        sed -i "/^TimedLoginEnable=.*/d" ${CUSTOM_GDM_FILE}
        sed -i "/^TimedLogin=.*/d" ${CUSTOM_GDM_FILE}
        sed -i "/^TimedLoginDelay=.*/d" ${CUSTOM_GDM_FILE}
        sed -i "s/^AutomaticLoginEnable=.*/AutomaticLoginEnable=false/" ${GDM_FILE}
    fi

    # LXDM
    if [ -f "$LXDM_FILE" ]; then
        sed -i "s/^autologin=.*/autologin=/" $LXDM_FILE
    fi

    # COSMIC Greeter
    if [ -f "$COSMIC_GREETER_FILE" ]; then
        sed -i '/^\[initial_session\]/,$d' "$COSMIC_GREETER_FILE"
    fi

    # LightDM
    if [ -f "$LIGHTDM_FILE" ]; then
        sed -i "s/^autologin-user=.*/#autologin-user=/" $LIGHTDM_FILE
        sed -i "s/^autologin-session=.*/#autologin-session=/" $LIGHTDM_FILE
    fi

    # SDDM
    if [ -f "$SDDM_FILE" ]; then
        sed -i "s/Relogin=.*/Relogin=false/" $SDDM_FILE
        sed -i "s/^Session=.*/Session=/" $SDDM_FILE
        sed -i "s/^User=.*/User=/" $SDDM_FILE
    fi
}

setup_home_mount() {
    local target_label="${LIVE_PERSISTENT_HOME_LABEL}"
    local device=$(blkid -L "${target_label}")

    # check if there is a device available
    [ -z "${device}" ] && return 0

    mkdir -p /home || return 1
    mount "${device}" /home || return 1
}

setup_live_user() {
    local live_user="${1}"
    local live_uid="${2}"
    if [ -z "${live_user}" ]; then
        live_user="${LIVE_USER}"
    fi
    if [ -n "${live_uid}" ]; then
        live_uid="-u ${live_uid}"
    fi
    id ${live_user} &> /dev/null
    if [ "${?}" != "0" ]; then
        local live_groups=""
        local avail_groups=$(cat /etc/group | cut -d":" -f 1 | xargs echo)
        for a_group in ${avail_groups}; do
            for p_group in ${LIVE_USER_GROUPS}; do
                if [ "${p_group}" = "${a_group}" ]; then
                    if [ -z "${live_groups}" ]; then
                        live_groups="${p_group}"
                    else
                        live_groups="${live_groups},${p_group}"
                    fi
                fi
            done
        done
        # then setup live user, that is missing
        useradd -d "/home/${live_user}" -g root -G ${live_groups} -c "MocaccinoOS" \
            -m -N -p "" -s /bin/bash ${live_uid} "${live_user}"
        # setting sudoers file
        [ -e /etc/sudoers ] && grep -q -F ${live_user} /etc/sudoers || echo "${live_user} ALL=(ALL) NOPASSWD: ALL" >> /etc/sudoers

        # Trust desktop launchers on XFCE live sessions (Thunar/xfdesktop 4.18+)
        if [ -f "/usr/share/xsessions/xfce.desktop" ] && [ -d "/home/${live_user}/Desktop" ]; then
            chown -R "${live_user}:root" "/home/${live_user}/Desktop"
            for desktop_file in "/home/${live_user}/Desktop"/*.desktop; do
                [ -f "${desktop_file}" ] || continue
                chmod +x "${desktop_file}"
                local checksum
                checksum="$(sha256sum "${desktop_file}" | awk '{print $1}')"
                if systemd_running; then
                    su - "${live_user}" -c "dbus-run-session gio set -t string '${desktop_file}' metadata::xfce-exe-checksum '${checksum}'" || true
                fi
            done
        fi

        # ==============================================================================
        # HACK: KWallet Disablement for Plasma Live ISO Stability
        # This section prevents the NetworkManager D-Bus timeout by disabling the 
        # KWallet subsystem for the live user, forcing the immediate password prompt.
        # Only runs on Plasma ISOs (identified by SDDM config presence).
        # ==============================================================================
        if [ -f "${SDDM_FILE}" ]; then
            LUSER_HOME="/home/${live_user}"
            LUSER_CONFIG_DIR="${LUSER_HOME}/.config"

            # 1. Ensure the user's .config directory exists
            if [ ! -d "${LUSER_CONFIG_DIR}" ]; then
                mkdir -p "${LUSER_CONFIG_DIR}"
            fi

            # 2. Write the KWallet configuration file with 'Enabled=false'
            # This ensures KWallet service never starts or gets involved in secret retrieval.
            echo -e "[Wallet]\nEnabled=false" > "${LUSER_CONFIG_DIR}/kwalletrc"

            # 3. Set ownership of the config file back to the live user
            # Note: user is created with -g root (no private group), so use root as group
            chown "${live_user}:root" "${LUSER_CONFIG_DIR}/kwalletrc"
        fi
        # ==============================================================================

        return 0
    fi
    return 1
}

setup_vt_autologin() {
    cp /lib/systemd/system/getty@.service \
        /etc/systemd/system/autologin@.service
    sed -i "/^ExecStart=/ s:/sbin/agetty:/sbin/agetty --autologin root:g" \
        /lib/systemd/system/getty@.service
    sed -i "/^ExecStart=/ s:-o.*--noclear::g" \
        /lib/systemd/system/getty@.service

    systemctl daemon-reload

    # Do not restart getty@tty1 if a graphical DM is present.
    # cosmic-greeter declares Conflicts=getty@tty1.service, so restarting
    # getty would stop the greeter before it can start. The same race
    # applies to other DMs, so skip for all of them.
    if [ -f "$COSMIC_GREETER_FILE" ] || \
       [ -f "$SDDM_FILE" ] || \
       [ -f "$LIGHTDM_FILE" ] || \
       [ -f "$GDM_FILE" ] || \
       [ -f "$LXDM_FILE" ]; then
        return 0
    fi

    systemctl restart getty@tty1
}

setup_desktop_session() {
    local usr="${1}"
    local sess="${2}"

    local dmrc_file="/home/${usr}/.dmrc"
    local skel_dmrc_file="/etc/skel/.dmrc"

    local dmrc_f_dir=
    for dmrc_f in "${dmrc_file}" "${skel_dmrc_file}"; do
        dmrc_f_dir=$(dirname "${dmrc_f}")
        [ -d "${dmrc_f_dir}" ] || continue

        echo "[Desktop]" > "${dmrc_f}"
        echo "Session=${sess}" >> "${dmrc_f}"
        chown "${usr}" "${dmrc_f}"
    done

    if [ -x "/usr/libexec/gdm-set-default-session" ]; then
        # oh my fucking glorious god, this
        # is AccountsService bullshit
        # cross fingers
        gdm-set-default-session "${sess}"
    fi
    if [ -x "/usr/libexec/gdm-set-session" ]; then
        # GDM 3.6 support
        /usr/libexec/gdm-set-session "${usr}" "${sess}"
    fi

    # LightDM support
    ln -sf "${sess}.desktop" /usr/share/xsessions/default.desktop
}

setup_display_manager() {
    # SDDM
    if [ -f "$SDDM_FILE" ]; then
        sed -i "/^\[Theme\]$/,/^\[.*\]$/s/^\(Current=\).*$/\1breeze/" $SDDM_FILE
    fi
}

setup_gui_installer() {
    # Configure Fluxbox
    local flux_dir="/home/${LIVE_USER}/.fluxbox"
    local flux_startup_file="${flux_dir}/startup"
    if [ ! -d "${flux_dir}" ]; then
        mkdir "${flux_dir}" && chown "${LIVE_USER}" "${flux_dir}"
    fi
    sed -i "/installer --fullscreen/ s/^# //" "${flux_startup_file}"

    setup_desktop_session "${LIVE_USER}" "fluxbox"
}

# This function reads /etc/skel/.dmrc and properly
# set the Session= value inside AccountsService.
# Blame the idiots who broke de-facto standards
# and created this fugly thing called AccountsService
fixup_gnome_autologin_session() {
    local cur_session=

    if [ -f "/etc/skel/.dmrc" ]; then
        cur_session=$(cat /etc/skel/.dmrc | grep ^Session | cut -d"=" -f 2)
    fi
    if [ -z "${cur_session}" ]; then
        return 0
    fi

    setup_desktop_session "${LIVE_USER}" "${cur_session}"
}

is_vbox() {
    local _isvbox=$(dmidecode | grep -i VirtualBox)
    if [[ $? != 0 ]]; then
        return 0
    elif [ -n "${_isvbox}" ]; then
        return 0
    else
        return 1
    fi
}

setup_vbox() {
   if ! is_vbox; then
       systemctl disable virtualbox-guest-additions
       systemctl stop virtualbox-guest-additions
       # KILL IT WITH FIRE BEFORE IT LAYS EGGS
       rm -rf /etc/xdg/autostart/vboxclient.desktop
   fi
}

systemd_running() {
    test -d /run/systemd/system
}

openrc_running() {
    test -e /run/openrc/softlevel
}

setup_default_xsession() {
    local sess="${1}"
    echo "[Desktop]" > /etc/skel/.dmrc
    echo "Session=${sess}" >> /etc/skel/.dmrc
    rm -vf /usr/share/xsessions/default.desktop || true
    ln -sf "${sess}.desktop" /usr/share/xsessions/default.desktop
}

setup_greet() {
    if ! grep -q "\[initial_session\]" "$COSMIC_GREETER_FILE"; then
        echo -e "\n[initial_session]" >> "$COSMIC_GREETER_FILE"
        echo "command = \"cosmic-session\"" >> "$COSMIC_GREETER_FILE"
        echo "user = \"${LIVE_USER}\"" >> "$COSMIC_GREETER_FILE"
    else
        sed -i "s/^user = .*/user = \"${LIVE_USER}\"/" "$COSMIC_GREETER_FILE"
    fi
}

setup_networkmanager() {
    systemctl enable NetworkManager
    systemctl enable ModemManager
}

prepare() {
    # Try to prevent rebuild dynamic linker cache.
    # Simular case https://patchwork.openembedded.org/patch/143523/
    touch /etc/.updated
    touch /var/.updated

    SYSTEMD_SERVICES=(
        "avahi-daemon"
        "cups"
        "cups-browsed"
        "fix-intel-xorg"
        "enable_flathub"
    )

    for srv in "${SYSTEMD_SERVICES[@]}"; do
        systemctl enable "${srv}"
    done

    if [ -f "/usr/share/xsessions/mate.desktop" ]; then
        setup_default_xsession "mate"
        systemctl enable "lightdm"
    fi

    if [ -f "/usr/share/xsessions/cinnamon.desktop" ]; then
        setup_default_xsession "cinnamon"
        systemctl enable "lightdm"
    fi

    if [ -f "/usr/share/wayland-sessions/cosmic.desktop" ]; then
        # setup_greet is intentionally NOT called here — the [initial_session]
        # autologin block is written at runtime by setup_autologin() in live.sh,
        # same as all other display managers. Calling it here would bake the
        # live user autologin into the installed system.
        systemctl enable "cosmic-greeter"
    fi

    if [ -f "/usr/share/xsessions/xfce.desktop" ]; then
        setup_default_xsession "xfce"
        systemctl enable "lightdm"
    fi

    if [ -f "/usr/share/wayland-sessions/plasma.desktop" ]; then
        setup_default_xsession "plasma"
        systemctl enable "sddm"
    fi

    if [ -f "/usr/share/xsessions/gnome.desktop" ]; then
        setup_default_xsession "gnome"
        systemctl enable "gdm"
    fi

    if [ -f "/usr/share/xsessions/cask-x11.desktop" ]; then
        setup_default_xsession "cask-x11"
        systemctl enable "lightdm"
    fi

    if [ -f "/usr/share/xsessions/fynedesk.desktop" ]; then
        setup_default_xsession "fynedesk"
        systemctl enable "lightdm"
    fi

    setup_networkmanager
}
