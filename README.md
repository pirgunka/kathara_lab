# Kathará Networking Security Lab (Post-Quantum Cryptography & CNSA 2.0 802.1X)

Complete Kathará network security laboratory implementing:
1. **Open vSwitch (OVS) VLAN 10** aggregation (`switch`), **Technitium DNS** (`10.34.10.53`), and client (`usermachine`).
2. **Post-Quantum HTTPS (`webserver`, `10.34.10.2`)** on Debian 13 (OpenSSL 3.5 + Nginx):
   - RSA-3072 X.509 certificate (`SHA-384`)
   - Enforced **TLS 1.3** with hybrid post-quantum key exchange **`X25519MLKEM768`** and **`TLS_AES_256_GCM_SHA384`**.
3. **CNSA 2.0 Post-Quantum IEEE 802.1X NAC (`nacclient` ↔ `router` ↔ `radius` ↔ MySQL)**:
   - FreeRADIUS 3.0 backed by **MySQL SQL (`radcheck`)** authentication.
   - **ML-DSA-87** post-quantum CA & server certificates (`/etc/freeradius/3.0/certs/cnsa2/`).
   - **EAP-TTLS (Phase 2 PAP)** over **TLS 1.3** enforcing **`MLKEM1024`**, **`mldsa87`**, and **`TLS_AES_256_GCM_SHA384`** via dedicated `cnsa2-openssl.cnf` on both `radius` and `nacclient`.
   - Wired 802.1X authenticator (`hostapd`) + VLAN 40 DHCP (`10.34.40.x`) on `router`.

## Quick Start
```bash
chmod +x deploy_on_vps.sh
./deploy_on_vps.sh
```

## Verification Commands
```bash
# 1. Verify PQC HTTPS (TLS 1.3 + X25519MLKEM768) from usermachine
curl --cacert /shared/webserver-pqc.crt https://webserver.kathara.lab
curl -kv https://webserver.kathara.lab

# 2. Verify FreeRADIUS SQL auth from radius
radtest tlsstudent Student123 127.0.0.1 0 testing123

# 3. Verify CNSA 2.0 802.1X EAP-TTLS authentication from nacclient
wpa_cli -p /run/wpa_supplicant -i eth0 status
```
