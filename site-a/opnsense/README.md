# OPNsense A — VM, install, console and GUI

Site A values for this laptop's LAN (`192.168.0.0/24`):

| Item | Value |
|---|---|
| WAN (`em0`, bridged on the host NIC) | `192.168.0.11/24`, gateway `192.168.0.1` |
| LAN (`em1`, internal network `siteA-lan`) | `10.0.2.1/24`, no DHCP |
| GUI | `https://10.0.2.1/`, user `root` |
| Peer firewall (Site B) | `192.168.0.50` |
| Remote LAN (Site B) | `10.15.15.0/24` |

OPNsense's `serial`/`vga` images are **installers** (live systems), not
pre-installed disks: the installer must write the system to a second disk.
`create-vm.sh` therefore creates two disks, and UEFI is mandatory (the image
is GPT with an EFI System Partition; legacy BIOS crashes with `BTX halted`).

## 1. Create the installer VM

```bash
cd site-a/opnsense
./create-vm.sh                  # installer at SATA 0, empty 15 GB target at SATA 1
VBoxManage startvm sitea-opnsense --type headless
```

The script converts `/tmp/opencode/OPNsense-26.7-serial-amd64.img.bz2`, creates
the 15 GB target, two NICs (bridged + `siteA-lan`) and a serial console socket.

## 2. Install to the 15 GB target

1. At the console, the live system runs the interface wizard once:
   WAN = `em0`, LAN = `em1` (no LAGG, no VLAN), confirm.
2. At `login:`, use **`installer` / `opnsense`** (this starts the installer;
   `root` / `opnsense` gives the live console menu instead).
3. Installer screens:
   - **Install (UFS)** — UFS, GPT/UEFI
   - disk: **ada1** (15360 MB) — never `ada0`, that is the installer medium
   - swap: no prompt below 30 GB; accept the defaults
   - **Last Chance**: the default is *No*, select **Yes**
   - set the root password (this becomes the GUI password)
   - **Complete Install** → reboot
4. Power off, switch to the installed disk, boot:

   ```bash
   VBoxManage controlvm sitea-opnsense poweroff
   ./use-installed-disk.sh sitea-opnsense
   VBoxManage startvm sitea-opnsense --type headless
   ```

## 3. Console: LAN and WAN addresses

The installed system boots to a login prompt. `set-ips.py` logs in and walks
menu option 2 for both interfaces (choice `1` = LAN, `2` = WAN):

```bash
./set-ips.py --lan 10.0.2.1 --wan 192.168.0.11 --gateway 192.168.0.1
```

Check from the host: `ping 192.168.0.11` (ARP resolves; ICMP to the WAN itself
stays blocked by policy) and from a LAN VM: `ping 10.0.2.1`.

## 4. Open the GUI through the web VM

The GUI only listens on the LAN. Tunnel it through `sitea-web`:

```bash
# from site-a/ (VM SSH port 2202)
vagrant ssh sitea-web -- -L 8443:10.0.2.1:443
# then https://127.0.0.1:8443  (root + the password set in the installer)
```

## 5. WAN: accept the lab "Internet"

**Interfaces → [WAN]**: untick **Block private networks** and **Block bogon
networks**, Save/Apply. The lab WAN is `192.168.0.0/24`; on a real uplink both
stay enabled.

## 6. Publish the site — Firewall → NAT → Destination NAT → Add

| Field | Value |
|---|---|
| Interface / version / protocol | WAN / IPv4 / TCP |
| Source | any |
| Destination / port | WAN address / HTTP (80) |
| Redirect target IP / port | `10.0.2.100` / HTTP (80) |
| Filter rule association | **Pass** |

pf translates before it filters, so the rule the filter sees is already
addressed to the VIP. `Pass` writes that rule; a manual rule would target
`10.0.2.100:80`, not the WAN address.

> In OPNsense 26.7 this is the MVC page `/ui/firewall/d_nat`; the same rule was
> applied here through the MVC API (`add_rule` + `apply`) with the session CSRF
> header — see `opnsense-dnat.py`.

## 7. Firewall rules — Firewall → Rules

