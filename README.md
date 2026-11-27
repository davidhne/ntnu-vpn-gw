# ntnu-vpn-gw

En liten, alltid-på VPN-gateway hjemme som sender **bare NTNU-trafikk** (`129.241.0.0/16`) gjennom NTNU-VPN, for alle enhetene på hjemmenettet. Du slipper å skru på VPN på hver maskin. Alt annet går rett ut på internett som før.

- Logg inn én gang med `ntnu-gw send` (e-post, passord og MFA i terminalen), så holder gatewayen tunnelen oppe til sesjonen utløper, inntil 14 dager.
- Fungerer med NTNU sin Microsoft-innlogging (SAML) og kontoer med passkeys.
- Hvis tunnelen dør, går NTNU-trafikken ut på vanlig internett (fail-open). Ingenting blir borte, men tjenester som krever VPN slutter å svare til du logger inn igjen.

```
klient ──> ruter ──[dst 129.241.0.0/16]──> gateway ──tun0 (NAT)──> NTNU
              │                               └─ tunnel nede: ut på internett
              └─[alt annet + vpn.ntnu.no]──> internett
```

> **NB:** VPN-tilgangen er knyttet til din personlige NTNU-bruker. Alle på nettet som sender trafikk til NTNU går ut med din tunnel. Begrens hvilke nett ruteren sender til gatewayen, og følg NTNU sitt IT-reglement.

## Hva som trengs

| Del | Krav |
|---|---|
| **Gateway** | Debian 12/13, f.eks. en Proxmox-LXC (256 MB RAM holder) med `/dev/net/tun`. Root-ssh med nøkkel. |
| **Ruter** | Policy-based routing, eller statisk rute per klient. Se [docs/ruter.md](docs/ruter.md). Hvis egen ruter ikke har mulighet, vurder virtualisering. |
| **Laptop** | Linux med Python 3.10+ (evt. WSL for Windows), `ssh`, `traceroute`, `curl`. Brukes bare til å logge inn. Testet på Fedora 44 (Python 3.14). |

## Oppsett

### 1. Gateway (Proxmox-LXC)

```bash
# på Proxmox-hosten. Tilpass ID, storage, bridge/VLAN og IP
pveam update && pveam available | grep debian-13      # finn malnavnet, last ned med pveam download
pct create 302 local:vztmpl/<debian-13-standard-mal>.tar.zst \
  --hostname ntnu-vpn-gw --cores 1 --memory 256 --rootfs local-lvm:4 \
  --net0 name=eth0,bridge=vmbr0,ip=192.168.50.10/24,gw=192.168.50.1 \
  --unprivileged 1 --features nesting=1 --onboot 1 \
  --ssh-public-keys ~/.ssh/id_ntnu-vpn-gw.pub
pct set 302 --dev0 /dev/net/tun
pct start 302
```

Annen Debian-maskin går også fint. Den trenger bare `/dev/net/tun`.

### 2. Laptop

```bash
git clone git@github.com:davidhne/ntnu-vpn-gw.git && cd ntnu-vpn-gw
./install-laptop.sh                  # venv med innloggingsmotoren + ~/.local/bin/ntnu-gw
$EDITOR ~/.config/ntnu-gw/config     # NTNU_GW_SSH, NTNU_GW_IP, NTNU_USER
```

Legg gatewayen i `~/.ssh/config` (se `config.example`).

### 3. Installer gatewayen

```bash
./deploy-gateway.sh                  # eller: ./deploy-gateway.sh <ssh-host>
```

Installerer `openconnect`, `vpnc-scripts`, `nftables` og `curl`, kopierer `gateway/lxc/` til `/`, og slår på `ntnu-vpn.service` og keepalive-timeren. Kjør scriptet på nytt etter endringer.

### 4. Ruteren

Se [docs/ruter.md](docs/ruter.md). Eksempel for EdgeRouter, og alternativer for OpenWrt, pfSense og ruter uten PBR.

### 5. Logg inn

```
$ ntnu-gw send
NTNU-e-post: <brukernavn>@<stud.ntnu.no>
Passord:
Logger inn mot vpn.ntnu.no ...
  Microsoft: Sign in
  Microsoft: Verify your identity
  Velger godkjenning i appen
      ┌────────────────────────────┐
      │  Tall i Authenticator:  XX │
      └────────────────────────────┘
Cookie sendt, venter på tunnel ...
Tunnel oppe:
```

Sjekk så med `ntnu-gw test`.

## Bruk

```bash
ntnu-gw send     # logg inn og start tunnelen (når den er nede / hver 14. dag)
ntnu-gw status   # ON/OFF + tunnel-IP, NTNU-DNS, idle-timeout
ntnu-gw test     # rute via gatewayen + HTTP mot git.ntnu.no, it2810, llm.hpc
ntnu-gw logs     # journalen til tjenesten
ntnu-gw stop
```

