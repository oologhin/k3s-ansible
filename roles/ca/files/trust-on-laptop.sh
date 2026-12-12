#!/bin/sh
# Runs on the laptop (make trust-ca, also the last step of make ca). Makes
# Chrome/Chromium and the command-line tools trust the root certificate that
# `make ca` saved, or forget it. Does nothing, and asks for no password, when
# it is already done.
#
# Usage: trust-on-laptop.sh add|remove <domain>
set -eu
action=$1
domain=$2
name="$domain Root CA"
crt="$HOME/$domain-ca.crt"
nssdb="$HOME/.pki/nssdb"

if [ -d /usr/local/share/ca-certificates ]; then # Debian, Ubuntu
  system="/usr/local/share/ca-certificates/$domain-ca.crt"
  update="update-ca-certificates"
else # Fedora, RHEL
  system="/etc/pki/ca-trust/source/anchors/$domain-ca.crt"
  update="update-ca-trust"
fi

fingerprint() { openssl x509 -noout -fingerprint -sha256 2>/dev/null || true; }

forget_in_chrome() {
  while certutil -d "sql:$nssdb" -L -n "$name" >/dev/null 2>&1; do
    certutil -d "sql:$nssdb" -D -n "$name"
  done
}

case $action in
add)
  [ -f "$crt" ] || { echo "$crt not found. Run \`make ca\` first." >&2; exit 1; }

  if cmp -s "$crt" "$system"; then
    echo "Command-line tools: already trusted."
  else
    echo "Command-line tools: installing the root certificate (sudo asks for THIS computer's password)."
    sudo install -m 0644 "$crt" "$system"
    sudo $update
  fi

  if ! command -v certutil >/dev/null 2>&1; then
    echo "Chrome: certutil is missing. Install libnss3-tools (Ubuntu) or nss-tools (Fedora), then run \`make trust-ca\`." >&2
    exit 1
  fi
  if [ ! -f "$nssdb/cert9.db" ]; then
    mkdir -p "$nssdb"
    chmod 700 "$nssdb"
    certutil -d "sql:$nssdb" -N --empty-password
  fi
  # Both must hold: the same certificate, and marked as trusted ("C,,").
  if [ "$(certutil -d "sql:$nssdb" -L -n "$name" -a 2>/dev/null | fingerprint)" = "$(fingerprint <"$crt")" ] \
    && certutil -d "sql:$nssdb" -L | grep -F "$name" | grep -q 'C,,'; then
    echo "Chrome: already trusted."
  else
    forget_in_chrome # a CA from before a make clean, or one left untrusted
    # certutil repeats the question until the password is right.
    echo "Chrome: if it asks for \"NSS Certificate DB\", that is the password of Chrome's certificate store."
    echo "        Unknown? Press Ctrl-C and see \"Chrome asks for a password\" in the README."
    if ! certutil -d "sql:$nssdb" -A -t "C,," -n "$name" -i "$crt"; then
      forget_in_chrome # certutil adds it untrusted when the password is wrong
      echo "Chrome: NOT trusted. If you do not know that password, see \"Chrome asks for a password\" in the README." >&2
      exit 1
    fi
    echo "Chrome: trusted. Restart it: open chrome://restart"
  fi
  ;;
remove)
  if [ -f "$system" ]; then
    echo "Removing the root certificate (sudo asks for THIS computer's password)."
    sudo rm -f "$system"
    sudo $update
  fi
  if command -v certutil >/dev/null 2>&1 && [ -f "$nssdb/cert9.db" ]; then
    forget_in_chrome
  fi
  rm -f "$crt"
  echo "This computer no longer trusts the $name."
  ;;
*)
  echo "Usage: $0 add|remove <domain>" >&2
  exit 2
  ;;
esac
