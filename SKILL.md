---
name: devtunnel-ssh-jump
description: Configure Microsoft Dev Tunnels as a private console-only SSH transport to an intermediate gateway, then reach a second SSH host through that gateway.
---

# Dev Tunnel SSH jump workflow

Use this skill when a user wants to reach an SSH host through a remote gateway using Microsoft Dev Tunnels, without opening the full VS Code interface.

## Architecture

The intended path is:

```text
local SSH client -> Dev Tunnel -> gateway sshd -> target host
```

Use the `devtunnel` CLI for this. `code tunnel` hosts a VS Code Server and is not a general-purpose console SSH client.

## Identities and prerequisites

- The gateway must be able to reach the target:

  ```bash
  ssh target-host
  ```

- The gateway must have an SSH server listening on port 22, or on the port selected below.
- Install `devtunnel` on both the gateway and the local machine.
- Log in to `devtunnel` with the same account on both machines. GitHub or Microsoft login authenticates tunnel ownership; it is not an SSH username.
- `gateway-user` means the Unix account on the gateway. Determine it on the gateway with:

  ```bash
  whoami
  ```

- `target-user` means the Unix account on the target host and may be different from `gateway-user`.

## Installation

Official macOS options:

```bash
brew install --cask devtunnel
```

For Linux or macOS, the official installer is:

```bash
curl -sL https://aka.ms/DevTunnelCliInstall | bash
exec "$SHELL" -l
devtunnel --version
```

If the Linux installer fails because an unrelated APT repository is broken, do not assume the tunnel is at fault. Either fix or disable that repository with the user's approval, or install the Linux x64 binary locally:

```bash
mkdir -p "$HOME/.local/bin"
curl -L https://aka.ms/TunnelsCliDownload/linux-x64 -o "$HOME/.local/bin/devtunnel"
chmod +x "$HOME/.local/bin/devtunnel"
export PATH="$HOME/.local/bin:$PATH"
devtunnel --version
```

Use the Linux binary only on an x86_64 Linux host; select the appropriate official package for other architectures.

## Create and host the tunnel

Run these commands on the gateway. Use `-g -d` for GitHub device-code login; use `-d` for Microsoft device-code login instead.

```bash
devtunnel user login -g -d
devtunnel create gateway-ssh
devtunnel port create gateway-ssh -p 22 --protocol auto
```

Create the tunnel and port only once. If the tunnel already exists, skip those
two commands. On a Linux gateway, install the repository's systemd user service
using the exact tunnel ID from `devtunnel list`:

```bash
devtunnel list
bash install-host-service.sh gateway-ssh.euw
```

The service restarts the host when the process exits and recycles the session
every 20 hours to obtain a fresh host token before its documented 24-hour
lifetime. Check status and logs with:

```bash
systemctl --user status devtunnel-host@gateway-ssh.euw.service
journalctl --user -u devtunnel-host@gateway-ssh.euw.service -f
```

Enable user lingering with `sudo loginctl enable-linger "$USER"` if the service
must start at boot before an interactive login. The Dev Tunnel user login can
still expire or be revoked. Reauthenticate as the same user and restart the
service when that happens:

```bash
devtunnel user login -g -d
systemctl --user restart devtunnel-host@gateway-ssh.euw.service
```

The tunnel is private by default; do not enable anonymous access unless that
is explicitly required.

If the tunnel already exists, skip `create` and `port create`. Use the exact tunnel ID from `devtunnel list` when installing the service. Without systemd, run `devtunnel host TUNNEL_ID` manually and keep that process running.

## Connect locally

On the local machine, authenticate once with the same Dev Tunnel account and start the local port forward:

```bash
devtunnel user login -g -d
devtunnel connect gateway-ssh
```

The command prints a local port, for example `127.0.0.1:2201`. Keep this process running. Use the printed port rather than assuming it is always `2201`.

