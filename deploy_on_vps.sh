#!/bin/bash
set -e

LAB_DIR="/root/kathara-networking-security-lab"
cd "$LAB_DIR"

echo "=== [1/5] Fixing line endings (CRLF -> LF) ==="
find "$LAB_DIR" -type f \( -name "*.startup" -o -name "*.sh" -o -name "*.conf" -o -name "*.cnf" -o -name "sql" -o -name "Dockerfile*" \) -exec sed -i 's/\r$//' {} +
chmod +x "$LAB_DIR"/*.startup "$LAB_DIR"/shared/*.sh "$LAB_DIR"/deploy_on_vps.sh

echo "=== [2/5] Starting MySQL 8.0 for FreeRADIUS SQL (172.17.0.1:3306) ==="
MYSQL_PASS="${MYSQL_PASSWORD:-CHANGE_ME_MYSQL_PASSWORD}"
if ! docker ps -a --format '{{.Names}}' | grep -qx "kathara-radius-mysql"; then
    docker run -d \
        --name kathara-radius-mysql \
        --restart unless-stopped \
        -e MYSQL_ROOT_PASSWORD="${MYSQL_ROOT_PASSWORD:-CHANGE_ME_ROOT_PASSWORD}" \
        -e MYSQL_DATABASE=radius \
        -e MYSQL_USER=radius \
        -e MYSQL_PASSWORD="$MYSQL_PASS" \
        -p 3306:3306 \
        mysql:8.0 \
        --default-authentication-plugin=mysql_native_password
else
    docker start kathara-radius-mysql >/dev/null 2>&1 || true
fi

echo "Waiting for MySQL to accept connections..."
for i in $(seq 1 40); do
    if docker exec kathara-radius-mysql mysqladmin ping -h 127.0.0.1 -u radius -p"$MYSQL_PASS" --silent 2>/dev/null; then
        break
    fi
    sleep 2
done

# Initialize FreeRADIUS SQL tables & student account
docker exec -i kathara-radius-mysql mysql -u radius -p"$MYSQL_PASS" radius <<'SQL'
CREATE TABLE IF NOT EXISTS radcheck (
  id int unsigned NOT NULL AUTO_INCREMENT,
  username varchar(64) NOT NULL DEFAULT '',
  attribute varchar(64) NOT NULL DEFAULT '',
  op char(2) NOT NULL DEFAULT '==',
  value varchar(253) NOT NULL DEFAULT '',
  PRIMARY KEY (id),
  KEY username (username(32))
);
CREATE TABLE IF NOT EXISTS radreply (
  id int unsigned NOT NULL AUTO_INCREMENT,
  username varchar(64) NOT NULL DEFAULT '',
  attribute varchar(64) NOT NULL DEFAULT '',
  op char(2) NOT NULL DEFAULT '=',
  value varchar(253) NOT NULL DEFAULT '',
  PRIMARY KEY (id),
  KEY username (username(32))
);
CREATE TABLE IF NOT EXISTS radgroupcheck (
  id int unsigned NOT NULL AUTO_INCREMENT,
  groupname varchar(64) NOT NULL DEFAULT '',
  attribute varchar(64) NOT NULL DEFAULT '',
  op char(2) NOT NULL DEFAULT '==',
  value varchar(253) NOT NULL DEFAULT '',
  PRIMARY KEY (id),
  KEY groupname (groupname(32))
);
CREATE TABLE IF NOT EXISTS radgroupreply (
  id int unsigned NOT NULL AUTO_INCREMENT,
  groupname varchar(64) NOT NULL DEFAULT '',
  attribute varchar(64) NOT NULL DEFAULT '',
  op char(2) NOT NULL DEFAULT '=',
  value varchar(253) NOT NULL DEFAULT '',
  PRIMARY KEY (id),
  KEY groupname (groupname(32))
);
CREATE TABLE IF NOT EXISTS radusergroup (
  id int unsigned NOT NULL AUTO_INCREMENT,
  username varchar(64) NOT NULL DEFAULT '',
  groupname varchar(64) NOT NULL DEFAULT '',
  priority int NOT NULL DEFAULT '1',
  PRIMARY KEY (id),
  KEY username (username(32))
);
CREATE TABLE IF NOT EXISTS radpostauth (
  id int NOT NULL AUTO_INCREMENT,
  username varchar(64) NOT NULL DEFAULT '',
  pass varchar(64) NOT NULL DEFAULT '',
  reply varchar(32) NOT NULL DEFAULT '',
  authdate timestamp(6) NOT NULL DEFAULT CURRENT_TIMESTAMP(6),
  class varchar(64) DEFAULT NULL,
  PRIMARY KEY (id)
);
CREATE TABLE IF NOT EXISTS radacct (
  radacctid bigint NOT NULL AUTO_INCREMENT,
  acctsessionid varchar(64) NOT NULL DEFAULT '',
  acctuniqueid varchar(32) NOT NULL DEFAULT '',
  username varchar(64) NOT NULL DEFAULT '',
  realm varchar(64) DEFAULT '',
  nasipaddress varchar(15) NOT NULL DEFAULT '',
  nasportid varchar(32) DEFAULT NULL,
  nasporttype varchar(32) DEFAULT NULL,
  acctstarttime datetime NULL DEFAULT NULL,
  acctupdatetime datetime NULL DEFAULT NULL,
  acctstoptime datetime NULL DEFAULT NULL,
  acctinterval int DEFAULT NULL,
  acctsessiontime int unsigned DEFAULT NULL,
  acctauthentic varchar(32) DEFAULT NULL,
  connectinfo_start varchar(128) DEFAULT NULL,
  connectinfo_stop varchar(128) DEFAULT NULL,
  acctinputoctets bigint DEFAULT NULL,
  acctoutputoctets bigint DEFAULT NULL,
  calledstationid varchar(50) NOT NULL DEFAULT '',
  callingstationid varchar(50) NOT NULL DEFAULT '',
  acctterminatecause varchar(32) NOT NULL DEFAULT '',
  servicetype varchar(32) DEFAULT NULL,
  framedprotocol varchar(32) DEFAULT NULL,
  framedipaddress varchar(15) NOT NULL DEFAULT '',
  framedipv6address varchar(45) NOT NULL DEFAULT '',
  framedipv6prefix varchar(45) NOT NULL DEFAULT '',
  framedinterfaceid varchar(44) NOT NULL DEFAULT '',
  delegatedipv6prefix varchar(45) NOT NULL DEFAULT '',
  class varchar(64) DEFAULT NULL,
  PRIMARY KEY (radacctid),
  UNIQUE KEY acctuniqueid (acctuniqueid),
  KEY username (username)
);
DELETE FROM radcheck WHERE username='tlsstudent';
INSERT INTO radcheck (username, attribute, op, value) VALUES ('tlsstudent', 'Cleartext-Password', ':=', 'CHANGE_ME_STUDENT_PASSWORD');
SQL

echo "=== [3/5] Building kathara-post-quantum-crypto (Debian 13 + OpenSSL 3.5 PQC) ==="
docker build -f Dockerfile.pqc -t kathara-post-quantum-crypto .

echo "=== [4/5] Cleaning old lab & starting Kathara PQC Lab ==="
kathara lclean -d /root/kathara_ns_lab 2>/dev/null || true
kathara lclean -d "$LAB_DIR" 2>/dev/null || true
kathara lstart -d "$LAB_DIR" --noterminals

echo "Waiting 15 seconds for FreeRADIUS (ML-DSA-87 / ML-KEM-1024), hostapd, and nacclient 802.1X auth..."
sleep 15

echo ""
echo "================ VERIFICATION RESULTS ================"
echo "--- [A] OpenSSL PQC Algorithms (radius) ---"
kathara exec -d "$LAB_DIR" radius -- bash -c "openssl version && openssl list -kem-algorithms | grep -i ML-KEM-1024 && openssl list -signature-algorithms | grep -i ML-DSA-87"

echo "--- [B] RADIUS ML-DSA-87 Certificate Check ---"
kathara exec -d "$LAB_DIR" radius -- bash -c "openssl verify -CAfile /etc/freeradius/3.0/certs/cnsa2/ca.crt /etc/freeradius/3.0/certs/cnsa2/server.crt && openssl x509 -in /etc/freeradius/3.0/certs/cnsa2/server.crt -noout -text | grep -E 'Signature Algorithm|Public Key Algorithm'"

echo "--- [C] FreeRADIUS SQL radtest ---"
kathara exec -d "$LAB_DIR" radius -- radtest tlsstudent Student123 127.0.0.1 0 testing123 | grep -E "Access-Accept|Access-Reject" || true

echo "--- [D] Webserver PQC HTTPS (TLS 1.3 + X25519MLKEM768) ---"
kathara exec -d "$LAB_DIR" usermachine -- bash -c "echo '10.34.10.2 webserver.kathara.lab' >> /etc/hosts; curl -s --cacert /shared/webserver-pqc.crt https://webserver.kathara.lab && curl -svk https://webserver.kathara.lab 2>&1 | grep -iE 'SSL connection using|TLSv1.3|MLKEM'"

echo "--- [E] FINAL 2-POINT CHECK: nacclient wpa_cli status (CNSA 2.0 802.1X EAP-TTLS) ---"
kathara exec -d "$LAB_DIR" nacclient -- wpa_cli -p /run/wpa_supplicant -i eth0 status
echo "======================================================"
