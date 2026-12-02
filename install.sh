#!/usr/bin/env bash
# Installs the Hyprland + eww desktop on a fresh Artix (runit) install.
#
#   ./install.sh               run every step
#   ./install.sh step...       run only the named steps (see STEPS below)
#
# Run as root. Asks for the user to install for; creates it if missing.

set -euo pipefail

WAYLAND_REPO="https://github.com/llGaetanll/wayland.git"
NVIM_REPO="https://github.com/llGaetanll/nvim-lite.git"
EVAL_REPO="https://github.com/llGaetanll/eval.git"
HYPRBARS_REPO="https://github.com/hyprwm/hyprland-plugins.git"
PARU_REPO="https://aur.archlinux.org/paru-bin.git"

PARALLEL_DOWNLOADS=20
SERVICES="dbus NetworkManager bluetoothd chrony docker sshd tailscale"
GROUPS_EXTRA="wheel,video,input,render,docker"

HERE="$(cd "$(dirname "$0")" && pwd)"
PROGS="$HERE/progs.tsv"

STEPS="pacman sudo user paru progs hardware services dotfiles nvim fonts gsettings eww_state hyprbars firefox shell nobeep"

log() { printf '\033[1;34m==>\033[0m %s\n' "$*"; }
warn() { printf '\033[1;33m==> warning:\033[0m %s\n' "$*" >&2; }
die() { printf '\033[1;31m==> error:\033[0m %s\n' "$*" >&2; exit 1; }

as_user() { sudo -u "$name" -H "$@"; }

ask_user() {
    [ -n "${name:-}" ] && return
    read -rp "User to install for: " name
    [ -n "$name" ] || die "no user given"
    home="/home/$name"
    gh="$home/files/github"
    wayland="$gh/wayland"
}

step_pacman() {
    log "Configuring pacman"
    local conf=/etc/pacman.conf
    sed -i 's/^#Color$/Color/' "$conf"
    grep -q '^ILoveCandy' "$conf" || sed -i '/^Color$/a ILoveCandy' "$conf"
    if grep -q '^#\?ParallelDownloads' "$conf"; then
        sed -i "s/^#\?ParallelDownloads.*/ParallelDownloads = $PARALLEL_DOWNLOADS/" "$conf"
    else
        sed -i "/^ILoveCandy/a ParallelDownloads = $PARALLEL_DOWNLOADS" "$conf"
    fi

    pacman -Sy --noconfirm --needed artix-keyring artix-archlinux-support archlinux-keyring
    grep -q '^Server' /etc/pacman.d/mirrorlist-arch ||
        sed -i 's|^#\(Server = https://geo.mirror.pkgbuild.com/\)|\1|' /etc/pacman.d/mirrorlist-arch
    if ! grep -q '^\[extra\]' "$conf"; then
        printf '\n[extra]\nInclude = /etc/pacman.d/mirrorlist-arch\n' >>"$conf"
    fi
    pacman-key --populate archlinux
    pacman -Syu --noconfirm
    pacman -S --noconfirm --needed base-devel git zsh rustup

    sed -i "s/^#\?MAKEFLAGS=.*/MAKEFLAGS=\"-j$(nproc)\"/" /etc/makepkg.conf
}

step_sudo() {
    log "Letting wheel use sudo"
    echo '%wheel ALL=(ALL:ALL) ALL' >/etc/sudoers.d/10-wheel
    chmod 440 /etc/sudoers.d/10-wheel
    visudo -cf /etc/sudoers.d/10-wheel >/dev/null || die "bad sudoers file"
}

step_user() {
    if id -u "$name" >/dev/null 2>&1; then
        log "Using existing user $name"
    else
        log "Creating user $name"
        useradd -m -s /bin/zsh "$name"
        passwd "$name"
    fi
}

# paru builds as the user and calls sudo itself; this drop-in lets it do so
# without a prompt for the duration of the script.
grant_nopasswd() {
    echo "$name ALL=(ALL:ALL) NOPASSWD: ALL" >/etc/sudoers.d/99-install
    chmod 440 /etc/sudoers.d/99-install
    trap 'rm -f /etc/sudoers.d/99-install' EXIT
}

