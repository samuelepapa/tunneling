#!/usr/bin/env bash
set -Eeuo pipefail

usage() {
    cat <<'USAGE'
Install and start the Dev Tunnel host as a systemd user service.

Usage:
  bash install-host-service.sh <tunnel-id>

Use the exact tunnel ID shown by devtunnel list.
USAGE
}

if [[ "${1:-}" == "-h" || "${1:-}" == "--help" ]]; then
    usage
    exit 0
fi

tunnel_id="${1:-}"
if [[ -z "$tunnel_id" ]]; then
    usage >&2
    exit 2
fi
if [[ ! "$tunnel_id" =~ ^[A-Za-z0-9._-]+$ ]]; then
    printf 'Error: invalid tunnel ID: %s\n' "$tunnel_id" >&2
    exit 2
fi

command -v systemctl >/dev/null 2>&1 || {
    printf 'Error: systemctl is required for the systemd user service.\n' >&2
    exit 1
}
command -v devtunnel >/dev/null 2>&1 || {
    printf 'Error: devtunnel must be on PATH before installing the service.\n' >&2
    exit 1
}

repo_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
unit_source="$repo_dir/systemd/devtunnel-host@.service"
unit_dir="${XDG_CONFIG_HOME:-$HOME/.config}/systemd/user"
unit_dest="$unit_dir/devtunnel-host@.service"

if [[ ! -r "$unit_source" ]]; then
    printf 'Error: service template not found: %s\n' "$unit_source" >&2
    exit 1
fi

install -d -m 755 "$unit_dir"
install -m 644 "$unit_source" "$unit_dest"
systemctl --user daemon-reload
systemctl --user enable --now "devtunnel-host@${tunnel_id}.service"

printf 'Enabled devtunnel-host@%s.service.\n' "$tunnel_id"
printf 'View status: systemctl --user status devtunnel-host@%s.service\n' "$tunnel_id"
printf 'View logs:   journalctl --user -u devtunnel-host@%s.service -f\n' "$tunnel_id"

if command -v loginctl >/dev/null 2>&1; then
    linger="$(loginctl show-user "$USER" --property=Linger --value 2>/dev/null || true)"
    if [[ "$linger" != "yes" ]]; then
        printf '\nTo start the service at boot before you log in, enable user lingering:\n'
        printf '  sudo loginctl enable-linger %q\n' "$USER"
    fi
fi
