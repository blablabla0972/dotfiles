.pragma library

// Type=exec acknowledges execve. A failed registration falls back to a
// detached Popen, which also reports execve errors before returning.
function launchContext(app, terminal, home) {
    if (!app || !app.command || app.command.length === 0) return null;
    var command = Array.from(app.command);
    if (app.runInTerminal)
        command = [(terminal || "").trim() || "alacritty", "-e"].concat(command);
    return {
        command: ["sh", "-c",
            'command -v "$1" >/dev/null 2>&1 || exit 127; '
            + (app.runInTerminal ? 'command -v "$3" >/dev/null 2>&1 || exit 127; ' : "")
            + 'timeout -k 1 5 systemd-run --user --quiet --collect --slice=app.slice --service-type=exec --expand-environment=no '
            + '--property=ExitType=cgroup --property=OOMPolicy=continue '
            + '--working-directory="$PWD" -- "$@"; rc=$?; '
            + 'case $rc in 0|124|137) exit "$rc";; esac; '
            + 'exec python3 -ISc \'import subprocess,sys; subprocess.Popen(sys.argv[1:], start_new_session=True)\' "$@"',
            "rice-launch"].concat(command),
        workingDirectory: app.workingDirectory || home
    };
}
