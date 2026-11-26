# Ruteren: send NTNU-trafikk til gatewayen

Gatewayen gjør ingenting før ruteren sender trafikk til `129.241.0.0/16` dit. Det som trengs:

1. Trafikk **til** NTNU-nettene (samme liste som `/etc/ntnu-vpn/whitelist`) fra klientnettene skal rutes til gatewayen.
2. **Unntak:** trafikk **fra gatewayen selv** skal rutes normalt. Den må nå `vpn.ntnu.no` direkte, og fallback-trafikken når tunnelen er nede må ut på internett, ikke i loop tilbake.
3. **Unntak (valgfritt):** trafikk **til** VPN-serverne (`129.241.78.10`, `129.241.78.12`) rutes normalt, så en vanlig VPN-klient på en laptop fortsatt virker hjemme.

Det kalles policy-based routing (PBR). Ligger gatewayen i et eget nett/VLAN som ikke har PBR, slipper du unntak 2.

## Ubiquiti EdgeRouter (EdgeOS)

Eksempel med gateway `192.168.50.10` og klientnett på `switch0.10` og `switch0.30`. Bytt til dine interface-navn og IP.

```
configure
set firewall group network-group NTNU_NETS network 129.241.0.0/16
set firewall group address-group NTNU_VPN_SERVERS address 129.241.78.10
set firewall group address-group NTNU_VPN_SERVERS address 129.241.78.12
set protocols static table 10 route 0.0.0.0/0 next-hop 192.168.50.10

set firewall modify NTNU_PBR rule 5  action accept
set firewall modify NTNU_PBR rule 5  source address 192.168.50.10
set firewall modify NTNU_PBR rule 6  action accept
set firewall modify NTNU_PBR rule 6  destination group address-group NTNU_VPN_SERVERS
set firewall modify NTNU_PBR rule 10 action modify
set firewall modify NTNU_PBR rule 10 destination group network-group NTNU_NETS
set firewall modify NTNU_PBR rule 10 modify table 10

set interfaces switch switch0 vif 10 firewall in modify NTNU_PBR
set interfaces switch switch0 vif 30 firewall in modify NTNU_PBR
commit ; save ; exit
```

Rulle tilbake: `delete interfaces switch switch0 vif <N> firewall in modify` for hvert interface, så `commit ; save`.

Tips: ta backup først (`cp /config/config.boot /config/config.boot.pre-ntnu`). `vyatta-cfg-cmd-wrapper` over ssh feiler på enkelte noder, f.eks. `interfaces wireguard`. Gjør slike endringer interaktivt.

### Via WireGuard borte
Legg `NTNU_PBR` på WireGuard-interfacet også (`set interfaces wireguard wg0 firewall in modify NTNU_PBR`), og ta med `129.241.0.0/16` i `AllowedIPs` på klientene.

## Andre rutere

Prinsippet er det samme: en regel som matcher destinasjon `129.241.0.0/16` og sender til gatewayen, med unntak for kilde = gatewayen.

- **OpenWrt:** `pbr`-pakken, eller `ip rule` + egen routing-tabell.
- **pfSense/OPNsense:** firewall-regel på LAN med gateway = NTNU-gatewayen, og en regel over den som unntar gatewayens egen IP.
- **Ingen PBR på ruteren:** legg ruten på hver klient i stedet, f.eks. `sudo ip route add 129.241.0.0/16 via 192.168.50.10` (Linux) eller `route -p add 129.241.0.0 mask 255.255.0.0 192.168.50.10` (Windows). Da trengs ingen unntak, fordi gatewayen ikke selv bruker ruten.

## Sjekk

```
traceroute -n 129.241.100.10     # hopp 2 skal være gatewayen
traceroute -n vpn.ntnu.no        # skal IKKE gå via gatewayen
ntnu-gw test
```