step_paru() {
    as_user rustup default stable
    if command -v paru >/dev/null; then
        log "paru already installed"
        return
    fi
    log "Installing paru"
    local dir
    dir="$(as_user mktemp -d)"
    as_user git clone -q "$PARU_REPO" "$dir/paru"
    (cd "$dir/paru" && as_user makepkg -si --noconfirm)
    rm -rf "$dir"
}

step_progs() {
    log "Installing programs from progs.tsv"
    # shellcheck disable=SC2046
    as_user paru -S --needed --noconfirm --skipreview $(awk -F'\t' 'NR > 1 { print $1 }' "$PROGS")
}

# Setup that depends on the machine rather than the desktop. Driver packages
# are not chosen here: which NVIDIA branch fits depends on the card's
# generation, so install that by hand before running this step.
step_hardware() {
    if modinfo -F version nvidia >/dev/null 2>&1; then
        log "NVIDIA driver found: enabling DRM modesetting for Hyprland"
        printf 'options nvidia_drm modeset=1 fbdev=1\n' >/etc/modprobe.d/nvidia.conf
        # The option is read when the module loads, which may be in the initramfs.
        mkinitcpio -P >/dev/null
        warn "reboot for nvidia_drm modesetting to take effect"
    fi
}

step_services() {
    log "Adding $name to $GROUPS_EXTRA"
    usermod -aG "$GROUPS_EXTRA" "$name"

    log "Enabling services"
    for s in $SERVICES; do
        if [ -d "/etc/runit/sv/$s" ]; then
            ln -sfn "/etc/runit/sv/$s" "/etc/runit/runsvdir/default/$s"
        else
            warn "no runit service $s"
        fi
    done
}

# Points $2 at $1, moving whatever real file was there into ~/.dotfiles-backup.
link() {
    local src="$1" dst="$2"
    if [ -e "$dst" ] && [ ! -L "$dst" ]; then
        as_user mkdir -p "$home/.dotfiles-backup"
        mv "$dst" "$home/.dotfiles-backup/"
        warn "moved existing $dst to ~/.dotfiles-backup"
    fi
    as_user ln -sfn "$src" "$dst"
}

clone() {
    local url="$1" dir="$2"
    if [ -d "$dir/.git" ]; then
        as_user git -C "$dir" pull -q --ff-only || warn "could not update $dir"
    else
        as_user mkdir -p "$(dirname "$dir")"
        as_user git clone -q "$url" "$dir"
    fi
}