Flere nett gjennom tunnelen: legg CIDR-en i `/etc/ntnu-vpn/whitelist` på gatewayen (`systemctl restart ntnu-vpn`), **og** i ruterens PBR-regel.

## Hvordan det virker

### Innlogging (laptop)
NTNU-VPN (Cisco ASA, `vpn.ntnu.no`) bruker Microsoft-SSO og tilbyr bare *innebygd* innloggingsvindu. Vanlig `openconnect --authenticate` feiler derfor med «No SSO handler», og `--external-browser` hjelper ikke.

`gateway/laptop/ntnu-sso-auth` kjører innloggingen i en **skjult** nettleser. Det er Qt WebEngine-motoren fra [openconnect-sso](https://github.com/vlaci/openconnect-sso), men uten openconnect-sso sitt eget program:
- E-post og passord leses i terminalen og sendes via pipe. De lagres ingen steder: ikke i keyring, config eller cookies (Qt6-profilen er off-the-record).
- Kontoer med passkeys sendes av Microsoft rett til «Face, fingerprint, PIN or security key» uten passordvalg. Scriptet skjuler derfor WebAuthn for siden, og da tilbyr Microsoft passord.
- MFA: velger godkjenning i Authenticator og viser tallet i terminalen. Ellers spør det om engangskode. Ny forespørsel sendes automatisk hvis du ikke rekker å godkjenne.
- Resultatet er en sesjonscookie som sendes over ssh til gatewayen (`/etc/ntnu-vpn/cookie.env`, chmod 600).

### Gateway
- `ntnu-vpn.service` kjører openconnect med cookien. Den kobler til på nytt ved nettbrudd så lenge sesjonen lever, også etter omstart.
- `ntnu-vpn-split` erstatter rutene NTNU pusher (full tunnel) med **whitelisten**. Default route og DNS i gatewayen røres ikke.
- `nftables.conf` videresender bare fra private nett, med masquerade ut `tun0`. Når tunnelen er nede: ut `eth0` (fail-open).
- `ntnu-vpn-keepalive.timer`: NTNU kaster sesjonen etter `Idle-timeout` (3600 s) uten trafikk. Timeren sjekker hvert minutt og sender én HTTPS-forespørsel gjennom tunnelen når det har vært stille i en tredjedel av den tiden.
- Når sesjonen er død, prøver systemd tre ganger og kjører så `ntnu-vpn-notify` én gang. Den logger, og kan sende Telegram-varsel: se `/etc/ntnu-vpn/notify.env.example`.

### Fakta om NTNU-VPN
- AnyConnect via openconnect: useragent `AnyConnect Linux_64 <versjon>` og samme versjon ved innlogging og tilkobling (`ACVER`, standard 4.7.00136).
- TLS 1.3 mot ASA-en feiler med GnuTLS. Gatewayen tvinger TLS 1.2 (`/etc/ntnu-vpn/gnutls-tls12.config`).
- `vpn.ntnu.no` (129.241.78.12) redirecter til `vpn1.ntnu.no` (129.241.78.10).

## Feilsøking

| Symptom | Årsak / tiltak |
|---|---|
| `No SSO handler` | Du bruker vanlig openconnect. Bruk `ntnu-gw send`. |
| Står fast på «Face, fingerprint, PIN or security key» | Skal håndteres. Kjør `NTNU_SSO_DUMP=/tmp/side.html ntnu-gw send` og se på siden. |
| `Cookie was rejected by server` i `ntnu-gw logs` | Sesjonen er død (idle-timeout eller utløpt). Kjør `ntnu-gw send`. |
| Innloggingen henger | `NTNU_SSO_SHOW=1 ntnu-gw send` viser vinduet. `NTNU_SSO_DRYRUN=1` stopper ved passordfeltet uten å sende passord. |
| Rute ikke via gatewayen | Ruterens PBR, eller du er ikke på hjemmenettet. Se `docs/ruter.md`. |
| `/dev/net/tun mangler` | Proxmox: `pct set <id> --dev0 /dev/net/tun`. |

## Filer

```
install-laptop.sh          venv + ntnu-gw på laptopen
deploy-gateway.sh          installer/oppdater gatewayen over ssh
config.example             -> ~/.config/ntnu-gw/config
gateway/laptop/ntnu-gw     kommandoen
gateway/laptop/ntnu-sso-auth  skjult SSO-innlogging (Python, Qt WebEngine)
gateway/lxc/               speiles til / på gatewayen
docs/ruter.md              ruteroppsett
```

## Lisens

MIT, se [LICENSE](LICENSE). Ikke tilknyttet NTNU.
