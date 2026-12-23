# 🔐 SiteGateway

**A Site A infrastructure lab: OPNsense firewall, an IPsec IKEv2/ESP endpoint, a Keepalived/HAProxy VIP, a k3s application tier, Prometheus/Grafana monitoring, and a MySQL primary database.**

![OPNsense](https://img.shields.io/badge/OPNsense-26.7-D94F00?logo=opnsense&logoColor=white)
![IPsec](https://img.shields.io/badge/IPsec-IKEv2%20%2F%20ESP-7C3AED)
![HAProxy](https://img.shields.io/badge/HAProxy-reverse%20proxy-106DA9)
![Keepalived](https://img.shields.io/badge/Keepalived-VRRP-D97706)
![k3s](https://img.shields.io/badge/k3s-v1.37.3-FFC61A?logo=kubernetes&logoColor=white)
![Prometheus](https://img.shields.io/badge/Prometheus-monitoring-E6522C?logo=prometheus&logoColor=white)
![Grafana](https://img.shields.io/badge/Grafana-dashboards-F46800?logo=grafana&logoColor=white)
![MySQL](https://img.shields.io/badge/MySQL-8.0-4479A1?logo=mysql&logoColor=white)
![VirtualBox](https://img.shields.io/badge/VirtualBox-7.x-183A61?logo=virtualbox&logoColor=white)
![Vagrant](https://img.shields.io/badge/Vagrant-reproducible%20VMs-1868F2?logo=vagrant&logoColor=white)
![Ansible](https://img.shields.io/badge/Ansible-2.14%2B-EE0000?logo=ansible&logoColor=white)
![Ubuntu](https://img.shields.io/badge/Ubuntu-22.04%20jammy-E95420?logo=ubuntu&logoColor=white)

**SiteGateway** is a Site A infrastructure lab published through an OPNsense firewall, a Keepalived virtual IP (VIP), and a pair of HAProxy servers. The web tier runs as two replicas in a single-node k3s cluster (Traefik Ingress), with a `kube-prometheus-stack` monitoring stack. MySQL remains outside the cluster on its own VM. The OPNsense firewall also hosts an IPsec IKEv2/ESP endpoint for a remote Site B peer (the peer deployment is not included in this repository).

The lab is fully virtualised on laptops with **VirtualBox, Vagrant and Ansible**, using Ubuntu 22.04 guests and an OPNsense 26.7 firewall VM.

> **Status date:** this README reflects the Site A repository state documented in `site-a/opnsense/FIREWALL-RULES.md` and the code/config in `site-a/`.
> Some legacy files still reference the older `192.168.0.0/24` WAN addressing; see [Addressing note](#addressing-note).

---

## Table of Contents

1. [Project Overview](#1-project-overview)
2. [Architecture](#2-architecture)
3. [Technology Stack](#3-technology-stack)
4. [Infrastructure and Components](#4-infrastructure-and-components)
5. [Repository Structure](#5-repository-structure)
6. [Prerequisites](#6-prerequisites)
7. [Installation and Setup](#7-installation-and-setup)
8. [Configuration and Implementation](#8-configuration-and-implementation)
9. [Workflow and Pipeline](#9-workflow-and-pipeline)
10. [Technical Explanations](#10-technical-explanations)
11. [Deployment and Usage](#11-deployment-and-usage)
12. [Verification and Testing](#12-verification-and-testing)
13. [Results](#13-results)
14. [Troubleshooting](#14-troubleshooting)
15. [Limitations and Future Improvements](#15-limitations-and-future-improvements)
16. [Documentation and References](#16-documentation-and-references)
17. [Credits](#17-credits)

---

## 1. Project Overview

SiteGateway is an academic infrastructure project built around five requirements:

| Requirement | Implementation |
|---|---|
| Publish a web application | OPNsense DNAT (`WAN:80 → VIP:80`), HAProxy, Traefik Ingress, web pods |
| Keep the service available | Keepalived + VRRP VIP over two HAProxy nodes; HAProxy health checks |
| Protect the database | MySQL bound to the LAN IP, no WAN DNAT for `3306`, restricted grants |
| Connect to a remote site privately | IPsec IKEv2/ESP endpoint on OPNsense (peer WAN `192.168.1.50`, remote LAN `10.15.15.0/24`) |
| Reproduce the environment | Vagrant for VMs, Ansible roles for services, k3s manifests for workloads |

### Implementation status

| Area | Status | Notes |
|---|---|---|
| Site A base stack (OPNsense, HAProxy/Keepalived, Apache/PHP, MySQL) | ✅ Implemented | Built and tested in Part 1 |
| Site A public web via k3s | ✅ Implemented | Single-node k3s at `10.0.2.9`; HAProxy backend points to `10.0.2.9:80`; 2 web pods, Service and Traefik Ingress |
| Monitoring (Prometheus/Grafana/exporters) | 🟡 Deployed, verification pending | `kube-prometheus-stack` 96.2.1; exporters report `mysql_up=1` / `haproxy_up=1`; Grafana was observed at 2/3 ready after a Helm upgrade (see [Limitations](#15-limitations-and-future-improvements)) |
| IPsec endpoint (Site A ↔ external Site B peer) | ✅ Configured and validated | IKE/Child SA values and firewall rules in `site-a/opnsense/FIREWALL-RULES.md`; the Site B peer deployment is not included |
| MySQL primary preparation | 🟡 Partial | Primary A prepared manually with GTID/binlog (`server-id=1`, `repl` user); no replica is included |
| Backup & restore automation | ⏳ Not implemented | RPO/RTO are design notes; there is no automated backup/restore pipeline |
| HTTPS (TCP 443) | ⏳ Not configured | DNAT/firewall validation currently covers HTTP 80 only |
| Offline k3s/Helm installation | ⚠️ Not included | The Ansible roles install k3s/Helm from the Internet; airgap assets are not part of the repository |

Legend: ✅ implemented / documented result · 🟡 partial or requires verification · ⏳ planned or missing.

---

## 2. Architecture

### 2.1 Site A overview

```mermaid
flowchart TB
    Client(["Client"])
    PEER["Site B peer (external)<br/>WAN 192.168.1.50 · LAN 10.15.15.0/24"]

    subgraph SA["Site A — LAN 10.0.2.0/24"]
        OPNA["OPNsense A (26.7)<br/>WAN 192.168.1.12 · LAN 10.0.2.1"]
        VIPA(["VIP 10.0.2.100"])
        HAM["HAProxy master · 10.0.2.5"]
        HAB["HAProxy backup · 10.0.2.6"]
        K3S["k3s single node · 10.0.2.9<br/>Traefik + ServiceLB"]
        PODS["web Deployment · 2 replicas"]
        WEBA["web VM (legacy) · 10.0.2.7<br/>Apache + PHP"]
        DBA[("MySQL · 10.0.2.8<br/>appdb")]
        MON["Prometheus / Grafana<br/>NodePort 30090 / 30300"]
    end

    Client -->|"HTTP 80 (DNAT)"| OPNA
    OPNA --> VIPA
    VIPA --> HAM
    VIPA -.->|"VRRP failover"| HAB
    HAM --> K3S
    K3S --> PODS
    PODS --> DBA
    WEBA -.->|"provisioned, not HAProxy backend"| DBA
    MON -.->|"scrapes k3s / pods"| K3S
    MON -.->|"mysqld-exporter"| DBA
    MON -.->|"haproxy-exporter"| HAM
    OPNA <-->|"IPsec IKEv2 / ESP"| PEER
```

The dashed `web VM (legacy)` is still created and configured by Ansible, and it is used for acceptance tests and SSH tunnels. It is **not** the current HAProxy backend; since the k3s phase, HAProxy targets `k8s_ip` (`10.0.2.9`).

The Site B peer is an external remote endpoint used for the IPsec configuration; its deployment is not part of this repository.

### 2.2 ASCII view of the web path

```
Client
  │  TCP 80
  ▼
OPNsense A  (WAN 192.168.1.12)  ── DNAT + pf ──►  VIP 10.0.2.100:80
                                                     │
                                             HAProxy (Keepalived)
                                                     │
                                                     ▼
                                          k3s node 10.0.2.9:80
                                          ServiceLB → Traefik Ingress
                                                     │
                                                     ▼
                                          web pods (2 replicas) → MySQL 10.0.2.8:3306

OPNsense A  ◄══════ IPsec IKEv2 / ESP (no NAT between LANs) ══════►  Site B peer (external)
```

### 2.3 Address plan (validated lab)

| Element | Site A | External IPsec peer |
|---|---|---|
| OPNsense WAN (`em0`) | `192.168.1.12/24`, gateway `192.168.1.1` | `192.168.1.50/24` (or `.51`) |
| OPNsense LAN (`em1`) | `10.0.2.1/24` | `10.15.15.1/24` |
| Guest LAN subnet | `10.0.2.0/24` | `10.15.15.0/24` |
| Virtual IP (VIP) | `10.0.2.100` | — |
| HAProxy master (priority) | `10.0.2.5` (110) | — |
| HAProxy backup (priority) | `10.0.2.6` (100) | — |
| Web VM (Apache legacy) | `10.0.2.7` | — |
| MySQL | `10.0.2.8` | — |
| k3s node | `10.0.2.9` | — |
| VRRP `virtual_router_id` / weight | `51` / `-20` | — |
| IPsec remote LAN | `10.15.15.0/24` | `10.0.2.0/24` |

#### Addressing note

The validated firewall rules (`site-a/opnsense/FIREWALL-RULES.md`) use `192.168.1.0/24` for the WAN. Several older files and defaults still reference `192.168.0.0/24`:

- `site-a/opnsense/README.md` (and the legacy `README.fr.md` uses `192.168.1.11`)
- `site-a/ansible/group_vars/all.yml` (`wan_ip`, `wan_gw`, `peer_wan_ip`)
- `site-a/scripts/validate.sh` default `WAN`, `site-a/scripts/preflight.sh` checks

Note that `wan_ip`/`peer_wan_ip` in `group_vars` are informational: OPNsense interface addresses, firewall rules and IPsec are configured manually, not applied by Ansible. Align these files if you rebuild from scratch on a different WAN subnet.

### 2.4 VirtualBox network layout

Each Ubuntu VM has two NICs:

| NIC | Guest interface | VirtualBox mode | Purpose |
|---|---|---|---|
| 1 | `enp0s3` | NAT, `--natnet1 192.168.250.0/24` | Vagrant management/SSH; unchanged outbound path |
| 2 | `enp0s8` | Internal network `siteA-lan` | Project LAN; default route via OPNsense |

OPNsense has:

- `em0` — bridged on the host's active interface (WAN, static IPv4);
- `em1` — internal network `siteA-lan` (LAN);
- a serial console socket (`/tmp/opnsense-a-console.sock` for Site A) and a 15 GB target disk for the installed system.

Vagrant moves the VirtualBox NAT away from `10.0.2.0/24` because that subnet is Site A's LAN. It also disables the `/vagrant` shared folder (the jammy64 box ships older Guest Additions) and sets `--paravirtprovider none` for VirtualBox 7.0.16 compatibility.

---

## 3. Technology Stack

| Technology | Version | Role in the project | Where it is configured |
|---|---|---|---|
| **OPNsense** | 26.7 (amd64) | Firewall/NAT/DNAT, routing, DNS resolver, IPsec endpoint | Manual console/GUI; helper scripts in `site-a/opnsense/` |
| **IPsec / IKEv2 / ESP** | OPNsense built-in (strongSwan) | Site-to-site encrypted tunnel | OPNsense GUI (`VPN → IPsec`) |
| **HAProxy** | Ubuntu 22.04 package | Reverse proxy, health checks, stats endpoint | `roles/haproxy/templates/haproxy.cfg.j2` |
| **Keepalived / VRRP** | Ubuntu 22.04 package | VIP ownership and failover | `roles/keepalived/templates/keepalived.conf.j2` |
| **Apache + PHP** | Ubuntu 22.04 packages (`apache2`, `php`, `php-mysql`, `php-mbstring`) | Employee directory on the web VM (legacy/utility) | `roles/web/` |
| **MySQL** | Ubuntu 22.04 `mysql-server` (8.0) | Relational database `appdb` | `roles/mysql/`, manual replication config |
| **k3s** | `v1.37.3+k3s1` | Single-node Kubernetes; Traefik Ingress and ServiceLB | `roles/k3s/`, `site-a/k8s/` |
| **SiteGateway web image** | `docker.io/library/sitegateway-web:1` (manifest) | Web workload image | `roles/k3s/files/web.yaml` |
| **Helm** | Installed by `get-helm-3` | Deploy monitoring chart | `roles/monitoring/` |
| **kube-prometheus-stack** | Chart `96.2.1` | Prometheus, Grafana, node-exporter, kube-state-metrics | `roles/monitoring/files/values.yaml` |
| **Prometheus exporters** | `mysqld-exporter v0.15.1`, `haproxy-exporter v0.12.0` | MySQL and HAProxy metrics | `roles/monitoring/files/exporters.yaml` |
| **VirtualBox** | 7.x (tested 7.0.16) | Hypervisor for all VMs | Host |
| **Vagrant** | 2.4+ | Creates Ubuntu VMs and runs Ansible provisioners | `site-a/Vagrantfile` |
| **Ansible** | 2.14+ | Idempotent configuration roles (built-in modules only) | `site-a/ansible/` |
| **Ubuntu Server** | 22.04 (`ubuntu/jammy64`) | Guest OS for service VMs | Vagrant box |

No third-party Ansible collections are required by the current playbooks for Site A; the MySQL tasks use `ansible.builtin.command`, and k3s/monitoring tasks call `kubectl`/`helm` directly.

---

## 4. Infrastructure and Components

### 4.1 Site A VM inventory

| VM | RAM | vCPU | LAN IP | Main services |
|---|---:|---:|---|---|
| `sitea-opnsense` | 1024 MB | 2 | `10.0.2.1` (WAN `192.168.1.12`) | OPNsense, `pf`, DNAT, Unbound, IPsec |
| `sitea-mysql` | 1024 MB | 1 | `10.0.2.8` | MySQL 8 (`appdb`) |
| `sitea-web` | 768 MB | 1 | `10.0.2.7` | Apache/PHP employee directory, SSH test host |
| `sitea-haproxy-master` | 512 MB | 1 | `10.0.2.5` | HAProxy, Keepalived MASTER |
| `sitea-haproxy-backup` | 512 MB | 1 | `10.0.2.6` | HAProxy, Keepalived BACKUP |
| `sitea-k3s` | 3072 MB | 2 | `10.0.2.9` | k3s server/agent, Traefik, web pods, monitoring |

Total guest RAM for Site A is approximately **6.9 GB** (six VMs including OPNsense), so a 16 GB host is recommended. The original Ubuntu VM provisioning runs from `sitea-haproxy-master` (the last provisioner-owning VM in the `Vagrantfile` list), over SSH forwarded ports `2201–2205`.

> The comment in `site-a/Vagrantfile` still says "4 VMs + OPNsense"; the current node list contains five Ubuntu VMs (`mysql`, `web`, two HAProxy nodes, `k3s`) plus OPNsense.

### 4.2 OPNsense: routing, NAT and filtering

OPNsense is the only public entry point. Its relevant behavior:

- **Routing**: default gateway of the Site A LAN VMs (`10.0.2.1`) and outbound NAT (masquerade) toward the WAN.
- **DNAT (pf `rdr`)**: `WAN TCP 80 → 10.0.2.100:80` on Site A, with an associated `pass` filter rule.
- **Filtering**: stateful `pf`, default deny; no rule publishes MySQL `3306`.
- **WAN IPsec rules**: UDP 500, UDP 4500 and ESP allowed **only from the peer WAN IP**.
- **IPsec interface (`enc0`)**: pass between the remote LAN and the local LAN.
- **DNS**: OPNsense's Unbound DNS service is started by the interface configuration (`set-ips.py` output); no custom host override is codified in the repository.
- **Lab-specific WAN settings**: *Block private networks* and *Block bogon networks* are disabled because the WAN is a private `192.168.1.0/24` lab network.

The GUI listens on the LAN only and is reached through an SSH tunnel via the web VM (`-L 8443:10.0.2.1:443`).

### 4.3 HAProxy and Keepalived

- HAProxy listens on the VIP (`{{ vip }}:80`, with `net.ipv4.ip_nonlocal_bind = 1` on both nodes) and forwards to `{{ k8s_ip | default(web_ip) }}:80`. On Site A, `k8s_ip` is `10.0.2.9`.
- Health check: `option httpchk GET /` with `check` on `server web1`.
- HAProxy stats listener: `bind *:8404`, URI `/stats`. This is what the HAProxy Prometheus exporter scrapes on ports `9101` (inside the monitoring pods).
- Keepalived uses **unicast VRRP** between the two HAProxy nodes, advert interval 1 s, auth type `PASS`, shared `virtual_router_id` per site, and a `vrrp_script` (`/usr/bin/pgrep haproxy`, interval 2 s) whose negative weight forces the VIP to move when HAProxy dies even if Keepalived is still running.
- Site A template uses a hard-coded weight of `-20`.

### 4.4 Web tier

**Site A (current traffic path):**

- k3s single node at `10.0.2.9` (`v1.37.3+k3s1`, installed with `--node-ip=10.0.2.9 --tls-san=10.0.2.9 --write-kubeconfig-mode=644`).
- k3s's built-in Traefik and ServiceLB are left enabled. ServiceLB exposes Traefik on host ports 80/443 on the node, which is why HAProxy can target `10.0.2.9:80`.
- `roles/k3s/files/web.yaml` (mirrored in `site-a/k8s/web.yaml`) defines:
  - a **Deployment** `web` with 2 replicas, image `docker.io/library/sitegateway-web:1`, container port 80, a readiness probe `GET /`, and environment variables for DB access (`DB_HOST=10.0.2.8`, `DB_USER`, `DB_PASS`, `DB_NAME`, `SITE_ID=A`);
  - a **Service** `web` exposing port 80;
  - an **Ingress** `web` using `ingressClassName: traefik` for path `/`.

**Site A (legacy VM):**

- `sitea-web` still runs Apache + PHP (`/var/www/html/index.php`, employee directory CRUD) and packages used by tests (`mysql-client`, `netcat-openbsd`).
- HAProxy previously pointed to `10.0.2.7`; it now points to k3s via `k8s_ip`. The Apache VM remains useful for SSH tunnels and test commands.

### 4.5 MySQL

- Listens on its LAN IP only (`bind-address = <db_ip>`) via `/etc/mysql/mysql.conf.d/zz-lan.cnf` (the `zz-` prefix makes it sort after Ubuntu's `mysqld.cnf`).
- Schema: `appdb.employees(id, name, job_title, email)` seeded with `Sarah Ben Ali / Developer`.
- The Ansible role creates `app@{web_ip}` only (`10.0.2.7` on Site A) with privileges on `appdb.*`.
- For the k3s phase, a grant for `app@10.0.2.9` was added **manually** (pod egress is SNATed to the node IP).
- Replication phase on Site A was configured **manually**: `zz-replication.cnf` with `server-id=1`, `log_bin`, `binlog_format=ROW`, `gtid_mode=ON`, `enforce_gtid_consistency=ON`, and a `repl@10.15.15.%` user.
- There is no automated backup pipeline.

### 4.6 Monitoring (Site A k3s)

Deployed by `roles/monitoring` into namespace `monitoring`:

| Component | Configuration / evidence |
|---|---|
| **kube-prometheus-stack** | Helm release `monitoring`, chart `96.2.1` |
| **Prometheus** | NodePort `30090`, retention `6h`, memory request 256Mi / limit 768Mi |
| **Grafana** | NodePort `30300`, admin password supplied via chart values (lab default — rotate), memory 128Mi/256Mi |
| **Alertmanager** | Disabled (`alertmanager.enabled: false`) |
| **node-exporter / kube-state-metrics** | Provided by the chart |
| **mysqld-exporter** | `prom/mysqld-exporter:v0.15.1`, scrapes `10.0.2.8:3306` with a dedicated MySQL user; ServiceMonitor every 30 s |
| **haproxy-exporter** | Two deployments, `prom/haproxy-exporter:v0.12.0`, scraping `http://10.0.2.5:8404/stats;csv` and `http://10.0.2.6:8404/stats;csv`; ServiceMonitors every 30 s |
| **Dashboards** | `MySQL Overview` and HAProxy dashboard, provisioned as ConfigMaps labelled `grafana_dashboard=1` |
| **Recorded checks** | `mysql_up=1`, `haproxy_up=1` (recorded during lab validation) |

Grafana and Prometheus NodePorts are reachable from the Site A LAN only; they are **not** published through OPNsense DNAT.

### 4.7 IPsec (validated firewall/IPsec documentation)

Validated values from `site-a/opnsense/FIREWALL-RULES.md`:

| Parameter | Value |
|---|---|
| IKE version / auth | IKEv2 / Pre-Shared Key (`.psk`, untracked) |
| IKE proposal | AES-CBC-256 / HMAC-SHA2-256 / MODP-2048 |
| IKE rekey / DPD | 14400 s / 30 s |
| ESP / mode | AES-CBC-256 / HMAC-SHA2-256, tunnel mode |
| PFS / ESP rekey | MODP-2048 (group 14) / 3600 s |
| Local / remote WAN | `192.168.1.12` ↔ `192.168.1.50` (or `.51`) |
| Local / remote LAN | `10.0.2.0/24` ↔ `10.15.15.0/24` |
| NAT-T | UDP 4500 active (both firewalls behind the lab router) |

Older documentation (`README.fr.md`, `site-a/opnsense/README.md`) lists different proposals (`aes256-sha256-modp2048` / `aes256gcm16-modp2048`). The values above are the ones recorded in the validated firewall rules.

---

## 5. Repository Structure

```
.
├── README.md                         # project documentation (English)
├── README.fr.md                      # legacy French guide
├── .gitignore                        # ignores .vagrant, .psk, offline/, logs, caches
├── docs/
│   ├── architecture_en.gif
│   └── architecture_fr.gif
└── site-a/
    ├── Vagrantfile                   # 5 Ubuntu VMs: mysql, web, haproxy x2, k3s
    ├── ansible.cfg
    ├── ansible/
    │   ├── inventory.ini             # groups db, web, ha, k3s; SSH ports 2201–2205
    │   ├── network.yml               # default route + Internet checks
    │   ├── site.yml                  # mysql, web, haproxy, keepalived, k3s, monitoring
    │   ├── group_vars/all.yml        # site values (IPs, VIP, grants, k8s_ip, placeholders)
    │   └── roles/
    │       ├── network/              # route via OPNsense, netplan drop-in, apt IPv4
    │       ├── mysql/                # MySQL bind address, DB/user/table seed
    │       ├── web/                  # Apache + PHP employee directory
    │       ├── haproxy/              # reverse proxy, stats on :8404
    │       ├── keepalived/           # VRRP VIP
    │       ├── k3s/                  # k3s install, image import, web.yaml
    │       └── monitoring/           # Helm chart, exporters, dashboards
    ├── configs/                      # deliverable copies of haproxy.cfg / keepalived.conf
    ├── k8s/                          # copies of web.yaml and exporters.yaml
    ├── opnsense/
    │   ├── README.md                 # VM/install/GUI instructions (older addressing)
    │   ├── FIREWALL-RULES.md         # validated Site A rules + IPsec table
    │   ├── create-vm.sh              # OPNsense VM creation (installer + 15 GB target)
    │   ├── use-installed-disk.sh
    │   ├── set-ips.py                # console: set LAN/WAN via serial
    │   ├── setup-console.py          # console wizard automation
    │   ├── console.py / serial-read.py
    │   ├── opnsense-dnat.py          # create DNAT via OPNsense API
    │   └── enable-ipsec.php          # enable legacy ipsec.enable flag
    └── scripts/
        ├── preflight.sh              # host/WAN/ports checks (older addressing)
        ├── validate.sh               # tests 1–4 on Site A
        ├── hotspot-test.sh           # check PC-to-PC connectivity on a hotspot
        └── hotspot-ipsec.sh          # configure Site A IPsec over a phone hotspot
```

> Local lab assets (`.vagrant/`, `.psk`, `offline/` binaries and images) are excluded via `.gitignore` and are not part of the published repository. Credentials in tracked configuration files are placeholders (`CHANGE_ME_*`) and must be replaced before running the lab.

---

## 6. Prerequisites

### Host machine

| Requirement | Notes |
|---|---|
| Linux host with VirtualBox 7.x | Tested with VirtualBox `7.0.16` on Ubuntu |
| Vagrant 2.4+ | `ubuntu/jammy64` box (`~600 MB`) |
| Ansible 2.14+ | Current playbooks use built-in modules only |
| Python 3, `curl`, `nc` | Host-side checks and acceptance tests |
| ~16 GB RAM recommended | Site A guests total ~6.9 GB (six VMs including OPNsense) |
| Free host ports | Site A: `2201–2205` |
| VirtualBox VT-x access | KVM modules must be unloaded (see below) |
| WAN reachability | The OPNsense WAN bridge must see the host lab network; campus Wi-Fi may isolate peers |

```bash
# KVM must be unloaded while VirtualBox runs
sudo modprobe -r kvm_intel kvm

# Verify tools
VBoxManage --version
vagrant --version
ansible --version
command -v curl nc python3

# Base box
vagrant box add ubuntu/jammy64
```

### OPNsense installer image

`site-a/opnsense/create-vm.sh` expects the serial image at `/tmp/opencode/OPNsense-26.7-serial-amd64.img.bz2` by default:

```bash
mkdir -p /tmp/opencode
curl -L -o /tmp/opencode/OPNsense-26.7-serial-amd64.img.bz2 \
  https://pkg.opnsense.org/releases/26.7/OPNsense-26.7-serial-amd64.img.bz2
```

The image is an **installer medium**. The install target is a separate 15 GB disk (`ada1`) created by `create-vm.sh`.

### Internet access during provisioning

The Ansible roles need Internet access from the VMs (through OPNsense) for:

- `apt` packages (HAProxy, Keepalived, Apache/PHP, MySQL, clients);
- k3s installation (`https://get.k3s.io`);
- Helm installation (`https://raw.githubusercontent.com/helm/helm/main/scripts/get-helm-3`) and the `prometheus-community` Helm chart repository.

If you need a fully offline build, see [Limitations](#15-limitations-and-future-improvements).

---

## 7. Installation and Setup

The steps below build **Site A**.

### 7.1 Create the Ubuntu VMs

```bash
cd site-a
vagrant validate
vagrant up --no-provision      # create VMs only; provisioning needs OPNsense first
vagrant status
```

Expected VMs: `sitea-mysql`, `sitea-web`, `sitea-haproxy-backup`, `sitea-haproxy-master`, `sitea-k3s`.

```bash
for vm in sitea-mysql sitea-web sitea-haproxy-backup sitea-haproxy-master sitea-k3s; do
  echo "== $vm"
  vagrant ssh "$vm" -c "hostname -I"
done
```

> Provisioning must wait until OPNsense exists, because `network.yml` sets the default route through `10.0.2.1`.

### 7.2 Create and install OPNsense A

```bash
cd site-a/opnsense
./create-vm.sh                 # BRIDGE=<iface> to force the bridged interface
VBoxManage startvm sitea-opnsense --type headless
./console.py                   # interactive serial console (Ctrl-] to quit)
```

In the serial console:

1. Accept the interface wizard: WAN = `em0`, LAN = `em1`, no LAGG/VLAN.
2. At `login:`, use the live/installer credentials documented in `site-a/opnsense/README.md` (`installer` / `opnsense` starts the installer; `root` / `opnsense` gives the live menu).
3. Choose **Install (UFS)**, target **`ada1` (15 GB)**, **Last Chance: Yes**, set a root password.
4. Complete the install and reboot.
5. Power off, switch the boot disk, and start again:

```bash
VBoxManage controlvm sitea-opnsense poweroff
./use-installed-disk.sh sitea-opnsense
VBoxManage startvm sitea-opnsense --type headless
```

6. Set LAN/WAN addresses through the console menu:

```bash
./set-ips.py \
  --lan 10.0.2.1 --lan-prefix 24 \
  --wan 192.168.1.12 --wan-prefix 24 \
  --gateway 192.168.1.1 \
  --password '<OPNsense-root-password>'
```

### 7.3 OPNsense GUI configuration

Open the GUI through the web VM:

```bash
cd site-a
vagrant ssh sitea-web -- -L 8443:10.0.2.1:443
# browse https://127.0.0.1:8443 (root + the password set during install)
```

Configure:

1. **Interfaces → WAN**: disable *Block private networks* and *Block bogon networks* (private lab WAN).
2. **Firewall → NAT → Destination NAT / Port Forward**: WAN TCP 80 → `10.0.2.100:80`, filter association **Pass**.
   - Or, with the GUI tunnel open:
     ```bash
     cd site-a/opnsense
     ./opnsense-dnat.py --gui https://127.0.0.1:8443 \
       --password '<OPNsense-root-password>' \
       --interface wan --wan-port 80 --target 10.0.2.100 --target-port 80
     ```
3. **Firewall → Rules → WAN**: pass UDP 500, UDP 4500, ESP from the peer WAN address only.
   - Disable OPNsense's auto-added VPN rules (**Firewall → Settings → Advanced → Disable auto-added VPN rules**).
4. **Firewall → Rules → IPsec (`enc0`)**: allow `10.15.15.0/24 → 10.0.2.0/24` (stateful return is automatic).
5. **VPN → IPsec**: configure the connection with mirrored values on the remote peer (see [IPsec parameters](#47-ipsec-validated-firewallipsec-documentation)).
   - If the IPsec service stays disabled due to the 26.7 UI flag, run `enable-ipsec.php` from the OPNsense shell and restart IPsec (procedure in `site-a/opnsense/README.md` and the script header).
6. **System → Configuration → Backups**: optionally download a configuration backup (contains secrets; never commit it).

### 7.4 Prepare the k3s web image

The k3s role imports `/tmp/sitegateway-web.tar` on the k3s VM if that file exists:

```bash
cd site-a
vagrant upload <path-to-sitegateway-web.tar> /tmp/sitegateway-web.tar sitea-k3s
```

> **Important:** the manifest references `docker.io/library/sitegateway-web:1`; the image archive must provide that tag and contain the web application under `/var/www/html`. The import step runs only if `/tmp/sitegateway-web.tar` exists when the `k3s` role runs.

### 7.5 Run Ansible

```bash
cd site-a

# 1) Route all VMs through OPNsense and verify Internet access
ansible-playbook ansible/network.yml

# 2) Configure the full stack (mysql, web, haproxy, keepalived, k3s, monitoring)
ansible-playbook ansible/site.yml

# Optional: run a subset
ansible-playbook ansible/site.yml --tags mysql
ansible-playbook ansible/site.yml --tags k3s
ansible-playbook ansible/site.yml --tags monitoring
```

`site.yml` executes four plays:

| Play | Hosts | Roles | Tags |
|---|---|---|---|
| Database | `db` | `mysql` | `mysql` |
| Web server | `web` | `web` | `web` |
| Load balancers | `ha` | `haproxy`, `keepalived` | `haproxy`, `keepalived` |
| Kubernetes and monitoring | `k3s` | `k3s`, `monitoring` | `k3s`, `monitoring` |

Manual post-steps from the k3s phase that are **not** in a role:

- the MySQL grant for `app@10.0.2.9` (the k3s node's pod egress IP);
- the MySQL exporter user used by `mysqld-exporter`;
- the replication user/config on Site A (replica script not included).

### 7.6 Validate Site A

```bash
cd site-a
WAN=192.168.1.12 ./scripts/validate.sh
```

For k3s and monitoring checks, see [Verification and Testing](#12-verification-and-testing).

---

## 8. Configuration and Implementation

### 8.1 Variables and inventory

Site A `ansible/group_vars/all.yml`:

```yaml
site_id: A
site_name: sitea
lan_iface: enp0s8
lan_gw: 10.0.2.1
wan_ip: 192.168.0.11        # legacy/informational value; validated lab uses 192.168.1.12
peer_wan_ip: 192.168.0.50   # legacy/informational
remote_lan: 10.15.15.0/24
opnsense_wan_iface: em0
opnsense_lan_iface: em1
vip: 10.0.2.100
db_ip: 10.0.2.8
web_ip: 10.0.2.7
k8s_ip: 10.0.2.9
ha_master_ip: 10.0.2.5
ha_backup_ip: 10.0.2.6
vrid: 51
db_name: appdb
db_user: app
vrrp_pass: CHANGE_ME_VRRP_PASSWORD
db_pass: CHANGE_ME_DB_PASSWORD
```

Per-host VRRP state and priority are in `ansible/inventory.ini`:

```ini
[ha]
sitea-haproxy-backup ... vrrp_state=BACKUP vrrp_prio=100 router_id=SITEA_HAPROXY_BACKUP
sitea-haproxy-master ... vrrp_state=MASTER vrrp_prio=110 router_id=SITEA_HAPROXY_MASTER

[k3s]
sitea-k3s              ansible_port=2205 ...
```

`group_vars` contains placeholder credentials (`CHANGE_ME_*`) for the database and VRRP. Replace them with your own values (or wire them to Ansible Vault / environment lookups) before running the playbooks.

### 8.2 Ansible roles

| Role | Tasks |
|---|---|
| `network` | Replace Vagrant's default route with `via {{ lan_gw }}`; write `/etc/netplan/99-default-route.yaml`; force apt IPv4; check OPNsense ping, DNS and HTTP; update apt cache |
| `mysql` | Install `mysql-server`; write `zz-lan.cnf` with `bind-address = {{ db_ip }}`; create `appdb`, `app@{web_ip}`, the `employees` table and seed row |
| `web` | Install Apache/PHP/mysqli/mbstring, MySQL client and netcat; deploy `/var/www/html/index.php`; start Apache |
| `haproxy` | Install HAProxy; set `ip_nonlocal_bind=1`; template+validate `haproxy.cfg`; start HAProxy |
| `keepalived` | Install Keepalived; template `keepalived.conf` with unicast peers, VRRP auth, VIP, track script; start Keepalived |
| `k3s` | Install k3s v1.37.3+k3s1 if missing; wait for node Ready; import `/tmp/sitegateway-web.tar` if present; copy and apply `web.yaml` |
| `monitoring` | Install Helm if missing; add `prometheus-community` repo; `helm upgrade --install monitoring ... --version 96.2.1 -f values.yaml`; apply exporters; create Grafana dashboard ConfigMaps |

### 8.3 HAProxy configuration (Site A template)

```haproxy
global
    log /dev/log local0
    maxconn 2000
    user haproxy
    group haproxy
    daemon

defaults
    log global
    mode http
    option httplog
    timeout connect 5s
    timeout client 30s
    timeout server 30s

frontend http_in
    bind {{ vip }}:80
    default_backend web_servers

backend web_servers
    balance roundrobin
    option httpchk GET /
    server web1 {{ k8s_ip | default(web_ip) }}:80 check

listen stats
    bind *:8404
    mode http
    stats enable
    stats uri /stats
    stats refresh 10s
```

### 8.4 Keepalived configuration (Site A template)

```keepalived
global_defs {
    router_id {{ router_id }}
    enable_script_security
    script_user root
}

vrrp_script chk_haproxy {
    script "/usr/bin/pgrep haproxy"
    interval 2
    weight -20
}

vrrp_instance VI_1 {
    state {{ vrrp_state }}
    interface {{ lan_iface }}
    virtual_router_id {{ vrid }}
    priority {{ vrrp_prio }}
    advert_int 1
    unicast_src_ip {{ my_ip }}
    unicast_peer {
        {{ peer_ip }}
    }
    authentication {
        auth_type PASS
        auth_pass {{ vrrp_pass }}
    }
    virtual_ipaddress {
        {{ vip }}/24 dev {{ lan_iface }}
    }
    track_script {
        chk_haproxy
    }
}
```

### 8.5 Firewall rules and DNAT

**Site A WAN input (`em0`)**

| # | Action | Protocol | Source | Destination | Port | Purpose |
|---|---|---|---|---|---|---|
| 1 | Pass | UDP | `192.168.1.50` | WAN address | 500 | IKE |
| 2 | Pass | UDP | `192.168.1.50` | WAN address | 4500 | IPsec NAT-T |
| 3 | Pass | ESP | `192.168.1.50` | WAN address | — | ESP traffic |

**Site A IPsec interface (`enc0`)**

| # | Action | Source | Destination |
|---|---|---|---|
| 4 | Pass | `10.15.15.0/24` | `10.0.2.0/24` |
| 5 | Pass (out) | any | any (return traffic) |

**DNAT**

```text
rdr pass on em0 inet proto tcp from any to (em0) port = http -> 10.0.2.100 port 80
```

- No DNAT rule exists for `3306`: MySQL is never published on the WAN.
- Outbound NAT on OPNsense masquerades the LAN and pins ISAKMP to a static port for IPsec behind NAT.
- Filter rule association must be **Pass** (pf translates before filtering; the rule targets the VIP, not the WAN address).


### 8.6 k3s manifests

`site-a/ansible/roles/k3s/files/web.yaml` (also copied to `site-a/k8s/web.yaml`):

```yaml
apiVersion: apps/v1
kind: Deployment
metadata:
  name: web
spec:
  replicas: 2
  selector:
    matchLabels:
      app: web
  template:
    spec:
      containers:
        - name: web
          image: docker.io/library/sitegateway-web:1
          imagePullPolicy: IfNotPresent
          env:
            - name: DB_HOST
              value: "10.0.2.8"
            # DB_USER, DB_PASS, DB_NAME, SITE_ID also set
          ports:
            - containerPort: 80
          readinessProbe:
            httpGet:
              path: /
              port: 80
```

The full manifest also defines the `Service` (port 80, targetPort 80) and the `Ingress` (`ingressClassName: traefik`, path `/`). Database credentials are currently inline in the Deployment; they should be moved to a Kubernetes `Secret`.

### 8.7 Monitoring configuration

- Helm values: `roles/monitoring/files/values.yaml` (Prometheus/Grafana NodePorts, retention, resources, disabled inapplicable control-plane scrape targets because k3s does not expose those components in the same way).
- Exporters manifest: `roles/monitoring/files/exporters.yaml` (mysqld-exporter and two HAProxy exporters, Services and ServiceMonitors).
- Dashboards: `mysql-dashboard.json` (`MySQL Overview`) and `haproxy-dashboard.json` (`HAproxy Servers | HAproxy`), copied to `/tmp`, turned into ConfigMaps with label `grafana_dashboard=1`.
- Credentials for Grafana, MySQL exporter and replication are placeholders (`CHANGE_ME_*`) in tracked files; replace them before deployment.

### 8.8 MySQL primary preparation

The Site A MySQL primary was prepared manually for binary-log replication (not automated in Ansible):

```ini
# /etc/mysql/mysql.conf.d/zz-replication.cnf
[mysqld]
server-id=1
log_bin=mysql-bin
binlog_format=ROW
gtid_mode=ON
enforce_gtid_consistency=ON
```

A `repl@10.15.15.%` user was created manually. No replica configuration script is included in this repository.

---

---

## 9. Workflow and Pipeline

### 9.1 Provisioning pipeline

```mermaid
flowchart LR
    VF["Vagrantfile<br/>site-a"] --> VMS["5 Ubuntu VMs<br/>SSH 2201–2205"]
    OVM["OPNsense VM<br/>create-vm.sh"] --> OINS["Install to 15 GB disk<br/>set-ips.py · GUI rules · IPsec"]
    VMS --> NET["ansible/network.yml<br/>default route via 10.0.2.1"]
    NET --> SITE["ansible/site.yml"]
    SITE --> BASE["roles: mysql · web · haproxy · keepalived"]
    SITE --> K3S["role: k3s<br/>install · import image · kubectl apply"]
    K3S --> MON["role: monitoring<br/>Helm + exporters + dashboards"]
    BASE --> VAL["scripts/validate.sh<br/>+ manual k3s/monitoring checks"]
    MON --> VAL
```

### 9.2 Request pipeline

```
1. Client → OPNsense WAN 192.168.1.12:80
2. pf rdr → 10.0.2.100:80; filter pass (state created)
3. HAProxy active node (VIP) → 10.0.2.9:80
4. k3s ServiceLB hostPort 80 → Traefik Ingress → Service → one of 2 web pods
5. Pod → MySQL 10.0.2.8:3306 (source IP = node 10.0.2.9 due to flannel masquerade)
6. Response returns through the same path; pf restores the WAN destination
```

### 9.3 High-availability failover flow

```
Keepalived MASTER ↔ BACKUP  (VRRP unicast, 1 s advertisements)
  │
  ├─ HAProxy dies: pgrep fails → MASTER priority 110−20=90 < 100 → BACKUP takes VIP
  ├─ Keepalived dies: advertisements stop → BACKUP takes VIP after ~3 s
  └─ MASTER returns: preemption → VIP returns to MASTER
```

### 9.4 Replication preparation

Site A MySQL is prepared for GTID-based replication (`server-id=1`, `log_bin`, `ROW`, GTID). No replica is included in this repository.

### 9.5 Monitoring flow

```
node-exporter / kube-state-metrics / kubelet (k3s)
mysqld-exporter (→ 10.0.2.8:3306)
haproxy-exporter master & backup (→ 10.0.2.5/.6:8404/stats;csv)
        │ ServiceMonitors
        ▼
Prometheus (NodePort 30090) ── PromQL ──► Grafana (NodePort 30300)
```

---

## 10. Technical Explanations

### 10.1 DNAT order in `pf`, and why the filter rule targets the VIP

On incoming packets, OPNsense applies port-forwarding (rdr) **before** filtering. A packet addressed to `192.168.1.12:80` is rewritten to `10.0.2.100:80`, and the filter rule generated by the *Pass* association matches that translated destination. This is why the rule must target `10.0.2.100:80`, not the WAN address. The `pf` state entry tracks the translation so return traffic is automatically un-NATed.

`pf` is stateful: only the initial flow is matched against rules; replies are accepted by the state.

### 10.2 VRRP/Keepalived arithmetic

- Site A: master priority `110`, backup `100`, track-script weight `-20` ⇒ `110 − 20 = 90 < 100`. If HAProxy dies on the master, the backup wins the election even if Keepalived itself is still running.
- VRRP runs in **unicast** mode (`unicast_src_ip` / `unicast_peer`) because multicast VRRP was not reliable on the VirtualBox internal network.
- Both nodes share `vrid` and the VRRP password; mismatch causes a split-brain (both hold the VIP).

### 10.3 HAProxy health checks and behavior

`option httpchk GET /` with `check` marks the backend DOWN after successive failures. With a single backend, HAProxy responds **503** while the backend is DOWN and recovers when the health check succeeds. `balance roundrobin` is configured but has no effect with one backend. The `listen stats` block exposes CSV/HTML stats on port 8404, enabling the Prometheus exporter.

### 10.4 k3s traffic path and pod networking

- k3s is a single binary containing the control plane and agent; on this VM both run on `10.0.2.9`.
- Traefik is the bundled Ingress controller; ServiceLB (Klipper) creates a DaemonSet that publishes Traefik on host ports 80/443 of each node. HAProxy therefore only needs to target the node IP.
- Pods use flannel's overlay. Outbound connections to `10.0.2.8:3306` are masqueraded to the node IP (`10.0.2.9`), so MySQL sees the node as the client — hence the manual `app@10.0.2.9` grant.
- The web Deployment has 2 replicas but only one node; both pods are scheduled on the same VM. Node failure still takes the site down at the k3s layer (HAProxy will mark the single backend DOWN → 503).

### 10.5 Why MySQL remains a VM rather than a pod

| Reason | Explanation |
|---|---|
| Stateful workload | Needs stable disk, stable identity and ordered lifecycle; a Pod would require a StatefulSet + PVC |
| Data safety | k3s `local-path` volumes are node-bound; a VM disk is independent of cluster upgrades and easier to snapshot/back up |
| Network predictability | Pod egress is SNATed to the node IP; a VM keeps a stable `10.0.2.8` address for grants, exporters and IPsec replication |
| Operations | Native backup/restore and replication tooling remain usable directly |
| Blast radius | A k3s upgrade/restart does not touch the database |
| Cross-site replication | Primary/replica with fixed IPs across IPsec is simpler than cross-cluster database replication |

A Kubernetes deployment of MySQL would be possible with an operator and network storage, but is outside the current lab scope.

### 10.6 IPsec IKEv2/ESP

**Phase 1 (IKE SA):** IKEv2 over UDP 500 (or UDP 4500 with NAT-T). Peers negotiate proposals and derive a shared secret via Diffie-Hellman; authentication uses the PSK. Result: encrypted control channel.

**Phase 2 (Child SA):** negotiation of ESP keys and traffic selectors (`10.0.2.0/24 ↔ 10.15.15.0/24`). Result: ESP tunnel (IP protocol 50) in tunnel mode — the entire original IP packet is encrypted and wrapped in a new WAN-to-WAN IP header. No NAT is applied between the LANs, so source addresses are preserved.

**Supervision:** DPD 30 s; IKE rekey 14400 s; ESP rekey 3600 s; PFS group 14. Firewall rules allow UDP 500/4500 and ESP only from the peer WAN address, and `enc0` rules allow LAN-to-LAN traffic.

**Operational caveat:** the campus Wi-Fi was observed to block traffic between the two IPsec peers. Validation requires a private network (home LAN, phone hotspot, travel router). `site-a/scripts/hotspot-test.sh` and `hotspot-ipsec.sh` automate part of this test.

### 10.7 MySQL binary logs and GTID

- The **binary log** records data changes for replication and point-in-time recovery. Site A uses `binlog_format=ROW` with GTID (`gtid_mode=ON`).
- A replica's IO thread would fetch binlogs from the primary, write the relay log, and the SQL thread would apply them. No replica is included in this repository.
- RPO/RTO values in the project notes are **targets/estimates**, not measured guarantees. There is no automated backup/restore pipeline or restore test in the repository.

### 10.8 Monitoring data sources

- Prometheus **collects** metrics; Grafana **queries** Prometheus (PromQL) and displays dashboards.
- Current recorded targets: k3s/node metrics via kube-prometheus-stack, MySQL via `mysqld-exporter`, HAProxy via `haproxy-exporter` (master + backup).
- Prometheus retention is `6h`; Alertmanager is disabled; there are no alert rules in the repository.
- Grafana/Prometheus are exposed on LAN NodePorts only; access them through the SSH tunnel described in [Deployment and Usage](#11-deployment-and-usage).

### 10.9 Secrets

The tracked configuration uses placeholders (`CHANGE_ME_*`) for the database, VRRP, Grafana, exporter, OPNsense and IPsec secrets; they must be replaced before deployment. The IPsec PSK is kept in `.psk`, which is untracked via `.gitignore`. OPNsense configuration backups contain hashes and PSKs and must not be committed. No production secret management is implemented.

---

## 11. Deployment and Usage

### Start / resume the Site A lab

```bash
# After a host reboot, unload KVM first
sudo modprobe -r kvm_intel kvm

# Start OPNsense, then the Ubuntu VMs
VBoxManage startvm sitea-opnsense --type headless
cd site-a
vagrant up --no-provision

# If the lab WAN changed, update OPNsense (serial console)
cd opnsense
./set-ips.py --lan 10.0.2.1 --wan 192.168.1.12 --gateway 192.168.1.1 \
  --password '<OPNsense-root-password>'

# Re-assert routes after a vagrant reload
cd ..
ansible-playbook ansible/network.yml

# Validate
WAN=192.168.1.12 ./scripts/validate.sh
```

### Stop the lab

```bash
cd site-a
vagrant halt
VBoxManage controlvm sitea-opnsense acpipowerbutton
# wait for the guest to halt, then if needed:
# VBoxManage controlvm sitea-opnsense poweroff
```

### Access points

| Service | URL / endpoint | Notes |
|---|---|---|
| Public website | `http://192.168.1.12/` | HTTP 80 only in current validated config |
| OPNsense GUI | `https://127.0.0.1:8443` | Requires SSH tunnel through `sitea-web` |
| Prometheus | `http://10.0.2.9:30090` | LAN only; tunnel or LAN VM |
| Grafana | `http://10.0.2.9:30300` | LAN only; tunnel or LAN VM |
| HAProxy stats | `http://10.0.2.5:8404/stats` | LAN only |

SSH tunnels through the web VM (Site A):

```bash
cd site-a
vagrant ssh sitea-web -- \
  -L 8443:10.0.2.1:443 \
  -L 30300:10.0.2.9:30300 \
  -L 30090:10.0.2.9:30090
```

### Everyday commands

```bash
# Web path
curl -I -m5 http://192.168.1.12
curl -s -o /dev/null -w '%{http_code}\n' http://10.0.2.9/

# VIP ownership
vagrant ssh sitea-haproxy-master -c "ip -o a show enp0s8 | grep 10.0.2.100"

# HAProxy stats
vagrant ssh sitea-haproxy-master -c "curl -s http://127.0.0.1:8404/stats\;csv | head"

# k3s
vagrant ssh sitea-k3s -c "sudo k3s kubectl get nodes -o wide"
vagrant ssh sitea-k3s -c "sudo k3s kubectl get pods,svc,ingress -A"
vagrant ssh sitea-k3s -c "sudo k3s kubectl -n monitoring get pods"

# Monitoring targets
vagrant ssh sitea-k3s -c "curl -s http://10.0.2.9:30090/api/v1/targets | head -c 400"

# MySQL from the web VM (use the password prompt, not a literal secret)
vagrant ssh sitea-web -c "mysql -h 10.0.2.8 -u app -p -N -e 'SELECT COUNT(*) FROM appdb.employees;'"

# IPsec (on OPNsense console/SSH)
swanctl --list-conns
swanctl --list-sas
```

---

## 12. Verification and Testing

### 12.1 Site A acceptance tests (`scripts/validate.sh`)

Run with the current WAN value (the script's default is still the older `192.168.0.11`):

```bash
cd site-a
WAN=192.168.1.12 ./scripts/validate.sh
```

The script performs six checks and restores services on exit:

| Check | Command (inside script) | Expected |
|---|---|---|
| Public web | `curl http://$WAN/` | HTTP 200 |
| VIP moved | stop `keepalived` on master, check `10.0.2.100` on backup | VIP on backup |
| Site still up | `curl http://$WAN/` after failover | HTTP 200 |
| VIP preempted back | restart `keepalived` on master, check VIP | VIP on master |
| Database access | `mysql -h 10.0.2.8 -u app ...` from web VM | `employees` count ≥ 1 |
| Isolation | `nc -z -w4 $WAN 3306` | Timeout / filtered |

Documented result: **6/6 checks passed** after the k3s cutover.

### 12.2 HA failure tests

```bash
# Keepalived failure
vagrant ssh sitea-haproxy-master -c "sudo systemctl stop keepalived"
sleep 5
vagrant ssh sitea-haproxy-backup -c "ip -o a show enp0s8 | grep 10.0.2.100"
curl -I -m5 http://192.168.1.12
vagrant ssh sitea-haproxy-master -c "sudo systemctl start keepalived"

# HAProxy failure (track script)
vagrant ssh sitea-haproxy-master -c "sudo systemctl stop haproxy"
sleep 6
vagrant ssh sitea-haproxy-backup -c "ip -o a show enp0s8 | grep 10.0.2.100"
vagrant ssh sitea-haproxy-master -c "sudo systemctl start haproxy"
```

Documented behavior: VIP moves in ~3–6 s; with the backend down, HAProxy returns 503 and recovers when the backend returns.

### 12.3 k3s checks

```bash
vagrant ssh sitea-k3s -c "sudo k3s kubectl get nodes -o wide"       # Ready
vagrant ssh sitea-k3s -c "sudo k3s kubectl get pods -A"             # 2 web pods Running
vagrant ssh sitea-k3s -c "sudo k3s kubectl get ingress -A"          # web ingress on traefik
vagrant ssh sitea-k3s -c "sudo k3s kubectl auth can-i --list >/dev/null && echo ok"
curl -s -o /dev/null -w '%{http_code}\n' http://10.0.2.9/
```

Documented result: node Ready, Traefik + ServiceLB, 2 web pods, HAProxy pointing to `10.0.2.9:80`, public HTTP 200.
See the image-content caveat in [Limitations](#15-limitations-and-future-improvements) before treating the k3s path as a complete application deployment.

### 12.4 Monitoring checks

```bash
vagrant ssh sitea-k3s -c "sudo k3s kubectl -n monitoring get pods"
vagrant ssh sitea-k3s -c "curl -s -o /dev/null -w '%{http_code}\n' http://10.0.2.9:30300/login"
vagrant ssh sitea-k3s -c "curl -s -o /dev/null -w '%{http_code}\n' http://10.0.2.9:30090/-/ready"
```

Documented state: `mysql_up=1`, `haproxy_up=1`; Grafana was 2/3 ready after a Helm upgrade with dashboard-indexing/readiness timeouts. Check the Grafana pod and logs if the NodePort returns an error; options are increasing Grafana limits or disabling the dashboard sidecar and re-importing dashboards.

### 12.5 IPsec and inter-site tests

On OPNsense A:

```bash
swanctl --list-conns
swanctl --list-sas
```

Expected: IKE SA `ESTABLISHED`, Child SA `INSTALLED`.

From a LAN VM:

```bash
vagrant ssh sitea-web -c "ping -c4 10.15.15.1"   # peer OPNsense LAN
```

Documented lab result (`site-a/opnsense/FIREWALL-RULES.md`): tunnel `ESTABLISHED`, `ping 10.15.15.1` → 4/4, 0% loss.

### 12.6 Preflight and hotspot helpers

- `site-a/scripts/preflight.sh` checks tools, KVM, memory, default route, free host ports and WAN addresses. Its WAN checks still use the older `192.168.0.11/.50` values and ports `2201–2204`; update before relying on it for the current lab.
- `site-a/scripts/hotspot-test.sh` checks whether two PCs on the same phone hotspot can reach each other.
- `site-a/scripts/hotspot-ipsec.sh` automates Site A WAN/IPsec changes on a hotspot and serves a setup script to the remote peer.

---

## 13. Results

### Documented working capabilities

| Capability | Evidence |
|---|---|
| Public web through OPNsense DNAT, VIP, HAProxy | HTTP 200 recorded during lab validation |
| Keepalived VIP failover and preemption | `validate.sh` checks (6 checks) |
| HAProxy backend health check | 503 with backend down, recovery to 200 during lab validation |
| MySQL is not published on the WAN | `nc` to port 3306 times out (test 4) |
| Site A k3s single node, Traefik + ServiceLB, 2 web pods | node Ready, 2 pods and HAProxy target `10.0.2.9:80` recorded |
| Monitoring stack deployed | kube-prometheus-stack 96.2.1; exporters and dashboards defined; `mysql_up=1` / `haproxy_up=1` recorded |
| IPsec endpoint and tunnel | IKE/Child SA values and rules in `site-a/opnsense/FIREWALL-RULES.md`; tunnel ESTABLISHED and 4/4 pings to `10.15.15.1` recorded |
| MySQL primary preparation | GTID, `server-id=1`, `repl` user configured manually on Site A |

### Not yet demonstrated / incomplete

- MySQL replica and replication failover (not included in this repository).
- Automated backups/restore and any measured RPO/RTO.
- HTTPS/TLS publication.
- Fully offline provisioning (roles fetch k3s/Helm online).
- Verified application content in the k3s pods (see below).

---

## 14. Troubleshooting

| Symptom | Likely cause | Fix |
|---|---|---|
| `VERR_VMX_IN_VMX_ROOT_MODE` | KVM owns VT-x | `sudo modprobe -r kvm_intel kvm` |
| Ubuntu VM freezes early | VirtualBox 7.0.16 + paravirt | Already set `--paravirtprovider none` |
| OPNsense `BTX halted` | BIOS boot instead of UEFI | Recreate with `--firmware efi` (`create-vm.sh` does) |
| Installer lists only `ada0` | Target disk missing | Recreate VM; target is SATA port 1 (`ada1`) |
| OPNsense boots the installer again | Installer medium still attached | `./use-installed-disk.sh sitea-opnsense` |
| Host cannot ARP the WAN IP | Wrong bridged interface or Wi-Fi bridging restrictions | `VBoxManage modifyvm sitea-opnsense --bridgeadapter1 <iface>`; use Ethernet or a hotspot/private LAN |
| `ping` WAN fails but ARP resolves | ICMP to WAN filtered by policy | Test with `curl` after DNAT |
| HTTP 200 from LAN, timeout from WAN | DNAT missing, no Pass association, or private/bogon block enabled | Check DNAT, filter association, WAN interface options |
| VMs have no Internet | Route still via Vagrant NAT or OPNsense down | Start OPNsense; run `ansible-playbook ansible/network.yml` |
| `apt` fails in Ansible | No route/DNS to Internet | Verify OPNsense and `network.yml`; apt is forced IPv4 |
| MySQL listening on `127.0.0.1` | `zz-lan.cnf` not applied | `ansible-playbook ansible/site.yml --tags mysql`; verify `/etc/mysql/mysql.conf.d/zz-lan.cnf` |
| MySQL `Access denied` from k3s pod | Pod egress uses node IP `10.0.2.9`, grant missing | Add `app@10.0.2.9` grant manually; consider automating in role |
| HAProxy does not start on backup | VIP not local and non-local bind disabled | Ensure `/etc/sysctl.d/90-nonlocal-bind.conf` (`ip_nonlocal_bind=1`) |
| Both HAProxy nodes hold the VIP | Different `vrid`/password or multicast VRRP | Same `vrid`/`auth_pass`, unicast peers, inspect `tcpdump -ni enp0s8 vrrp` |
| VIP remains on a dead HAProxy | Track-script weight too small | Priority + weight must be `<` backup priority (`110−20`, `150−60`) |
| IPsec `AUTHENTICATION_FAILED` | PSK differs or IDs swapped | Make `.psk` identical on both sides; check local/remote IDs |
| IPsec `NO_PROPOSAL_CHOSEN` | Algorithms/DH mismatch | Align IKE/ESP proposals and group 14 on both firewalls |
| IPsec `TS_UNACCEPTABLE` | Local/remote subnets not mirrored | Mirror the local/remote subnets on the peer; verify `10.0.2.0/24` ↔ `10.15.15.0/24` |
| Tunnel up, ping blocked | No rule on `enc0`, or WAN rules missing | Add pass on IPsec interface; ensure WAN UDP 500/4500/ESP from peer |
| Tunnel never establishes on campus Wi-Fi | Wi-Fi isolates clients / blocks peer traffic | Use a private LAN or phone hotspot; test with `hotspot-test.sh` |
| Tunnel drops after WAN change | Static WAN/peer rules stale | Update WAN via `set-ips.py` and IPsec/remote/firewall source addresses |
| k3s pod `ImagePullBackOff` | Image not imported or tag mismatch | Verify `/tmp/sitegateway-web.tar` exists before role run; list containerd images with `sudo k3s ctr -n k8s.io images ls` and look for `sitegateway`; manifest expects `docker.io/library/sitegateway-web:1` |
| k3s node `NotReady` | Service down / VM resources | `systemctl status k3s`, `journalctl -u k3s`, check disk/RAM; restart `k3s` |
| Public web 503 after k3s cutover | HAProxy health check failing / Traefik or pods down | Check `curl http://10.0.2.9/`, `kubectl -n kube-system get pods`, ingress/service, HAProxy stats |
| Grafana pod not ready / 2/3 | Dashboard sidecar indexing / memory limits after Helm upgrade | Check pod events/logs; raise Grafana limits or disable dashboard sidecar and re-import dashboards |
| Prometheus target down (`mysql_up`/`haproxy_up`) | Exporter pod/credentials/scrape URI | `kubectl -n monitoring get pods,svc,servicemonitor`; verify MySQL exporter user and HAProxy `:8404/stats` from pod network |
| `validate.sh` tests wrong WAN | Script default is legacy `192.168.0.11` | Run with `WAN=192.168.1.12 ./scripts/validate.sh` |
| `preflight.sh` reports wrong IPs | Hard-coded legacy `192.168.0.x` / 4-VM ports | Update script or treat those checks as advisory |

---

## 15. Limitations and Future Improvements

### Limitations (current state of the repository)

| Limitation | Detail | Suggested improvement |
|---|---|---|
| **k3s image packaging is not included** | Manifest expects `docker.io/library/sitegateway-web:1`; the repository contains no application image build or image archive | Add a reproducible Dockerfile/build script that bundles the PHP app and tag it `sitegateway-web:1` |
| **Single-node k3s** | No HA control plane, no second worker; `local-path` storage is node-bound | Add a second worker / three-server embedded-etcd cluster; use network storage |
| **Monitoring partially verified** | Grafana was 2/3 ready after a Helm upgrade; no Alertmanager/rules; Prometheus retention 6h | Fix resources/sidecar, add alert rules and Alertmanager, tune retention/storage |
| **Offline install not included** | Roles fetch k3s/Helm/chart from the Internet; airgap assets are not versioned | Add airgap install tasks and a local chart repo/mirrored images |
| **Manual OPNsense steps** | Firewall, DNAT, Unbound and IPsec are configured through the GUI/console, not Ansible | Automate via OPNsense API/collection or templated config backups |
| **Manual MySQL state** | k3s grant (`app@10.0.2.9`), exporter user, replication user/config are not in Ansible | Add variables/tasks to `roles/mysql`; manage credentials with Vault |
| **No MySQL replica** | Primary was prepared for replication, but no replica stack is included | Add a replica playbook/VM or document an external replica |
| **No backup/restore pipeline** | RPO/RTO are design notes; no automated backup or restore test | `mysqldump` + binlog shipping timer, restore test script, retention policy |
| **No automatic site failover** | IPsec peer is external; no failover automation | External health-checked DNS/GSLB, automated promotion with fencing |
| **Legacy Apache tier remains** | `sitea-web` still provisioned and used by tests/tunnels | Remove it after migrating tests/tunnels, or formally repurpose it as bastion |
| **Stale addresses in legacy files** | `README.fr.md`, `site-a/opnsense/README.md`, `group_vars` and scripts still default to `192.168.0.x` and 4-VM port ranges | Align all defaults to `192.168.1.12` and the 5-VM layout |
| **Idempotence warnings** | k3s `kubectl apply` and monitoring `kubectl apply` are marked `changed` every run | Use `kubectl apply --prune` with diff detection or a supported Kubernetes module |
| **HTTP only** | Validated DNAT is TCP 80; no TLS rule or certificate | Add DNAT 443, TLS termination/certificates, HTTP→HTTPS redirect |
| **Placeholder credentials** | Tracked files use `CHANGE_ME_*` placeholders; no secret manager is integrated | Ansible Vault / Kubernetes Secrets / external secret manager |
| **Single WAN link / Wi-Fi dependency** | VirtualBox bridging over Wi-Fi can be unreliable; campus Wi-Fi blocks peer traffic | Prefer Ethernet/hotspot; document host-specific bridge setup |

### Proposed roadmap

1. Add a reproducible `sitegateway-web:1` container image build.
2. Externalize credentials and remove placeholders from tracked files.
3. Add backup/restore automation with binlog shipping and a periodic restore test.
4. Make OPNsense configuration reproducible (API automation) and align legacy addresses/scripts.
5. Add a second k3s node and a real monitoring alerting path.
6. Implement TLS on 443 and an automated or documented DNS-based failover.
7. Add a MySQL replica / second-site playbook if the two-site design is expanded.

### Diagrams to create

The existing `docs/architecture_en.gif` and `docs/architecture_fr.gif` illustrate the pre-k3s architecture (DNAT/VIP/HA/IPsec). For a recruiter-ready README/GitHub view, create:

| Suggested file | Content |
|---|---|
| `docs/architecture-k3s.svg` | Site A diagram with k3s, monitoring and MySQL (the Mermaid diagram in §2.1 is the source) |
| `docs/web-flow-k3s.svg` | Packet path with ports: client → OPNsense → VIP → HAProxy → k3s ServiceLB/Traefik → pod → MySQL |
| `docs/monitoring-flow.svg` | Prometheus scrape targets, exporters, NodePorts and Grafana queries |

Store them in `docs/` and reference them from the README if exported from Mermaid/draw.io.

---

## 16. Documentation and References

| Document | Language | Purpose |
|---|---|---|
| [`README.fr.md`](README.fr.md) | French | Legacy French guide (pre-k3s architecture) |
| [`site-a/opnsense/FIREWALL-RULES.md`](site-a/opnsense/FIREWALL-RULES.md) | French | Validated Site A firewall, NAT and IPsec rules |
| [`site-a/opnsense/README.md`](site-a/opnsense/README.md) | English | OPNsense VM creation/install/GUI (older addressing; algorithm proposals differ from validated rules) |

Existing diagrams: `docs/architecture_en.gif`, `docs/architecture_fr.gif` (pre-k3s architecture).

---

## 17. Credits

Academic project — **SiteGateway: Site A secure infrastructure lab with OPNsense, IPsec, HAProxy/Keepalived, k3s and MySQL**.

- **Course:** Infrastructure IT — Faculté des Sciences de Sfax, 2026–2027

No license file is present in the repository.