**WAN** (IKE/ESP from the peer only):

| Action | Proto | Source | Destination | Port |
|---|---|---|---|---|
| Pass | UDP | `192.168.0.50` | WAN address | 500 |
| Pass | UDP | `192.168.0.50` | WAN address | 4500 |
| Pass | ESP | `192.168.0.50` | WAN address | — |
| Pass | ICMP | `192.168.0.50` | WAN address | — (optional) |

**IPsec**:

| Action | Proto | Source | Destination | Port |
|---|---|---|---|---|
| Pass | any | `10.15.15.0/24` | `10.0.2.0/24` | any |

Everything else stays blocked; 3306 is never published.

> Enabling IPsec makes OPNsense add hidden WAN rules for IKE/ESP from any
> source. To enforce "peer only", disable **Firewall → Settings → Advanced →
> Disable auto-added VPN rules** and keep the rules above.

## 8. IPsec — VPN → IPsec

**Pre-Shared Keys → Add**: local ID `192.168.0.11`, remote ID `192.168.0.50`,
type PSK. The same key is typed on both firewalls and is not committed here.

**Connections → Add** (phase 1):

| Parameter | Value |
|---|---|
| Version | IKEv2 |
| Proposals | `aes256-sha256-modp2048` |
| Local / remote address | `192.168.0.11` / `192.168.0.50` |
| Authentication | Pre-Shared Key, IDs = the WAN addresses |
| DPD / rekey | 30 s / 28800 s |

**Children → Add** (phase 2):

| Parameter | Value |
|---|---|
| Mode / protocol | Tunnel / ESP |
| Local / remote network | `10.0.2.0/24` / `10.15.15.0/24` |
| Proposal | `aes256gcm16-modp2048` |
| PFS / lifetime | group 14 / 3600 s |
| Start action | Start |

Enable IPsec, Apply, then add the IPsec interface rule from §7.

> On 26.7 the new IPsec UI's `general.enabled` field is a read-only link to the
> legacy `ipsec.enable` flag. If **VPN → IPsec** stays “disabled” after saving,
> run `enable-ipsec.php` from the console shell (option 8) and
> `configctl ipsec restart`:
>
> ```sh
> cat > /tmp/enable-ipsec.php <<'EOF'
> <?php
> require_once("/usr/local/etc/inc/util.inc");
> require_once("/usr/local/etc/inc/config.inc");
> global $config; $config['ipsec']['enable'] = '1';
> write_config('enable IPsec'); echo "ipsec.enable=1\n";
> EOF
> php /tmp/enable-ipsec.php && configctl ipsec restart
> ```
>
> `swanctl --list-conns` then shows the connection; until the peer answers it
> stays `CONNECTING`.

## 9. Verify

```bash
curl -I -m5 http://192.168.0.11                 # Test 1: HTTP 200
nc -zv -w3 192.168.0.11 3306                    # Test 4: must time out
```

GUI: **VPN → IPsec → Status Overview** shows phase 1 established and phase 2
installed. Site B uses mirrored values.

## Troubleshooting

| Symptom | Cause / fix |
|---|---|
| `VERR_VMX_IN_VMX_ROOT_MODE` | KVM owns VT-x: `sudo modprobe -r kvm_intel kvm`. |
| `BTX halted` at boot | VM is in BIOS mode; the image needs UEFI (`--firmware efi`). |
| Installer lists only `ada0` | the 15 GB target is not attached (SATA port 1). |
| VM boots the installer again | run `use-installed-disk.sh` after powering off. |
| `ping 192.168.0.11` fails but ARP resolves | ICMP to the WAN is filtered; test with `curl` after DNAT. |
| `.11` not answering at all | WAN is still DHCP: reboot, or re-run `set-ips.py`. |
| HTTP 200 inside LAN, timeout on WAN | DNAT rule missing, `Pass` not selected, or WAN private-network block still on. |
| GUI unreachable | the tunnel must start from a LAN VM (`sitea-web`), not the host. |
| IPsec `NO_PROPOSAL_CHOSEN` | algorithms/DH differ between sites. |
| IPsec up but ping fails | missing rule on the IPsec interface. |
