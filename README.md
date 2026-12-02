# wayland-install

Installs the Hyprland + eww desktop from
[llGaetanll/wayland](https://github.com/llGaetanll/wayland) on a fresh Artix
(runit) install.

```
git clone https://github.com/llGaetanll/wayland-install
cd wayland-install
sudo ./install.sh
```

Steps can be run on their own, e.g. `sudo ./install.sh dotfiles fonts`:

| step        | does                                                          |
|-------------|---------------------------------------------------------------|
| `pacman`    | Color, ParallelDownloads, Arch `[extra]` repo, MAKEFLAGS        |
| `sudo`      | lets `wheel` use sudo                                         |
| `user`      | creates the user if missing                                   |
| `paru`      | installs paru                                                 |
| `progs`     | installs everything in `progs.tsv`                            |
| `hardware`  | NVIDIA: enables `nvidia_drm` modesetting (driver installed by hand) |
| `services`  | adds the user to its groups, enables the runit services       |
| `dotfiles`  | clones `wayland` to `~/files/github/wayland`, symlinks it in  |
| `nvim`      | clones `nvim-lite` and links it to `~/.config/nvim`           |
| `fonts`     | installs the renamed emoji font `fonts.conf` expects          |
| `gsettings` | dark scheme, WhiteSur icons and cursors                       |
| `eww_state` | builds eww-state into `~/.local/bin`                          |
| `hyprbars`  | clones and builds the hyprbars fork                           |
| `firefox`   | links `user.js` and `chrome/` (needs Firefox to have run once) |
| `shell`     | sets zsh as the login shell                                   |
| `nobeep`    | blacklists `pcspkr`                                           |

Not covered: wallpapers (gitignored in `wayland`), whisper models, ssh/gpg keys,
and the hand-installed tools in `~/.local/bin`.
