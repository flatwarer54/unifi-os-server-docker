# Security

Only the latest release is maintained.

Report problems in this repository's scripts or Compose file privately to the owner, not in
an issue. Report problems in the image to
[lemker](https://github.com/lemker/unifi-os-server) and in UniFi itself to
[Ubiquiti](https://www.ui.com/security).

Running it safely:

- Finish the first-run setup straight after installing. Until then, anyone who can open the
  web UI can claim the console.
- Do not expose ports 11443 or 8080 to the internet without a firewall rule or VPN.
- `.env` and the data folder hold your settings and credentials. Git ignores `.env`; keep
  backups private too.
