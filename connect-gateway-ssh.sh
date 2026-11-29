#!/usr/bin/env bash
set -Eeuo pipefail

# Start a local Dev Tunnel SSH forward and keep the local SSH config in sync.
#
# Usage:
#   ./connect-gateway-ssh.sh [ssh-config-host-alias] [gateway-user]
#
# The default alias is "dev-gateway". Pass the existing Host name if it has
# another name, for example:
#   ./connect-gateway-ssh.sh dev-gateway gateway-user

TUNNEL_ID="${TUNNEL_ID:-gateway-ssh}"
SSH_CONFIG="${SSH_CONFIG:-${HOME}/.ssh/config}"
SSH_ALIAS="${1:-${SSH_ALIAS:-dev-gateway}}"
GATEWAY_USER="${2:-${GATEWAY_USER:-}}"

die() {
    printf 'Error: %s\n' "$*" >&2
    exit 1
}

usage() {
    sed -n '1,14p' "$0"
}

if [[ "${1:-}" == '-h' || "${1:-}" == '--help' ]]; then
    usage
    exit 0
fi

[[ "$SSH_ALIAS" =~ ^[A-Za-z0-9._-]+$ ]] || \
    die "SSH host alias must contain only letters, digits, '.', '_' or '-'."

if [[ "$GATEWAY_USER" == *$'\n'* || "$GATEWAY_USER" == *$'\r'* ]]; then
    die "Gateway username must not contain line breaks."
fi

command -v devtunnel >/dev/null 2>&1 || \
    die "devtunnel is not on PATH."

umask 077
mkdir -p "$(dirname "$SSH_CONFIG")"
chmod 700 "$(dirname "$SSH_CONFIG")"

runtime_dir="$(mktemp -d "${TMPDIR:-/tmp}/devtunnel-ssh.XXXXXX")"

connect_pid=''
tee_pid=''
config_tmp=''

cleanup() {
    if [[ -n "$connect_pid" ]] && kill -0 "$connect_pid" 2>/dev/null; then
        kill "$connect_pid" 2>/dev/null || true
    fi
    if [[ -n "$tee_pid" ]] && kill -0 "$tee_pid" 2>/dev/null; then
        kill "$tee_pid" 2>/dev/null || true
    fi
    wait "$connect_pid" 2>/dev/null || true
    wait "$tee_pid" 2>/dev/null || true
    if [[ -n "$config_tmp" && -e "$config_tmp" ]]; then
        rm -f "$config_tmp"
    fi
    rm -rf "$runtime_dir"
}

trap cleanup EXIT
trap 'exit 130' INT TERM

local_port=''
retry_delay=5
attempt=0
while [[ -z "$local_port" ]]; do
    attempt=$((attempt + 1))
    log_file="$runtime_dir/connect-${attempt}.log"
    fifo="$runtime_dir/connect-${attempt}.fifo"
    mkfifo "$fifo"

    # tee keeps output visible and captures it so rate-limit failures can be
    # retried without hiding other connection errors.
    tee "$log_file" < "$fifo" &
    tee_pid=$!
    devtunnel connect "$TUNNEL_ID" > "$fifo" 2>&1 &
    connect_pid=$!

    while [[ -z "$local_port" ]]; do
        if [[ -s "$log_file" ]]; then
            forwarding="$(grep -Eo '(127\.0\.0\.1|localhost|\[::1\]):[0-9]{1,5}' "$log_file" \
                | head -n 1 || true)"
            if [[ "$forwarding" =~ :([0-9]+)$ ]]; then
                local_port="${BASH_REMATCH[1]}"
            fi
        fi

        [[ -n "$local_port" ]] && break
        kill -0 "$connect_pid" 2>/dev/null || break
        sleep 0.1
    done

    [[ -n "$local_port" ]] && break

    if wait "$connect_pid"; then
        connect_status=0
    else
        connect_status=$?
    fi
    wait "$tee_pid" 2>/dev/null || true
    connect_pid=''
    tee_pid=''

    if grep -Eiq '429|rate limit exceeded|too many requests' "$log_file"; then
        printf 'Dev Tunnel relay is rate-limiting the connection; retrying in %s seconds. Press Ctrl-C to stop.\n' \
            "$retry_delay" >&2
        sleep "$retry_delay"
        if (( retry_delay < 60 )); then
            retry_delay=$((retry_delay * 2))
            if (( retry_delay > 60 )); then
                retry_delay=60
            fi
        fi
        continue
    fi

    die "devtunnel connect exited with status $connect_status before reporting a local port. See output above."