step_dotfiles() {
    log "Linking dotfiles from $wayland"
    clone "$WAYLAND_REPO" "$wayland"
    as_user mkdir -p "$home/.config" "$home/.local/bin" "$home/.cache/zsh"

    local f
    for f in "$wayland"/.config/*; do
        link "$f" "$home/.config/$(basename "$f")"
    done
    for f in "$wayland"/.[!.]*; do
        case "$(basename "$f")" in .git | .gitignore | .config) continue ;; esac
        link "$f" "$home/$(basename "$f")"
    done
    link .config/zsh/.zshrc "$home/.zshrc"

    # Copied, not linked: eww-state rewrites it by renaming a new file over it
    # whenever an app is dragged, which would replace a symlink with a file.
    # The repo's copy is only the starting order.
    if [ ! -e "$home/.config/eww-state/dock.conf" ]; then
        as_user mkdir -p "$home/.config/eww-state"
        as_user cp "$wayland/eww-state/dock.conf" "$home/.config/eww-state/dock.conf"
    fi

    [ -d "$wayland/.config/hypr/wallpapers" ] ||
        warn "wallpapers are not in git: copy them into ~/.config/hypr/wallpapers/"
}

step_nvim() {
    log "Installing the neovim config"
    clone "$NVIM_REPO" "$gh/nvim-lite"
    link "$gh/nvim-lite" "$home/.config/nvim"
}

# fonts.conf hides the system Apple Color Emoji and loads this copy under
# another family name; see the comment there.
step_fonts() {
    log "Installing the renamed emoji font"
    local src=/usr/share/fonts/apple-color-emoji
    [ -d "$src" ] || { warn "ttf-apple-emoji not installed"; return; }
    as_user mkdir -p "$home/.local/share/fonts"
    as_user cp "$src"/*.ttf "$home/.local/share/fonts/apple-color-emoji.ttf"
    as_user fc-cache -f >/dev/null
}

# On this setup GTK reads its theme from the portal, which reads dconf, so
# settings.ini is not enough.
step_gsettings() {
    log "Setting GTK interface settings"
    as_user dbus-run-session sh -c '
        s=org.gnome.desktop.interface
        gsettings set $s color-scheme prefer-dark
        gsettings set $s icon-theme WhiteSur-dark
        gsettings set $s cursor-theme WhiteSur-cursors
        gsettings set $s cursor-size 24
    '
}

step_eww_state() {
    log "Building eww-state"
    # A dev-dependency of its tests, but cargo resolves the whole workspace
    # before it builds anything, so a release build needs it beside wayland too.
    clone "$EVAL_REPO" "$gh/eval"
    as_user cargo build -q --release --manifest-path "$wayland/eww-state/Cargo.toml"
    as_user install -m755 "$wayland/eww-state/target/release/eww-state" "$home/.local/bin/eww-state"
}

step_hyprbars() {
    log "Building the hyprbars fork"
    clone "$HYPRBARS_REPO" "$gh/hyprland-plugins"
    as_user "$wayland/.config/hypr/scripts/hyprbars-build.sh" --update ||
        warn "hyprbars did not build; title bars will be missing until it does"
}

# Firefox only creates its profile on first launch, so this step is a no-op
# until then; rerun it as ./install.sh firefox.
step_firefox() {
    # A profile is a folder with a prefs.js, which Firefox writes on exit. A new
    # machine has exactly one. More means a profile reset or a change of Firefox
    # package left others behind, and nothing on disk says plainly which one is
    # in use (Firefox keys that on a hash of its install path), so the choice is
    # left to the person rather than guessed. Only one of the two places exists;
    # `|| true` keeps pipefail from ending the script on the other.
    local profiles n
    profiles="$(ls -d "$home"/.config/mozilla/firefox/*/prefs.js \
        "$home"/.mozilla/firefox/*/prefs.js 2>/dev/null || true)"
    n="$(printf '%s' "$profiles" | grep -c . || true)"
    if [ "$n" -eq 0 ]; then
        warn "no Firefox profile yet: launch Firefox once, then run ./install.sh firefox"
        return
    fi
    if [ "$n" -gt 1 ]; then
        warn "several Firefox profiles; link user.js and chrome/ into the one you use:"
        printf '%s\n' "$profiles" | sed 's|/prefs.js$||; s|^|    |' >&2
        return
    fi
    local profile="${profiles%/prefs.js}"
    log "Linking Firefox user.js and chrome/ into $profile"
    link "$home/.config/firefox/user.js" "$profile/user.js"
    link "$home/.config/firefox/chrome" "$profile/chrome"
}

step_shell() {
    log "Making zsh the login shell"
    chsh -s /bin/zsh "$name" >/dev/null
}

step_nobeep() {
    rmmod pcspkr 2>/dev/null || true
    echo 'blacklist pcspkr' >/etc/modprobe.d/nobeep.conf
}

[ "$(id -u)" = 0 ] || die "run as root"

if [ $# -eq 0 ]; then
    set -- $STEPS
fi
for s in "$@"; do
    case " $STEPS " in *" $s "*) ;; *) die "unknown step '$s' (steps: $STEPS)" ;; esac
done

ask_user
grant_nopasswd
for s in "$@"; do
    "step_$s"
done

log "Done. Log in on tty1 to start Hyprland."
warn "not covered: whisper model (~/.local/share/whisper/), ~/.local/bin tools (node, stripe, vpn), ssh/gpg keys"
