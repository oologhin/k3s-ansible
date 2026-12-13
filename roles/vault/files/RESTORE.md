# How to restore tomis, the vault and the k3s-ansible project

This file is written by `make backup` and replaced on every run. It contains no
passwords or keys.

## What is in this folder

| File | What it is | What you need to use it |
|---|---|---|
| `vault-<date>-<time>.snap` | Everything in the OpenBao vault: the certificate authority (CA) for `*.diezus.home.arpa` and the applications' secrets. Encrypted | the unseal keys **from the time of the backup** |
| `k3s-ansible-<date>-<time>.bundle` | The project that installs tomis (k3s, Dashboard, DNS, vault, CA, GPU), with its git history | `git` |

Files with the same date and time belong together. Normally take the newest.

**Not in this folder:**

- the 5 unseal keys and the root token: they are in the password manager.
  Without 3 of the keys, nobody can open the vault backup;
- the applications' own data, such as the RustFS files and the Qdrant database;
- the applications themselves: they are in their own projects (Pythigencia).

## What happened?

| Situation | Do |
|---|---|
| The project folder or GitHub is gone, tomis still works | step 1 |
| The vault works, but secrets in it were deleted or overwritten | part A |
| The vault was deleted, or its data is lost, but k3s works | steps 1, 3, 4, 5 |
| tomis was reinstalled or replaced | "DNS without tomis", then all steps, 1 to 6 |
| Websites do not load because tomis is off or broken | "DNS without tomis" below |
| The vault is only sealed (locked) | no restore needed: `make ca`, then 3 unseal keys and a token |

Run everything on the laptop, not on tomis. The laptop needs `git`, `make`,
`kubectl`, SSH access to tomis and this NAS folder. Replace
`<date>-<time>` with the one in the file name.

## DNS without tomis

The router (`192.168.50.1`) tells all devices at home to use tomis
(`192.168.50.33`) as their only DNS server. While tomis or its cluster is down,
websites do not load on any of them, and tomis cannot download anything to
install itself again.

1. Open the router's page by its address, <http://192.168.50.1/>. This works
   without DNS.
2. In the DHCP server settings (LAN), change the DNS server from
   `192.168.50.33` to `192.168.50.1`.
3. Reconnect the devices that need it to the network, so that they pick it up.
   **Include tomis** (restart it if it is running), and check there:
   `resolvectl dns` must show `192.168.50.1` and no longer `192.168.50.33`.

When tomis works again (after step 2 of the full restore), change the DNS server
back to `192.168.50.33` and reconnect the devices. Until then the
`*.diezus.home.arpa` names do not work on them. Do not enter both addresses:
devices may ask either one, and the router does not know those names.

## Part A: put old secrets back into a working vault

This replaces **everything** in the vault with the backup. Anything added since
then is lost, so run `make backup` first.

```sh
export KUBECONFIG=~/.kube/metamorphosis.yaml
cd /mnt/NASO/Backup_Diezus.home.arpa
kubectl -n default exec -i openbao-0 -c openbao -- sh -c 'cat > /tmp/restore.snap' < vault-<date>-<time>.snap
kubectl -n default exec -it openbao-0 -c openbao -- sh
```

You are now inside the vault's pod:

```sh
bao login                                                  # root or admin token
bao operator raft snapshot restore -force /tmp/restore.snap
rm -f /tmp/restore.snap ~/.vault-token
exit
```

Then do step 6.

## Full restore

### 1. Get the project back

From GitHub:

```sh
git clone git@github.com:oologhin/k3s-ansible.git ~/Projects/k3s-ansible
```

Or, without GitHub, from this folder:

```sh
git clone -b main /mnt/NASO/Backup_Diezus.home.arpa/k3s-ansible-<date>-<time>.bundle ~/Projects/k3s-ansible
cd ~/Projects/k3s-ansible
git remote set-url origin git@github.com:oologhin/k3s-ansible.git
```

`README.md` in the project explains every command below.

### 2. Install tomis again

tomis needs Linux (it was Ubuntu 26.04), SSH access for the user `diezus`, the
address `192.168.50.33` and, for the GPU, the NVIDIA driver. With another
address, add for example `K3S_HOST=192.168.50.40 K3S_NODE_IP=192.168.50.40` to
each `make` command.

```sh
cd ~/Projects/k3s-ansible
make            # k3s, Dashboard, DNS, GPU and the Dashboard's address
dig +short @192.168.50.33 k3s.diezus.home.arpa    # 192.168.50.33: tomis answers DNS again
```

Now set the router's DNS server back to `192.168.50.33` (see "DNS without
tomis"). The next steps need the names.

### 3. Create an empty vault

```sh
cd ~/Projects/k3s-ansible
make vault
```

If tomis was **not** reinstalled, stop automatic unsealing for now, so that it
does not try the old keys on the empty vault:

```sh
ssh -t diezus@192.168.50.33 sudo systemctl stop openbao-auto-unseal
```

Do **not** run `make ca` yet: it would create a new CA.

### 4. Put the backup into it

```sh
export KUBECONFIG=~/.kube/metamorphosis.yaml
cd /mnt/NASO/Backup_Diezus.home.arpa
kubectl -n default exec -i openbao-0 -c openbao -- sh -c 'cat > /tmp/restore.snap' < vault-<date>-<time>.snap
kubectl -n default exec -it openbao-0 -c openbao -- sh
```

You are now inside the vault's pod. The first command shows a **temporary** key
and root token, needed only for the next few minutes. Do not save them over the
real ones in the password manager.

```sh
bao operator init -key-shares=1 -key-threshold=1
bao operator unseal                                        # the temporary key
bao login                                                  # the temporary token
bao operator raft snapshot restore -force /tmp/restore.snap
rm -f /tmp/restore.snap ~/.vault-token
exit
```

From now on only the **old** unseal keys and tokens work, the ones in the
password manager. Check that they do: restart the vault, then give `make ca` 3
of the old keys and the old token.

```sh
kubectl -n default delete pod openbao-0
cd ~/Projects/k3s-ansible
make ca
```

`make ca` finds the restored CA and keeps it, so devices that trusted it still
do. It installs the HTTPS certificate on tomis again.

### 5. Unseal automatically again

```sh
make auto-unseal
```

It asks for 3 of the old unseal keys if tomis was reinstalled or replaced.

### 6. Check, then bring the applications back

```sh
kubectl -n default exec openbao-0 -c openbao -- bao status     # Sealed  false
```

Open <https://vault.diezus.home.arpa/> and look for the secrets. Then deploy the
applications from their own projects, and restore their data.

If a token was replaced because it had leaked, and the backup is older than
that, the leaked token works again: revoke it once more.

Finally, run `make backup`.
