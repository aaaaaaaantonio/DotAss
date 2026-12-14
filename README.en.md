# DotAss

[Русский](README.md) · **English** · `v0.007`

DotAss is an interactive terminal menu for administering Linux servers. Check CPU, RAM and disk usage, inspect logs, manage Remnawave nodes and run tasks on remote servers over SSH with Skynet.

## Install or migrate

Use a Debian or Ubuntu server with Bash, curl, tar, awk, GNU coreutils and flock (util-linux). Review the [installer](install.sh) before running it as root. The installer downloads the current main branch.

```bash
curl -fsSL https://raw.githubusercontent.com/aaaaaaaantonio/DotAss/main/install.sh -o install.sh &&
sudo bash install.sh
```

If you already use DotAss v0.001 or Reshala, run the same command without uninstalling. Back up your server first. DotAss keeps the previous installation in /opt/.dotass.XXXXXXXX/previous and imports supported settings. Review custom plugins and configuration manually. [Migration and rollback guide in Russian](docs/dotass-migration.md).

## Run

```bash
dotass --version
dotass
```

The menu uses sudo when run by a regular user. Press **q** to quit. Press **U** at any time to check GitHub again. Installation requires confirmation. New installations only create the dotass command.

Press **?** for the command guide. The menu switches to two columns at 68 characters. Run `sudo env NO_COLOR=1 dotass` for monochrome output.

Press **R** to refresh dashboard metrics. IP, country and provider are cached for five minutes and ping for 15 seconds. If the lookup fails, DotAss keeps the previous values and retries after 30 seconds.

## Security in v0.003

Verify the SSH fingerprint with the server administrator on first connection. Move any saved Skynet passwords to a password manager before confirming removal. The installer uses the GitHub API to select a commit before downloading the archive. [Security review in Russian](docs/security-v0.003.md).

## Modules

- **Dashboard** — resource usage, network status and widgets.
- **Skynet** — SSH connections, agent deployment and group tasks.
- **Remnawave and Bedolaga** — panel, node and bot management.
- **Security** — firewall rules, Fail2ban, backups and logs.

## Development

Run `bash tests/migration.sh` as a regular user from the repository root. Tests use a temporary directory and a local archive.

[Contributing](CONTRIBUTING.md) · [Security](SECURITY.md)

DotAss is an independent fork of [Reshala by DonMatteoVPN](https://github.com/DonMatteoVPN/Reshala-Remnawave-Bedolaga).
