-- Auto-start config
-- Rice Shell and hypridle follow the graphical-session.target owned by UWSM.

hl.on("hyprland.start", function ()
    hl.exec_cmd("dbus-update-activation-environment --systemd --all")
    hl.exec_cmd('bash "${XDG_CONFIG_HOME:-$HOME/.config}/hypr/scripts/start-rice-shell.sh" session')
    hl.exec_cmd("pgrep -x fcitx5 >/dev/null || fcitx5 -d")
    hl.exec_cmd('bash "${XDG_CONFIG_HOME:-$HOME/.config}/hypr/scripts/laptop-session.sh"')
    hl.exec_cmd('backend="${RICE_BACKEND_DIR:-$HOME/.local/lib/rice-shell/rust-backends}/rice-clipboard"; if [ "${RICE_RUST_BACKENDS:-1}" = 1 ] && [ -x "$backend" ]; then exec systemd-run --user --quiet --collect --unit=rice-clipboard-rust.service --service-type=exec --property=PartOf=graphical-session.target --property=Restart=on-failure --property=RestartSec=3s -- "$backend" capture-watch; else exec systemd-run --user --quiet --collect --unit=rice-clipboard-python.service --service-type=exec --property=PartOf=graphical-session.target --property=Restart=on-failure --property=RestartSec=3s -- python3 -S "${XDG_CONFIG_HOME:-$HOME/.config}/quickshell/clipboard-history/clipboard.py" capture-watch; fi')
    hl.exec_cmd('bash "${XDG_CONFIG_HOME:-$HOME/.config}/hypr/scripts/start-rice-shell.sh" lock')
end)
