#!/bin/sh
# Runs on the laptop (first step of make auto-unseal). Installs a systemd
# socket that hands the encrypted unseal keys to the K3s host and to nobody
# else. It starts with the laptop; no login needed. Only the host's TPM can
# decrypt the file.
#
# Usage: serve-on-laptop.sh add "<host address> ..." | remove
set -eu
action=$1
dir="$HOME/.config/openbao-unseal"
units=/etc/systemd/system
port=8299 # auto_unseal_port in roles/auto_unseal/defaults/main.yml

ufw_active() { command -v ufw >/dev/null 2>&1 && grep -qs '^ENABLED=yes' /etc/ufw/ufw.conf; }

case $action in
add)
  allowed=$2
  mkdir -p "$dir"
  chmod 700 "$dir"

  cat >"$dir/openbao-unseal.socket" <<EOF
# Managed by k3s-ansible (make auto-unseal)
[Unit]
Description=Encrypted OpenBao unseal keys, for the K3s host only

[Socket]
ListenStream=0.0.0.0:$port
Accept=yes
MaxConnections=4
IPAddressDeny=any
IPAddressAllow=$allowed

[Install]
WantedBy=sockets.target
EOF
  cat >"$dir/openbao-unseal@.service" <<EOF
# Managed by k3s-ansible (make auto-unseal)
[Unit]
Description=Send the encrypted OpenBao unseal keys

[Service]
User=$(id -un)
ExecStart=-/usr/bin/cat $dir/keys.cred
StandardInput=null
StandardOutput=socket
StandardError=journal
NoNewPrivileges=yes
ProtectSystem=strict
ProtectHome=read-only
PrivateTmp=yes
EOF

  if cmp -s "$dir/openbao-unseal.socket" "$units/openbao-unseal.socket" \
    && cmp -s "$dir/openbao-unseal@.service" "$units/openbao-unseal@.service" \
    && systemctl is-active --quiet openbao-unseal.socket; then
    echo "Laptop: already offering the encrypted keys to $allowed."
  else
    echo "Laptop: installing the key service (sudo asks for THIS computer's password)."
    sudo install -m 0644 "$dir/openbao-unseal.socket" "$dir/openbao-unseal@.service" "$units/"
    sudo systemctl daemon-reload
    sudo systemctl enable openbao-unseal.socket
    sudo systemctl restart openbao-unseal.socket
    if ufw_active; then
      for a in $allowed; do sudo ufw allow from "$a" to any port "$port" proto tcp; done
    fi
  fi
  ;;
remove)
  if [ -f "$units/openbao-unseal.socket" ]; then
    echo "Laptop: removing the key service (sudo asks for THIS computer's password)."
    if ufw_active; then
      for a in $(sed -n 's/^IPAddressAllow=//p' "$units/openbao-unseal.socket"); do
        sudo ufw delete allow from "$a" to any port "$port" proto tcp || true
      done
    fi
    sudo systemctl disable --now openbao-unseal.socket
    sudo rm -f "$units/openbao-unseal.socket" "$units/openbao-unseal@.service"
    sudo systemctl daemon-reload
  fi
  rm -rf "$dir"
  ;;
*)
  echo "Usage: $0 add \"<host address> ...\" | remove" >&2
  exit 2
  ;;
esac
