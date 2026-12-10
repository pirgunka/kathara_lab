#!/bin/bash

# Wait for RADIUS CNSA 2.0 CA certificate to be generated and shared
for i in $(seq 1 40); do
    if [ -s /shared/radius-cnsa2-ca.crt ]; then
        break
    fi
    sleep 1
done
sleep 3

pkill -x wpa_supplicant || true
mkdir -p /run/wpa_supplicant
ip link set eth0 up
ip -4 addr flush dev eth0

OPENSSL_CONF=/etc/cnsa2-openssl.cnf \
wpa_supplicant \
    -B \
    -D wired \
    -i eth0 \
    -c /etc/wpa_supplicant-cnsa2.conf \
    -f /tmp/wpa-cnsa2.log \
    -dd

# Wait for 802.1X authentication success, then obtain IP via DHCP (VLAN 40)
for i in $(seq 1 30); do
    if wpa_cli -p /run/wpa_supplicant -i eth0 status 2>/dev/null | grep -q "Supplicant PAE state=AUTHENTICATED"; then
        dhclient -1 eth0 || true
        echo "nameserver 10.34.10.53" > /etc/resolv.conf
        break
    fi
    sleep 1
done
