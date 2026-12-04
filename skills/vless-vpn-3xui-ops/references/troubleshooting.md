# Troubleshooting

| Symptom | Likely cause | Check (read-only first) | Fix |
|---|---|---|---|
| `TUNNEL=DOWN` | no tunnel, wrong local port | `scripts/tunnel.sh check` | `ops.py connect --open`, or the setup skill's `ssh-tunnel-panel.sh` |
| tunnel up, every call 404 | wrong `PANEL_BASE_PATH`, or not logged in (3x-ui hides the API with 404) | `curl -s -o /dev/null -w '%{http_code}' http://127.0.0.1:2053/<path>/csrf-token` should be 200 | fix the path from `install-result.env`; check the token |
| `403` on `/login` | CSRF token missing | client version | use this skill's client (fetches `/csrf-token` first) |
| `403 ... not permitted` | monitor token used for a write | card's Credential line | set `XUI_API_TOKEN` (admin scope) |
| ssh `Permission denied (publickey)` / `Host key verification failed` | BatchMode, key not loaded / unknown host | `ssh -o BatchMode=yes $VPS_SSH true` | `ssh-add`, connect once by hand to accept the host key |
| `panel_listen=needs-sudo` / `sudo: a password is required` | no passwordless sudo | — | run the printed command yourself in an SSH session |
| `panel_listen=0.0.0.0` (or empty) | panel listens on all interfaces | `ops.py connect` | `ops.py rebind-localhost` (dry run first) |
| xray `state=error` after a routing change | bad template | `ops.py status`, panel → Xray logs (`GET /panel/api/xray/getXrayResult`) | `ops.py rollback --snapshot <the snapshot the change printed>` |
| clients connect but nothing loads, no error | stale link after rotate/inbound edit (Reality forwards bad clients to the donor) | `ops.py users link NAME` and compare `pbk`/`sid`/`sni` | re-import the new link |
| user can't connect, others can | disabled, over cap, expired | `ops.py users list` | `users set --cap/--expires`, or `users reset-traffic` |
| `users enable` says still off | exhausted or expired users stay disabled | `users list` | raise cap/expiry first |
| egress via proxy same as direct | proxy outbound not first, or rule sends it `direct` | `ops.py routing list`, `ops.py drift` | setup skill's `add-proxy-outbound.py` |
| egress via proxy fails | proxy down / creds wrong / provider IP blocked | `ops.py status` step 6 | check with the provider; temporary: remove the proxy outbound in the panel UI |
| `openrouter.ai` blocked over the proxy | provider blocks the ISP IP | `ops.py routing probe` | `ops.py routing add domain:openrouter.ai direct` |
| `routeTest` errors | Xray core not running | `status` | fix Xray first |
| camouflage check: certificate mismatch | wrong SNI/target, donor changed | `openssl s_client` line in the card | `ops.py rotate --sni <new donor>` (scans it first) |
| plan id mismatch (exit 3) | state or args changed since the dry run | — | re-run the dry run, show the new card, get a new go |
| upgrade: panel doesn't come back | update.sh failed midway | `ssh $VPS_SSH 'sudo systemctl status x-ui; sudo journalctl -u x-ui -n 50'` | re-run `update.sh` for the OLD tag, then `backup restore` the pre-upgrade backup |
| streaming works, browsing hangs / is very slow ("selective" disconnects, looks like a weak VM) | ISP/TSPU 6–16 KB DPI throttle on the VM's IP or subnet (lets TLS handshake through, then drops new flows) | check VM CPU/RAM/credits first, then inspect `ss -tin '( sport = :443 )'` (inside container netns if Docker). Signature: 1 long stream transfers tens of MB while 60–70% of new flows stall at `bytes_acked` ~6–16 KB and retransmit a small (~630 B) packet 4–8× in `CLOSING`/`LAST-ACK` (small packet drop rules out MTU and VM load) | test another port/SNI (e.g. `8443` + `learn.microsoft.com`); if the exact same 6–16 KB stall repeats, the IP itself is throttled → `ops.py cloud rotate-ip` (or move off throttled hyperscaler IP ranges) |
| WARP WireGuard outbound fails in Docker (`Using kernel TUN.` spam) | `noKernelTun: false` in Xray `warp` outbound when `/dev/net/tun` is not mounted in the container | check `ls /dev/net/tun` and `ip link show` inside container + Xray logs | set `"noKernelTun": true` on the `warp` outbound in Xray settings and restart Xray |
| WARP WireGuard fails with `sendto: network is unreachable` to IPv6 `:2408` | `domainStrategy: "ForceIP"` resolved `engage.cloudflareclient.com` to IPv6 inside an IPv4-only Docker bridge | temporary `loglevel: "info"` in Xray config, watch `3xui.log` | set `"domainStrategy": "ForceIPv4"` (and/or IPv4 peer endpoint `162.159.192.1:2408`) on the `warp` outbound |
| panel shows `ERR_SSL_PROTOCOL_ERROR` after Docker container recreate | panel self-signed certs (`/public.key`, `/private.key`) lived in the container's ephemeral layer instead of the mounted `/cert` volume, so 3x-ui fell back to HTTP | `docker logs <cid> \| head -n 30` (`Error loading certificates: open /public.key`) and `docker inspect` mounts | store certs in the persistent `/cert` mount (`/root/cert/public.key`, `/root/cert/private.key` in panel settings). Before recreating with `docker-compose` v1.29.2 (which hits `KeyError: 'ContainerConfig'`), always inspect live mounts (`docker inspect ... .Mounts`) so bind paths like `/db` aren't lost |
| enabled TCP BBR on host, sockets inside Docker still show `cubic` | `net.ipv4.tcp_congestion_control` is per network namespace; existing containers keep old `cubic` | `nsenter -t $(docker inspect -f '{{.State.Pid}}' <cid>) -n ss -tin '( sport = :443 )'` | recreate/restart the container after loading `tcp_bbr` (`modprobe tcp_bbr` + `/etc/modules-load.d/bbr.conf`) and applying `sysctl` on the host |
| SSH port 22 closed in Azure NSG during triage | operator closed SSH; only 443/panel open | `az network nsg list` | use `az vm run-command invoke` for read-only diagnostics (note Azure truncates stdout to the **last 4 KB**, so filter on the VM) |

Never "fix" anything by editing `config.json` or `x-ui.db` directly; see
[transport-matrix.md](transport-matrix.md).
