# Site A — règles pare-feu et IPsec (état validé)

Document de référence des règles qui font fonctionner le site public et le
tunnel IPsec entre **Site A** et **Site B**.

Dernière validation : tunnel `ESTABLISHED`, ping `10.0.2.7` → `10.15.15.1`
à 0 % de perte.

## 1. Adressage

| Élément | Site A | Site B |
|---|---|---|
| WAN (em0) | `192.168.1.12/24` | `192.168.1.50/24` |
| Passerelle WAN | `192.168.1.1` | `192.168.1.1` |
| LAN (em1) | `10.0.2.0/24` | `10.15.15.0/24` |
| OPNsense LAN | `10.0.2.1` | `10.15.15.1` |
| VIP (HAProxy) | `10.0.2.100` | `10.15.15.100` |
| web | `10.0.2.7` | `10.15.15.7` |
| mysql | `10.0.2.8` | `10.15.15.8` |
| HAProxy master / backup | `10.0.2.5` / `10.0.2.6` | `10.15.15.10` / `10.15.15.11` |

## 2. Règles WAN de Site A (`em0`)

Le pare-feu n'accepte l'IPsec que depuis l'adresse WAN de Site B
(`192.168.1.50`) :

| # | Action | Protocole | Source | Destination | Port | Rôle |
|---|---|---|---|---|---|---|
| 1 | Pass | UDP | `192.168.1.50` | WAN address | 500 | IKE |
| 2 | Pass | UDP | `192.168.1.50` | WAN address | 4500 | IPsec NAT-T |
| 3 | Pass | ESP | `192.168.1.50` | WAN address | — | trafic ESP |

Lignes actives (`pfctl -sr`) :

```
pass in log quick on em0 reply-to (em0 192.168.1.1) inet proto udp \
  from 192.168.1.50 to (em0) port = isakmp keep state

pass in log quick on em0 reply-to (em0 192.168.1.1) inet proto udp \
  from 192.168.1.50 to (em0) port = ipsec-nat-t keep state

pass in log quick on em0 reply-to (em0 192.168.1.1) inet proto esp \
  from 192.168.1.50 to (em0) keep state
```

GUI : **Firewall → Rules → WAN**.

> Important : les règles sont limitées à la source `192.168.1.50`. Si l'adresse
> WAN de Site B change, il faut mettre à jour ces trois règles.

## 3. Règles IPsec (`enc0`)

Elles autorisent le trafic **à l'intérieur** du tunnel :

| # | Action | Interface | Source | Destination |
|---|---|---|---|---|
| 4 | Pass | `enc0` | `10.15.15.0/24` (LAN B) | `10.0.2.0/24` (LAN A) |
| 5 | Pass | `enc0` | any | any (retour) |

Lignes actives :

```
pass in log quick on enc0 inet from 10.15.15.0/24 to 10.0.2.0/24 \
  flags S/SA keep state

pass out log on enc0 all flags S/SA keep state
```

GUI : **Firewall → Rules → IPsec**.

## 4. NAT et redirection de port (DNAT)

Le site public est publié sur le WAN et redirigé vers la VIP :

```
rdr pass on em0 inet proto tcp from any to (em0) port = http \
  -> 10.0.2.100 port 80
```

- GUI : **Firewall → NAT → Port Forward**
  - Interface : WAN
  - Protocole : TCP
  - Destination : WAN address, port 80
  - Redirection : `10.0.2.100`, port 80
  - Filter rule association : **Pass**

Aucune redirection n'existe pour **3306** : MySQL n'est pas exposé sur le WAN.

NAT sortant (automatique) :

```
nat on em0 inet from (em1:network) to any port = isakmp -> (em0:0) static-port
nat on em0 inet from (em1:network) to any -> (em0:0) port 1024:65535
```

Le `static-port` sur ISAKMP est nécessaire pour que l'IPsec fonctionne
derrière le NAT.

## 5. Côté Site B (règles symétriques)

Sur le pare-feu de B, il faut l'équivalent, avec la source `192.168.1.12` :

```
pass in on WAN proto udp from 192.168.1.12 to (WAN) port 500
pass in on WAN proto udp from 192.168.1.12 to (WAN) port 4500
pass in on WAN proto esp from 192.168.1.12 to (WAN)

pass in on enc0 from 10.0.2.0/24 to 10.15.15.0/24
pass out on enc0 all
```

GUI : **Firewall → Rules → WAN** et **Firewall → Rules → IPsec**.

## 6. Connexion IPsec

| Paramètre | Valeur |
|---|---|
| Version | IKEv2 |
| Local / distant | `192.168.1.12` ↔ `192.168.1.50` |
| Authentification | Pre-Shared Key (PSK) |
| IKE | `AES_CBC-256` / `HMAC_SHA2_256` / `MODP_2048` |
| Rekey IKE | 14400 s |
| ESP | `AES_CBC-256` / `HMAC_SHA2_256` |
| Rekey ESP | 3600 s |
| Réseaux | `10.0.2.0/24` ↔ `10.15.15.0/24` |
| NAT-T | actif (UDP 4500) |

La PSK est stockée dans le fichier `.psk` à la racine du dépôt (non versionné).
Elle doit être **identique** sur A et B.

## 7. Vérification

Sur OPNsense A (console ou SSH) :

```sh
swanctl --list-conns
swanctl --list-sas
```

Attendu :

```
IKE SA   : ESTABLISHED
Child SA : INSTALLED
local  10.0.2.0/24
remote 10.15.15.0/24
```

Ping entre les LAN (depuis la VM web de A) :

```bash
ping -c 4 10.15.15.1     # OPNsense LAN de B
ping -c 4 10.15.15.7     # VM web de B (si allumée)
```

## 8. Remarques

- Le WAN de Site A est **statique** : si le réseau change, il faut le mettre à
  jour (`site-a/opnsense/set-ips.py`) et mettre à jour les règles WAN + la
  connexion IPsec avec la nouvelle adresse de B.
- Les interfaces WAN doivent avoir **Block private networks** et
  **Block bogon networks** désactivés (réseau de labo privé).
- Le tunnel utilise **NAT-T** : les deux pare-feux sont derrière le même
  routeur `192.168.1.1`.
- Le site public reste accessible sur `http://192.168.1.12` et la GUI sur
  `https://127.0.0.1:8443` (tunnel SSH via `sitea-web`).
