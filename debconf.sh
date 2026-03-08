#!/bin/bash

# Debian Trixie (13) configuration script - TUI edition

# ── Root check ────────────────────────────────────────────────────────────────
if [ "$(id -u)" -ne 0 ]; then
    echo "Error: This script must be run as root." >&2
    exit 1
fi

# ── Dependencies ──────────────────────────────────────────────────────────────
# dialog and fastfetch are needed; install them silently before anything else
apt-get install -y dialog fastfetch &>/dev/null

# ── State tracking ────────────────────────────────────────────────────────────
DONE_BASIC=false
DONE_GUI="none"
DONE_TAILSCALE=false
DONE_DOCKER=false
UU_DESC="skipped"

# ── Helpers ───────────────────────────────────────────────────────────────────
title="Debian Trixie Setup"

info() {
    dialog --title "$title" --infobox "$1" 5 60
    sleep 1
}

msgbox() {
    dialog --title "$title" --msgbox "$1" 10 60
}

yesno() {
    dialog --title "$title" --yesno "$1" 8 60
}

# Run a command and stream its output to a dialog progressbox
runbox() {
    local heading="$1"; shift
    "$@" 2>&1 | dialog --title "$title" --progressbox "$heading" 30 80
}

# ── Basic Setup ───────────────────────────────────────────────────────────────
do_basic_setup() {
    # --- Repositories ---
    info "Configuring APT repositories (contrib, non-free, non-free-firmware)..."
    if [ -f /etc/apt/sources.list.d/debian.sources ]; then
        sed -i 's/^Components: main.*$/Components: main contrib non-free non-free-firmware/' \
            /etc/apt/sources.list.d/debian.sources
    elif [ -f /etc/apt/sources.list ]; then
        sed -i '/^deb/s/\(main\)/\1 contrib non-free non-free-firmware/' /etc/apt/sources.list
    else
        cat > /etc/apt/sources.list.d/debian.sources <<EOF
Types: deb deb-src
URIs: http://deb.debian.org/debian
Suites: trixie trixie-updates
Components: main contrib non-free non-free-firmware
Signed-By: /usr/share/keyrings/debian-archive-keyring.gpg

Types: deb deb-src
URIs: http://security.debian.org/debian-security
Suites: trixie-security
Components: main contrib non-free non-free-firmware
Signed-By: /usr/share/keyrings/debian-archive-keyring.gpg
EOF
    fi

    # --- apt update ---
    runbox "Updating package lists..." apt update

    # --- NetworkManager ---
    info "Installing / configuring NetworkManager..."
    if ! dpkg -l | grep -q network-manager; then
        apt install -y network-manager 2>&1 | dialog --title "$title" --progressbox "Installing NetworkManager..." 20 70
    fi
    sed -i 's/^managed=false/managed=true/' /etc/NetworkManager/NetworkManager.conf
    systemctl restart NetworkManager

    # --- Unattended upgrades ---
    UU_CHOICE=$(dialog --title "$title" \
        --menu "Unattended Upgrades" 12 60 3 \
        1 "Skip" \
        2 "Security updates only" \
        3 "Security + regular updates" \
        3>&1 1>&2 2>&3)

    if [ "$UU_CHOICE" = "2" ] || [ "$UU_CHOICE" = "3" ]; then
        runbox "Installing unattended-upgrades..." apt install -y unattended-upgrades apt-listchanges

        cat > /etc/apt/apt.conf.d/20auto-upgrades <<EOF
APT::Periodic::Update-Package-Lists "1";
APT::Periodic::Unattended-Upgrade "1";
APT::Periodic::Unattended-Upgrade-Time "3";
APT::Periodic::RandomSleep "60";
EOF

        if [ "$UU_CHOICE" = "2" ]; then
            ORIGINS='"origin=Debian,codename=${distro_codename}-security";'
            UU_DESC="security updates only"
        else
            ORIGINS='"origin=Debian,codename=${distro_codename}-security";
        "origin=Debian,codename=${distro_codename}-updates";'
            UU_DESC="security + regular updates"
        fi

        cat > /etc/apt/apt.conf.d/50unattended-upgrades <<EOF
Unattended-Upgrade::Origins-Pattern {
        ${ORIGINS}
};

Unattended-Upgrade::Blacklist {
//    "nginx";
//    "apache2";
//    "mariadb-server";
//    "postgresql*";
};

Unattended-Upgrade::MinimalSteps "true";
Unattended-Upgrade::Allow-downgrade "false";
Unattended-Upgrade::Allow-APT-Mark-Fallback "false";
Unattended-Upgrade::Automatic-Reboot "false";
Unattended-Upgrade::Automatic-Reboot-Time "04:30";
Unattended-Upgrade::Automatic-Reboot-WithUsers "false";

// Unattended-Upgrade::Mail "admin@example.com";
// Unattended-Upgrade::MailReport "on-change";
EOF
        systemctl enable --now unattended-upgrades
    else
        UU_DESC="skipped"
    fi

    DONE_BASIC=true
    msgbox "Basic setup complete.\nUnattended upgrades: ${UU_DESC}."
}