done

config_tmp="$(mktemp "${SSH_CONFIG}.tmp.XXXXXX")"

if [[ -f "$SSH_CONFIG" ]]; then
    config_backup="$(mktemp "${SSH_CONFIG}.bak.XXXXXX")"
    cp -p "$SSH_CONFIG" "$config_backup"
fi

# Replace only an exact `Host ALIAS` block. Other SSH config entries are left
# untouched. Existing options in the block are preserved; every old Port line
# in that block is replaced by the current Dev Tunnel port.
if [[ -f "$SSH_CONFIG" ]] && awk -v alias="$SSH_ALIAS" '
    function is_host(line) {
        return line ~ /^[[:space:]]*[Hh][Oo][Ss][Tt][[:space:]]+/
    }
    function is_exact_host(line, rest, n, parts) {
        if (!is_host(line)) return 0
        rest = line
        sub(/^[[:space:]]*[Hh][Oo][Ss][Tt][[:space:]]+/, "", rest)
        gsub(/[[:space:]]+$/, "", rest)
        n = split(rest, parts, /[[:space:]]+/)
        return n == 1 && parts[1] == alias
    }
    is_exact_host($0) { found = 1 }
    END { exit(found ? 0 : 1) }
' "$SSH_CONFIG"; then
    awk -v alias="$SSH_ALIAS" -v port="$local_port" '
        function is_host(line) {
            return line ~ /^[[:space:]]*[Hh][Oo][Ss][Tt][[:space:]]+/
        }
        function is_exact_host(line, rest, n, parts) {
            if (!is_host(line)) return 0
            rest = line
            sub(/^[[:space:]]*[Hh][Oo][Ss][Tt][[:space:]]+/, "", rest)
            gsub(/[[:space:]]+$/, "", rest)
            n = split(rest, parts, /[[:space:]]+/)
            return n == 1 && parts[1] == alias
        }
        {
            if (is_host($0)) {
                in_target = is_exact_host($0)
                if (in_target) {
                    found = 1
                    print $0
                    print "    Port " port
                    next
                }
            }

            if (in_target && $0 ~ /^[[:space:]]*[Pp][Oo][Rr][Tt][[:space:]]+/) next
            print $0
        }
        END { exit(found ? 0 : 1) }
    ' "$SSH_CONFIG" > "$config_tmp" || die "Could not update $SSH_CONFIG."
else
    [[ -n "$GATEWAY_USER" ]] || \
        die "No exact Host $SSH_ALIAS entry exists. Supply the gateway user as the second argument."

    if [[ -f "$SSH_CONFIG" ]]; then
        awk '{ print }' "$SSH_CONFIG" > "$config_tmp"
        printf '\n' >> "$config_tmp"
    fi
    printf 'Host %s\n    HostName 127.0.0.1\n    Port %s\n    User %s\n' \
        "$SSH_ALIAS" "$local_port" "$GATEWAY_USER" >> "$config_tmp"
fi

mv "$config_tmp" "$SSH_CONFIG"
chmod 600 "$SSH_CONFIG"

printf '\nUpdated %s: Host %s now uses port %s.\n' \
    "$SSH_CONFIG" "$SSH_ALIAS" "$local_port"
if [[ -n "${config_backup:-}" ]]; then
    printf 'Backup: %s\n' "$config_backup"
fi
printf 'Use: ssh %s\n' "$SSH_ALIAS"
printf 'The tunnel remains active until this script is stopped with Ctrl-C.\n\n'

wait "$connect_pid"
