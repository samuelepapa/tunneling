# Dev Tunnel SSH jump

Use a private [Microsoft Dev Tunnel](https://learn.microsoft.com/en-us/azure/developer/dev-tunnels/overview) as a local SSH transport to a gateway, then optionally reach a second SSH host through that gateway.

```text
local SSH client -> Dev Tunnel -> gateway sshd -> target host
```

## Requirements

- Bash and OpenSSH on the local machine
- The `devtunnel` CLI on the local machine and gateway
- A Dev Tunnel account available on both machines
- An SSH server on the gateway
- The gateway must be able to reach the target host, if using the jump workflow

## Install `devtunnel` on both nodes

Install the CLI on the remote gateway and on the local machine. Run the
installation command appropriate for each operating system, then verify that
the command is available:

macOS with Homebrew:

```bash
brew install --cask devtunnel
devtunnel --version
```

Linux (x64):

```bash
curl -sL https://aka.ms/DevTunnelCliInstall | bash
exec "$SHELL" -l
devtunnel --version
```

Windows with WinGet:

```powershell
winget install Microsoft.devtunnel
devtunnel --version
```

The helper script in this repository requires Bash and OpenSSH, so use it from
macOS, Linux, or a compatible WSL/Git Bash environment. For other CPU
architectures, use the official [Dev Tunnel CLI downloads](https://learn.microsoft.com/en-us/azure/developer/dev-tunnels/get-started).

Authenticate the CLI on both nodes with the same Microsoft, Microsoft Entra,
or GitHub account. The `-g -d` form below uses GitHub device-code login; use
`devtunnel user login -d` for Microsoft login instead:

```bash
devtunnel user login -g -d
devtunnel user show
```

Private tunnels are restricted to the authenticated account by default. Dev
Tunnel authentication is separate from SSH authentication: the account above
authorizes tunnel access, while the gateway's Unix username and SSH keys or
password authenticate the SSH session.

## Quick start

### Remote gateway

Run the following on the remote gateway to create the tunnel and SSH port
once. Then use the systemd setup below to host it automatically:

```bash
devtunnel create gateway-ssh
devtunnel port create gateway-ssh -p 22 --protocol auto
```

The gateway must have an SSH server listening on port 22. If SSH listens on a
different port, use that port in `devtunnel port create`, for example
`devtunnel port create gateway-ssh -p 2222 --protocol auto`.

### Keep the host running with systemd (Linux gateway)

Authenticate `devtunnel` on the gateway first. Then install and start a
systemd user service using the exact tunnel ID printed by `devtunnel list`:

```bash
devtunnel user login -g -d
devtunnel list
bash install-host-service.sh gateway-ssh.euw  # replace with the tunnel ID from the list
```

The service starts with the user manager, restarts if the host process exits,
and deliberately starts a fresh host session every 20 hours. This recycles its
tunnel access token before the documented 24-hour token lifetime. Check it with:

```bash
systemctl --user status devtunnel-host@gateway-ssh.euw.service
journalctl --user -u devtunnel-host@gateway-ssh.euw.service -f
```

To start the service automatically at machine boot before the user logs in,
enable lingering for that user:

```bash
sudo loginctl enable-linger "$USER"
```

Dev Tunnel's user login is still required to refresh host tokens. If that login
expires or is revoked, authenticate again as the same user and restart the
service:

```bash
devtunnel user login -g -d
systemctl --user restart devtunnel-host@gateway-ssh.euw.service
```

### Local machine

Run this on the local machine after the gateway is hosting the tunnel:

```bash
chmod +x connect-gateway-ssh.sh
./connect-gateway-ssh.sh dev-gateway gateway-user
```

Add `--verbose` to show timestamped connection attempts, wait times, and retry backoff. The same mode can be enabled with `TUNNEL_VERBOSE=1`.

The helper detects the local port assigned by Dev Tunnel and updates the exact `Host dev-gateway` block in `~/.ssh/config`. It preserves other SSH configuration and keeps the tunnel running until you stop it with `Ctrl-C`.

Connect to the gateway with:

```bash
ssh dev-gateway
```

For a direct jump to a target host reachable from the gateway, add an entry like this to `~/.ssh/config`:

```sshconfig
Host target-via-tunnel
    HostName target-host
    User target-user
    ProxyJump dev-gateway
```

Then run:

```bash
ssh -tt target-via-tunnel
```

If the target is only an SSH alias on the gateway, use the gateway's SSH configuration instead:

```bash
ssh -tt dev-gateway 'ssh -tt target-host'
```

## Configuration

The helper accepts these optional environment variables:

- `TUNNEL_ID`: tunnel to connect to; defaults to `gateway-ssh`
- `SSH_CONFIG`: SSH config file to update; defaults to `~/.ssh/config`
- `SSH_ALIAS`: default host alias when the first argument is omitted; defaults to `dev-gateway`
- `GATEWAY_USER`: gateway username when the second argument is omitted

Example using a separate SSH config for testing:

```bash
SSH_CONFIG="$PWD/.tmp/ssh-config" \
  ./connect-gateway-ssh.sh dev-gateway gateway-user
```

## Security notes

- Dev Tunnels are private by default; do not enable anonymous access unless it is explicitly required.
- Dev Tunnel authentication and SSH authentication are separate.
- The helper writes only the selected `Host` block and creates a mode-600 SSH config file.
- Keep SSH private keys, tokens, and local configuration outside this repository.

See [SKILL.md](SKILL.md) for the detailed setup, authentication, password, and troubleshooting guidance.

## References

- [Dev Tunnels getting started](https://learn.microsoft.com/en-us/azure/developer/dev-tunnels/get-started)
- [Dev Tunnels CLI commands](https://learn.microsoft.com/en-us/azure/developer/dev-tunnels/cli-commands)
- [Dev Tunnels security](https://learn.microsoft.com/en-us/azure/developer/dev-tunnels/security)
