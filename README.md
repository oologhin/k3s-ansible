# k3s-ansible

> **As a** specialist with a laptop and SSH access to a Linux host,\
> **I want** to run a single `make` command\
> **so that** K3s and the Kubernetes Dashboard are installed and reachable at `https://k3s.diezus.home.arpa/` with nothing to install by hand on the host.

Run this project from your specialist computer. Ansible connects to the host
over SSH and installs K3s and the Kubernetes Dashboard. Python 3 is installed
on the host first if it is missing.

## Table of contents

- [The deployment at a glance](#the-deployment-at-a-glance)
- [Checking SSH connectivity](#checking-ssh-connectivity)
- [Settings](#settings)
- [Dry run (`make check`)](#dry-run-make-check)
- [1. After deploy](#1-after-deploy)
  - [Dashboard through an SSH tunnel (port 8443)](#dashboard-through-an-ssh-tunnel-port-8443)
  - [Dashboard admin token](#dashboard-admin-token)
- [2. After netconf](#2-after-netconf)
- [Removing the remote installation](#removing-the-remote-installation)
- [On the specialist computer](#on-the-specialist-computer)
- [Suggested test order](#suggested-test-order)

## The deployment at a glance

```mermaid
flowchart LR
  subgraph laptop["💻 Your specialist laptop"]
    direction TB
    action["Choose an action<br/>&nbsp;&nbsp;• <b>make</b> (deploy + netconf)<br/>&nbsp;&nbsp;• <b>make deploy</b><br/>&nbsp;&nbsp;• <b>make netconf</b><br/>&nbsp;&nbsp;• <b>make clean</b>"]
    tools["Ansible · Python · SSH client"]
    action --> tools
  end

  subgraph host["🖥️ Your K3s host"]
    direction TB
    python["Python 3<br/>(installed if missing)"]
    cluster["K3s + Dashboard<br/>k3s.diezus.home.arpa"]
    python --> cluster
  end

  tools -- "SSH connection" --> python

  classDef laptopStyle fill:#eaf2ff,stroke:#4b78c2,stroke-width:2px,color:#17324d
  classDef hostStyle fill:#eaf8ef,stroke:#469765,stroke-width:2px,color:#173b25
  class action,tools laptopStyle
  class python,cluster hostStyle
```

`make clean` removes the remote K3s installation and its cluster data after
you confirm. See [Removing the remote installation](#removing-the-remote-installation)
for exactly what it removes.

## Checking SSH connectivity

`make ping` uses Ansible to connect to the configured host. By default, it uses
your SSH configuration and keys, along with your default remote username. It
does not automatically prompt for an SSH username or password; if key-based
authentication fails, the connection will fail. Run it before deployment as a
preflight check. The Ansible ping module also needs Python on the host; if
Python is missing, `make deploy` bootstraps it, while a direct SSH check can
still verify the connection.

An optional ICMP check is:

```sh
ping -c 3 <host>
```

ICMP may be blocked even when SSH works.

To specify a host and username and have Ansible prompt for the SSH password:

```sh
make ping K3S_HOST=192.168.1.20 K3S_USER=ubuntu ASK_SSH_PASS=1
```

`K3S_HOST` defaults to `tomis`. `K3S_USER` is optional when your SSH
configuration already selects the right username. `ASK_SSH_PASS=1` enables the
password prompt; omit it to use key-based authentication. These connection
options also apply to `make check`, `make deploy`, `make netconf`, and
`make clean`.

## Settings

| Variable | Default | Purpose |
|---|---|---|
| `K3S_HOST` | `tomis` | Host to deploy to (anything `ssh <name>` accepts) |
| `K3S_USER` | *(SSH default)* | Remote SSH username |
| `ASK_SSH_PASS` | `0` | `1` = prompt for an SSH password |
| `BECOME_EXE` | `sudo.ws` | sudo program used on the host. Ubuntu 25.10+ uses `sudo-rs` by default, which makes Ansible time out waiting for the password prompt; `sudo.ws` is the classic sudo Ubuntu still ships. Set `BECOME_EXE=` (empty) for hosts that don't have `sudo.ws` |
| `CLUSTER_NAME` | `metamorphosis` | Cluster name: the cluster, context and user name in the laptop kubeconfig `~/.kube/<CLUSTER_NAME>.yaml` and in the SSH user's `~/.kube/config` on the host |
| `K3S_NODE_IP` | `192.168.50.33` | Node IP passed to K3s (`--node-ip`) and used as the API address in the laptop kubeconfig; empty = auto-detect and use `K3S_HOST` |
| `DOMAIN` | `diezus.home.arpa` | Internal DNS domain for `make netconf` |
| `FIREWALL_SOURCE` | *(any)* | Source network allowed through the host firewall, e.g. `192.168.50.0/24` |

`K3S_NODE_IP` must be an address of `K3S_HOST`. The node IP and options are
applied only when K3s is first installed; to change them on an existing host,
run `make clean` and deploy again.

## Dry run (`make check`)

`make check` runs the deploy playbook in Ansible's check mode and shows what
would change. It is only meaningful **after** K3s has been installed by a
first `make deploy`: on a fresh host check mode cannot install K3s, so every
later step would fail. On a host without K3s, `make check` stops early with a
message telling you to run `make deploy`. Use it to preview changes to an
existing install.

## 1. After deploy

Bare `make` (equivalent to `make all`) runs `make deploy` first, then
`make netconf` to configure the internal HTTPS route. `make deploy` by itself
installs only K3s and the Dashboard; `make netconf` by itself only configures
the route and expects K3s to be installed already. Run `make help` to list
targets.

For a direct SSH check of K3s and its node status:

```sh
ssh <user>@<host> 'sudo systemctl is-active k3s && sudo k3s kubectl get nodes -o wide'
```

The node should report `Ready`. An optional network-level check is
`ping -c 3 <host>`; it may be blocked even when SSH works.

`make deploy` also writes a kubeconfig to your specialist computer at
`~/.kube/<CLUSTER_NAME>.yaml` (default `~/.kube/metamorphosis.yaml`). Its
cluster, context and user are named after `CLUSTER_NAME` and it points at
`https://<K3S_NODE_IP>:6443`. Once port 6443 is reachable (see `make netconf`
below if the host runs a firewall):

```sh
KUBECONFIG=~/.kube/metamorphosis.yaml kubectl get nodes
```

It also writes `~/.kube/config` for your SSH user **on the host**, with the
same `CLUSTER_NAME` names, so plain `kubectl` works there without `sudo`:

```sh
ssh <host> kubectl config get-contexts   # shows metamorphosis
ssh <host> kubectl get nodes
```

If that file already exists and differs, the old one is kept as a timestamped
backup next to it (`~/.kube/config.<…>~`). Because k3s's `kubectl` otherwise
uses the root-only `/etc/rancher/k3s/k3s.yaml`, deploy also adds
`export KUBECONFIG="$HOME/.kube/config"` at the top of that user's
`~/.bashrc`, between `# BEGIN/END k3s-ansible kubeconfig` markers.

Both files grant cluster-admin access; keep them private.

Kubernetes itself has no cluster-name setting: `CLUSTER_NAME` lives in these
kubeconfigs. `kubectl get nodes` shows the node (machine) name, which is the
host's hostname, and k3s's own `/etc/rancher/k3s/k3s.yaml` (root-only) keeps
the name `default`.

The Kubernetes Dashboard project has been archived upstream and its Helm
repository is offline. The role therefore installs the final chart release
(7.14.0) directly from its GitHub release file. It still works, but it will
not receive further updates.

### Dashboard through an SSH tunnel (port 8443)

`make deploy` installs a systemd service on the host,
`k3s-dashboard-port-forward`, that forwards `127.0.0.1:8443` to the Dashboard.
It listens on the host's loopback address only, so port 8443 is never
reachable from the network. It has no time limit, restarts itself if it stops
(for example after a Dashboard pod restart), and starts at boot after K3s. It
works with or without `make netconf`.

To use it, open an SSH tunnel from your specialist computer to the host:

```sh
ssh -L 8443:127.0.0.1:8443 <user>@<host>
```

Run the SSH command in a terminal on your specialist computer and leave it
running. In a browser on that same specialist computer, open
<https://localhost:8443/>. The browser connects to the local end of the SSH
tunnel, which forwards traffic to the port-forward service on the K3s host.
Do not run `curl https://localhost:8443/` in the remote SSH shell: there,
`localhost` refers to the K3s host. Sign in with the Dashboard admin token
(see below).

To check the service on the host:

```sh
ssh <host> systemctl is-active k3s-dashboard-port-forward   # active
ssh <host> 'ss -ltn | grep 8443'                            # 127.0.0.1:8443 only
```

### Dashboard admin token

`make deploy` prints a login token for the Dashboard's `admin-user` at the
task **Show Dashboard admin token (treat as a secret)**. It is a long string
starting with `eyJ`, valid for 24 hours.

> [!IMPORTANT]
> This token grants **full cluster-admin access**. Store it in a password
> manager or secrets vault (for example Bitwarden, 1Password, KeePassXC or
> HashiCorp Vault) and nowhere else. Do not keep it in a plain-text file, a
> chat, a ticket, a commit or shell history, and do not share terminal logs or
> screenshots that show it. If it leaks, run `make clean` and redeploy, or
> delete and recreate the `admin-user` service account to revoke it.

The token **expires after 24 hours**. To get a new one, log in to the K3s
host and generate it there:

```sh
ssh <user>@<hostname>
```

On the host (for example `diezus@tomis`), define an alias once (add it to
`~/.bashrc` to keep it) and run it:

```sh
alias dash-token='kubectl -n kubernetes-dashboard create token admin-user --duration 24h'
dash-token
```

Or in one step from the laptop:

```sh
ssh -t <user>@<hostname> 'sudo k3s kubectl -n kubernetes-dashboard create token admin-user --duration 24h'
```

Copy it straight from the terminal into your vault, then into the Dashboard's
**Bearer token** field.

## 2. After netconf

`make all` runs `make netconf` automatically after deployment. If you ran
`make deploy` separately, run `make netconf` to configure the route. The
`netconf` role routes `k3s.diezus.home.arpa` to the Dashboard through K3s's
built-in Traefik, on port 443:

- a self-signed certificate for `k3s.diezus.home.arpa`, stored as the TLS
  secret `k3s-dashboard-tls`;
- a Traefik `IngressRoute` named `k3s` that sends that name to the
  Dashboard's `kubernetes-dashboard-kong-proxy` service over HTTPS;
- a Traefik `ServersTransport` that lets Traefik accept the Dashboard's own
  internal certificate (Traefik reads this setting from an `IngressRoute`; on
  a standard Ingress it would be ignored and every request would return 500).

In your router's local DNS, point `k3s.diezus.home.arpa` to the host's
`K3S_NODE_IP` (default `192.168.50.33`). On an ASUS router (stock firmware),
there is no page for custom DNS records; instead, under
**LAN → DHCP Server**:

1. set the router's **Domain Name** to `diezus.home.arpa`;
2. under **Manually Assigned IP around the DHCP list**, reserve the host's
   MAC address for `192.168.50.33` with **Host Name** `k3s`, and leave
   **DNS Server** empty;
3. click **Apply**.

The reservation also keeps the host's IP fixed, which K3s needs because its
node IP is set at install. Do not publish this record in public DNS. Do not
forward port 443 or 6443 from the internet.

If the host runs `ufw` or `firewalld`, `make netconf` opens TCP 443 (Dashboard)
and TCP 6443 (Kubernetes API for the laptop kubeconfig). It also allows the
K3s pod and service networks (`10.42.0.0/16`, `10.43.0.0/16`), which K3s needs
for in-cluster traffic. To allow those ports only from your LAN, set
`FIREWALL_SOURCE`, for example
`make netconf FIREWALL_SOURCE=192.168.50.0/24`. If neither firewall is active,
nothing is changed.

The internal DNS domain defaults to `diezus.home.arpa` and can be overridden
for `make netconf`, for example: `make netconf DOMAIN=lab.home.arpa`.

After the router's DNS record is active, check name resolution and HTTPS:

```sh
getent hosts k3s.diezus.home.arpa
curl -kI https://k3s.diezus.home.arpa/
```

Then browse to <https://k3s.diezus.home.arpa/>. Since the certificate is
self-signed, the browser will warn that it is not trusted unless you add it to
your device's trust store. Sign in with the
[Dashboard admin token](#dashboard-admin-token) from your vault.

## Removing the remote installation

`make clean` runs the separate cleanup Makefile and playbook against the same
host selected by `K3S_HOST` or `INVENTORY`. It removes the netconf
`IngressRoute` (and the `Ingress` that earlier versions created), the Dashboard
TLS secret, the Traefik ServersTransport and the generated certificate files.
It stops and removes the `k3s-dashboard-port-forward` service, then uninstalls
K3s and deletes its cluster data, including the Kubernetes Dashboard and other
workloads. It also removes the role-installed Helm binary and download
artifacts, and the SSH user's `~/.kube/config` on the host (only if it points
at the local K3s API server; any other kubeconfig is left alone) together with
the `KUBECONFIG` block in that user's `~/.bashrc`. Python 3 is removed only
when the role recorded that it bootstrapped Python on the host. OS packages such as `curl`,
`ca-certificates` and `openssl` are left installed, since other software
depends on them.

It does not remove the firewall rules added by `make netconf`, or the
kubeconfig in `~/.kube/` on your specialist computer; remove those by hand if
you no longer need them.

This is destructive and requires typing `CLEAN` to confirm. Remove the local
DNS record from your router separately; `make clean` cannot change router DNS.

## On the specialist computer

The specialist computer needs `make` and an SSH client. Run `make all` to
check/install Ansible, install the `kubernetes.core` collection locally, deploy
K3s and the Dashboard, and then configure the internal HTTPS route. Use
`make deploy` to install K3s and the Dashboard without running `netconf`; you
can run `make netconf` afterward. The K3s role installs Helm on the host and
uses it to install the Dashboard; a separate laptop-side Helm installation is
not needed.

You can run `make install_ansible` separately to prepare Ansible and its
collection without deploying. `make clean` only cleans the remote host; it
does not remove Ansible or collections from the specialist computer.

## Suggested test order

Test on a machine you can restore: snapshot the host or use a VM first.

1. **Connectivity:** `make ping` should report `pong` for the host.
2. **Deploy:** `make deploy`. At the end it prints the Dashboard admin token
   (store it in your vault right away, see
   [Dashboard admin token](#dashboard-admin-token)) and the path of the laptop
   kubeconfig.
3. **Check the cluster on the host:**
   `ssh <host> 'sudo k3s kubectl get nodes,pods -A'`. The node should be
   `Ready` and the `kubernetes-dashboard` pods `Running`.
4. **Dry run:** `make check` should now complete and report little or nothing
   to change.
5. **Repeat deploy:** run `make deploy` again. It must succeed without
   reinstalling K3s.
6. **Network setup:** `make netconf`. Add the router DNS record, then:
   - `getent hosts k3s.diezus.home.arpa`
   - `curl -kI https://k3s.diezus.home.arpa/`
   - `KUBECONFIG=~/.kube/metamorphosis.yaml kubectl get nodes`
   - log in to <https://k3s.diezus.home.arpa/> with the token
7. **Repeat netconf:** run `make netconf` again; it should report no changes
   to the firewall rules.
8. **Cleanup, last and only on the test machine:** `make clean`, type `CLEAN`,
   then confirm `ssh <host> 'command -v k3s'` prints nothing.
9. **Full run:** run `make` (deploy + netconf) on the clean host to check the
   whole flow end to end.