# ── GUI Setup ─────────────────────────────────────────────────────────────────
do_gui_setup() {
    GUI_CHOICE=$(dialog --title "$title" \
        --menu "GUI Setup" 12 70 3 \
        1 "None - skip" \
        2 "OXWM (lightweight X11 WM, built from source)" \
        3 "ML4W Hyprland dotfiles (Arch/NixOS recommended)" \
        3>&1 1>&2 2>&3)

    case "$GUI_CHOICE" in
        1 )
            DONE_GUI="none"
            ;;

        2 )
            runbox "Installing OXWM build dependencies..." \
                apt install -y git curl libx11-dev libxft-dev libfreetype-dev \
                               fontconfig pkg-config lua5.4 liblua5.4-dev

            info "Downloading Zig 0.13.0..."
            ZIG_VERSION="0.13.0"
            ZIG_TARBALL="zig-linux-x86_64-${ZIG_VERSION}.tar.xz"
            curl -fsSL "https://ziglang.org/download/${ZIG_VERSION}/${ZIG_TARBALL}" \
                -o "/tmp/${ZIG_TARBALL}" 2>&1 | dialog --title "$title" --progressbox "Downloading Zig..." 10 60
            tar -xf "/tmp/${ZIG_TARBALL}" -C /opt
            ln -sf "/opt/zig-linux-x86_64-${ZIG_VERSION}/zig" /usr/local/bin/zig

            { git clone https://github.com/tonybanters/oxwm /tmp/oxwm && \
              cd /tmp/oxwm && \
              zig build -Doptimize=ReleaseSmall --prefix /usr && \
              cd -; } 2>&1 | dialog --title "$title" --progressbox "Cloning and building OXWM..." 30 80

            mkdir -p /usr/share/xsessions
            cat > /usr/share/xsessions/oxwm.desktop <<EOF
[Desktop Entry]
Name=OXWM
Comment=OX Window Manager
Exec=oxwm
Type=XSession
EOF

            if yesno "Install LightDM display manager?"; then
                runbox "Installing LightDM..." apt install -y lightdm
                systemctl enable lightdm
                DONE_GUI="OXWM + LightDM"
            else
                DONE_GUI="OXWM (startx)"
            fi
            msgbox "OXWM installed.\nConfig created at ~/.config/oxwm/config.lua on first launch.\nReload with Mod+Shift+R."
            ;;

        3 )
            dialog --title "$title" --msgbox \
"WARNING: ML4W (Hyprland) is officially supported on Arch and NixOS only.\nRunning on Debian may be unstable. Proceed at your own risk." 9 65

            if ! yesno "Are you sure you want to install ML4W?"; then
                DONE_GUI="none"
                return
            fi

            msgbox "ML4W installer will now run.\nBack up ~/.config if you have existing dotfiles."
            bash <(curl -s https://ml4w.com/os/stable)

            if yesno "Install LightDM display manager?"; then
                runbox "Installing LightDM..." apt install -y lightdm
                systemctl enable lightdm
                DONE_GUI="ML4W/Hyprland + LightDM"
            else
                DONE_GUI="ML4W/Hyprland (TTY launch)"
            fi
            msgbox "ML4W installed.\nLaunch Hyprland from your display manager or run 'Hyprland' in a TTY."
            ;;
    esac
}

