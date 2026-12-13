# Runs inside the OpenBao pod. stdin: the token (never an argument, so it does
# not show up in process lists). Arguments: domain, CA name, CA ttl, cert ttl.
# Safe to repeat: an existing CA is kept.
set -eu
IFS= read -r BAO_TOKEN
export BAO_TOKEN
domain=$1 name=$2 ca_ttl=$3 cert_ttl=$4

bao token lookup >/dev/null

mounts=$(bao secrets list -format=json)
if ! echo "$mounts" | grep -q '"pki/"'; then
  bao secrets enable -path=pki -max-lease-ttl="$ca_ttl" pki >/dev/null
fi

# `list` fails both when there is no issuer and on real errors; only the
# former may create a CA.
if ! issuers=$(bao list pki/issuers 2>&1); then
  case $issuers in
    *"No value found"*) ;;
    *) echo "$issuers" >&2; exit 1 ;;
  esac
  # Name constraint: devices that trust this CA trust it for this domain only.
  bao write pki/root/generate/internal common_name="$name" issuer_name=root \
    ttl="$ca_ttl" key_type=ec key_bits=256 max_path_length=0 \
    permitted_dns_domains="$domain" >/dev/null
  echo CA_CREATED
fi

bao write pki/roles/server allowed_domains="$domain" allow_subdomains=true \
  allow_bare_domains=true allow_wildcard_certificates=true allow_ip_sans=false \
  key_type=ec key_bits=256 server_flag=true client_flag=false \
  ttl="$cert_ttl" max_ttl="$cert_ttl" >/dev/null
