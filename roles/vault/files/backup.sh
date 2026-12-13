#!/bin/bash
# Runs on the laptop (make backup). Saves a snapshot of the OpenBao vault and a
# copy of this project in a folder of the laptop, normally a mounted NAS share. The token goes to the pod
# on stdin: it is not stored there, nor shown in a process argument.
#
# Usage: backup.sh <folder>      (KUBECONFIG selects the cluster)
set -euo pipefail
umask 077
dir=$1
bao=(kubectl -n default exec -i openbao-0 -c openbao --)

[[ -d $dir ]] || { echo "The folder $dir does not exist. Is the NAS mounted?" >&2; exit 1; }

state=$("${bao[@]}" bao status -format=json </dev/null) || true
[[ $state == *'"initialized": true'* ]] || { echo "The vault does not answer, or it is not initialized." >&2; exit 1; }
[[ $state == *'"sealed": false'* ]] || { echo "The vault is sealed. Unseal it first (make ca)." >&2; exit 1; }

tmp=$(mktemp -d)
part=
trap 'rm -rf "$tmp" ${part:+"$part"}' EXIT

read -rsp "OpenBao token, root or admin (stays hidden): " token
echo
printf '%s\n' "$token" | "${bao[@]}" sh -c '
  read -r BAO_TOKEN; export BAO_TOKEN
  f=$(mktemp) || exit 1
  trap "rm -f $f" EXIT
  bao operator raft snapshot save "$f" >&2 && cat "$f"' >"$tmp/vault.snap" \
  || { echo "The snapshot failed. Nothing was saved." >&2; exit 1; }
unset token

# The snapshot carries its own checksums.
mkdir "$tmp/check"
tar xzmf "$tmp/vault.snap" -C "$tmp/check" && (cd "$tmp/check" && sha256sum --quiet -c SHA256SUMS) \
  || { echo "The snapshot is damaged. Nothing was saved." >&2; exit 1; }

# This project with its whole git history, as one file. Committed work only.
repo=$(git -C "$(dirname "$0")" rev-parse --show-toplevel)
git -C "$repo" bundle create --quiet "$tmp/project.bundle" --all
git -C "$repo" bundle verify --quiet "$tmp/project.bundle" >/dev/null 2>&1 \
  || { echo "The copy of the project is damaged. Nothing was saved." >&2; exit 1; }

# Copies $1 to $dir/$2. The final name only appears once the copy is verified.
save() {
  part="$dir/$2.part"
  cp "$1" "$part"
  sync "$part"
  cmp "$1" "$part" || { echo "The copy of $2 in $dir differs. It was not saved." >&2; exit 1; }
  mv "$part" "$dir/$2"
  part=
  echo "Saved and checked: $dir/$2 ($(stat -c %s "$dir/$2") bytes)"
}
stamp=$(date +%F-%H%M%S)
save "$tmp/vault.snap" "vault-$stamp.snap"
save "$tmp/project.bundle" "k3s-ansible-$stamp.bundle"
save "$repo/roles/vault/files/RESTORE.md" "RESTORE.md"

if [[ -n $(git -C "$repo" status --porcelain) ]]; then
  echo "Note: this project has uncommitted changes. They are NOT in the backup; commit them and run it again."
fi