# ── Tailscale ─────────────────────────────────────────────────────────────────
do_tailscale() {
    if yesno "Install Tailscale?"; then
        curl -fsSL https://tailscale.com/install.sh | sh 2>&1 | \
            dialog --title "$title" --progressbox "Installing Tailscale..." 20 70
        DONE_TAILSCALE=true
        msgbox "Tailscale installed.\nRun 'tailscale up' to authenticate and join your network."
    fi
}

# ── Docker + Portainer Agent ──────────────────────────────────────────────────
do_docker() {
    if yesno "Install Docker and Portainer Agent?"; then
        curl -fsSL https://get.docker.com | sh 2>&1 | \
            dialog --title "$title" --progressbox "Installing Docker..." 30 80

        docker run -d \
            -p 9001:9001 \
            --name portainer_agent \
            --restart=always \
            -v /var/run/docker.sock:/var/run/docker.sock \
            -v /var/lib/docker/volumes:/var/lib/docker/volumes \
            portainer/agent:latest 2>&1 | \
            dialog --title "$title" --progressbox "Starting Portainer Agent..." 15 70

        DONE_DOCKER=true
        msgbox "Docker and Portainer Agent installed.\nPortainer Agent is listening on port 9001."
    fi
}

# ── Exit / Recap ──────────────────────────────────────────────────────────────
do_exit() {
    clear

    RECAP="══════════════════════════════════════════\n"
    RECAP+="  Debian Trixie Setup — Summary\n"
    RECAP+="══════════════════════════════════════════\n\n"

    if [ "$DONE_BASIC" = true ]; then
        RECAP+="  ✔  Basic Setup\n"
        RECAP+="       • Repos: contrib, non-free, non-free-firmware\n"
        RECAP+="       • NetworkManager configured\n"
        RECAP+="       • Unattended upgrades: ${UU_DESC}\n"
    else
        RECAP+="  ✘  Basic Setup — not run\n"
    fi

    RECAP+="\n"

    if [ "$DONE_GUI" != "none" ] && [ -n "$DONE_GUI" ]; then
        RECAP+="  ✔  GUI: ${DONE_GUI}\n"
    else
        RECAP+="  ✘  GUI — not installed\n"
    fi

    RECAP+="\n"

    if [ "$DONE_TAILSCALE" = true ]; then
        RECAP+="  ✔  Tailscale installed (run 'tailscale up' to connect)\n"
    else
        RECAP+="  ✘  Tailscale — not installed\n"
    fi

    RECAP+="\n"

    if [ "$DONE_DOCKER" = true ]; then
        RECAP+="  ✔  Docker + Portainer Agent (port 9001)\n"
    else
        RECAP+="  ✘  Docker — not installed\n"
    fi

    RECAP+="\n══════════════════════════════════════════\n"

    echo -e "$RECAP"

    if command -v fastfetch &>/dev/null; then
        echo ""
        fastfetch
    fi

    exit 0
}

# ── Menu label helpers (show tick if done) ────────────────────────────────────
basic_label()     { [ "$DONE_BASIC" = true ]     && echo "[✔] Basic Setup"              || echo "[ ] Basic Setup"; }
gui_label()       { [ "$DONE_GUI" != "none" ] && [ -n "$DONE_GUI" ] \
                                                   && echo "[✔] GUI (${DONE_GUI})"       || echo "[ ] GUI Setup"; }
tailscale_label() { [ "$DONE_TAILSCALE" = true ] && echo "[✔] Tailscale"                || echo "[ ] Tailscale"; }
docker_label()    { [ "$DONE_DOCKER" = true ]    && echo "[✔] Docker + Portainer Agent" || echo "[ ] Docker + Portainer Agent"; }

# ── Main loop ─────────────────────────────────────────────────────────────────
while true; do
    CHOICE=$(dialog --title "$title" \
        --menu "Select a setup step:" 16 65 5 \
        1 "$(basic_label)" \
        2 "$(gui_label)" \
        3 "$(tailscale_label)" \
        4 "$(docker_label)" \
        5 "Exit & show recap" \
        3>&1 1>&2 2>&3)

    # Handle Cancel / Esc → treat as exit
    [ $? -ne 0 ] && CHOICE=5

    case "$CHOICE" in
        1) do_basic_setup ;;
        2) do_gui_setup   ;;
        3) do_tailscale   ;;
        4) do_docker      ;;
        5) do_exit        ;;
    esac
done