The repository also contains [connect-gateway-ssh.sh](connect-gateway-ssh.sh), which starts `devtunnel connect gateway-ssh`, detects the assigned local port, and updates an existing SSH config block without changing its `Host` name:

```bash
chmod +x connect-gateway-ssh.sh
./connect-gateway-ssh.sh dev-gateway gateway-user
```

If the exact `Host` block already exists, the script preserves its other options and replaces only its `Port` lines. If it does not exist, the script creates it and requires the gateway username as the second argument. Stop the script with `Ctrl-C` when finished; the SSH config retains the last assigned port, so rerun the script whenever the Dev Tunnel assigns a new one.

First test SSH access to the gateway:

```bash
ssh -p 2201 gateway-user@127.0.0.1
```

Replace `2201` with the port printed by `devtunnel connect`, and replace `gateway-user` with the result of `whoami` on the gateway.

## Jump directly to the target host

If the target host is a real hostname or address reachable from the gateway, and the local SSH client has credentials for both hosts, use OpenSSH ProxyJump:

```bash
ssh -J gateway-user@127.0.0.1:2201 target-user@target-host
```

For repeated use, add a local `~/.ssh/config` entry:

```sshconfig
Host dev-gateway
    HostName 127.0.0.1
    Port 2201
    User gateway-user

Host target-via-tunnel
    HostName target-host
    User target-user
    ProxyJump dev-gateway
```

Then connect with:

```bash
ssh -tt target-via-tunnel
```

If the target is only an SSH alias defined in the gateway's `~/.ssh/config`, local ProxyJump cannot use that alias automatically. Run the second SSH client on the gateway instead:

```bash
ssh -tt -p 2201 gateway-user@127.0.0.1 'ssh -tt target-host'
```

That variant uses the gateway's keys and SSH configuration for the target host.

## Password prompts

Dev Tunnel login and SSH login are separate. A password prompt from:

```bash
ssh -p 2201 gateway-user@127.0.0.1
```

means that the tunnel reached the gateway's SSH server, but SSH key authentication was not used or was rejected. It is not asking for the GitHub username or Dev Tunnel password.

Install the local public key on the gateway once:

```bash
ssh-copy-id -p 2201 gateway-user@127.0.0.1
```

On macOS, if `ssh-copy-id` is unavailable, use the following and enter the gateway password once:

```bash
cat ~/.ssh/id_ed25519.pub | ssh -p 2201 gateway-user@127.0.0.1 \
  'mkdir -p ~/.ssh && chmod 700 ~/.ssh && cat >> ~/.ssh/authorized_keys && chmod 600 ~/.ssh/authorized_keys'
```

The final target connection also needs valid credentials. With ProxyJump, the local SSH client normally needs a key/configuration for the target; with the nested SSH variant, the gateway's SSH credentials are used.

## Troubleshooting

- Confirm the gateway can reach the target with `ssh target-host`.
- On a systemd-managed Linux gateway, inspect `systemctl --user status devtunnel-host@TUNNEL_ID.service` and `journalctl --user -u devtunnel-host@TUNNEL_ID.service`.
- Confirm `devtunnel host TUNNEL_ID` is still running if using a manual host process.
- Confirm `devtunnel connect gateway-ssh` is still running locally and use its actual local port.
- Use `ssh -vvv -p PORT gateway-user@127.0.0.1` to distinguish tunnel/port failures from SSH authentication failures.
- If the gateway SSH server is not on port 22, forward its actual port with `devtunnel port create gateway-ssh -p PORT`.

## Official references

- [Dev Tunnels getting started](https://learn.microsoft.com/en-us/azure/developer/dev-tunnels/get-started)
- [Dev Tunnels CLI commands](https://learn.microsoft.com/en-us/azure/developer/dev-tunnels/cli-commands)
- [Dev Tunnels security](https://learn.microsoft.com/en-us/azure/developer/dev-tunnels/security)
- [VS Code Remote Tunnels](https://code.visualstudio.com/docs/remote/tunnels)
