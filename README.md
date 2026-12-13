# k3s-ansible

> **As a** specialist with a laptop and SSH access to a Linux host,\
> **I want** to run a single `make` command\
> **so that** K3s, the Kubernetes Dashboard and a LAN DNS server for `*.diezus.home.arpa` are installed, and the Dashboard is reachable at `https://k3s.diezus.home.arpa/`, with nothing to install by hand on the host.

Run this project from your specialist computer. Ansible connects to the host
over SSH and installs K3s, the Kubernetes Dashboard and the LAN DNS server
(k8s_gateway). If the host has a working NVIDIA driver, pods can use its GPU too.
Python 3 is installed on the host first if it is missing.

## Table of contents

- [The deployment at a glance](#the-deployment-at-a-glance)
- [Checking SSH connectivity](#checking-ssh-connectivity)
- [Settings](#settings)
- [Dry run (`make check`)](#dry-run-make-check)
- [1. After deploy](#1-after-deploy)
  - [Dashboard through an SSH tunnel (port 8443)](#dashboard-through-an-ssh-tunnel-port-8443)
  - [Dashboard admin token](#dashboard-admin-token)
- [2. After netconf](#2-after-netconf)
- [3. LAN DNS (`make dns`)](#3-lan-dns-make-dns)
  - [Publishing a name from an application project](#publishing-a-name-from-an-application-project)
  - [Testing that a new name is published (do this after every DNS change)](#testing-that-a-new-name-is-published-do-this-after-every-dns-change)
  - [Debugging a name with dig](#debugging-a-name-with-dig)
- [4. OpenBao vault (`make vault`)](#4-openbao-vault-make-vault)
  - [First start: initialize and unseal](#first-start-initialize-and-unseal)
  - [After every restart: unseal](#after-every-restart-unseal)
  - [Unseal automatically (`make auto-unseal`)](#unseal-automatically-make-auto-unseal)
  - [Storage and backups](#storage-and-backups)
- [5. Certificate authority (`make ca`)](#5-certificate-authority-make-ca)
  - [Trusting the root certificate](#trusting-the-root-certificate)
  - [Renewing](#renewing)
- [6. GPU for pods (`make gpu`)](#6-gpu-for-pods-make-gpu)
- [Removing the remote installation](#removing-the-remote-installation)
- [On the specialist computer](#on-the-specialist-computer)
- [Suggested test order](#suggested-test-order)

## The deployment at a glance

```mermaid
flowchart LR
  subgraph laptop["💻 Your specialist laptop"]
    direction TB
    action["Choose an action<br/>&nbsp;&nbsp;• <b>make</b> (deploy + netconf)<br/>&nbsp;&nbsp;• <b>make deploy</b> (K3s + Dashboard + DNS + GPU)<br/>&nbsp;&nbsp;• <b>make netconf</b><br/>&nbsp;&nbsp;• <b>make dns</b><br/>&nbsp;&nbsp;• <b>make vault</b><br/>&nbsp;&nbsp;• <b>make ca</b><br/>&nbsp;&nbsp;• <b>make auto-unseal</b><br/>&nbsp;&nbsp;• <b>make gpu</b><br/>&nbsp;&nbsp;• <b>make backup</b><br/>&nbsp;&nbsp;• <b>make clean</b>"]
    tools["Ansible · Python · SSH client"]
    action --> tools
  end

  subgraph host["🖥️ Your K3s host"]
    direction TB
    python["Python 3<br/>(installed if missing)"]
    cluster["K3s + Dashboard<br/>k3s.diezus.home.arpa<br/>DNS for *.diezus.home.arpa (UDP/TCP 53)"]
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
your SSH configuration and keys, as user `diezus` on `192.168.50.33`. It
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

`K3S_HOST` defaults to `192.168.50.33` (tomis on the LAN) and `K3S_USER` to
`diezus`, so plain `make vault` or `make dns` needs no options. Give either on
the command line for another host or user, for example
`make vault K3S_HOST=192.168.1.20 K3S_USER=ubuntu`; `K3S_USER=` (empty) uses the
username from your SSH configuration. `ASK_SSH_PASS=1` enables the
password prompt; omit it to use key-based authentication. These connection
options also apply to `make check`, `make deploy`, `make netconf`,
`make dns`, `make vault`, `make ca`, `make auto-unseal`, `make gpu`, and `make clean`.

Away from home, reach tomis over Tailscale with `K3S_HOST=100.104.165.48`.
Tailscale asks for a browser approval from time to time, and Ansible does not
show its link: `make` then appears to hang at **Gathering Facts**. Run this
first and open the link it prints:

```sh
ssh diezus@100.104.165.48 'echo OK'
make vault K3S_HOST=100.104.165.48
```

## Settings

| Variable | Default | Purpose |
|---|---|---|
| `K3S_HOST` | `192.168.50.33` | Host to deploy to (anything `ssh <name>` accepts); the default is tomis on the LAN |
| `K3S_USER` | `diezus` | Remote SSH username; empty = SSH default |
| `ASK_SSH_PASS` | `0` | `1` = prompt for an SSH password |
| `BECOME_EXE` | `sudo.ws` | sudo program used on the host. Ubuntu 25.10+ uses `sudo-rs` by default, which makes Ansible time out waiting for the password prompt; `sudo.ws` is the classic sudo Ubuntu still ships. Set `BECOME_EXE=` (empty) for hosts that don't have `sudo.ws` |
| `CLUSTER_NAME` | `metamorphosis` | Cluster name: the cluster, context and user name in the laptop kubeconfig `~/.kube/<CLUSTER_NAME>.yaml` and in the SSH user's `~/.kube/config` on the host |
| `K3S_NODE_IP` | `192.168.50.33` | Node IP passed to K3s (`--node-ip`) and used as the API address in the laptop kubeconfig; empty = auto-detect and use `K3S_HOST` |
| `DOMAIN` | `diezus.home.arpa` | Internal DNS domain, used by `make netconf`, the DNS server (`make deploy`, `make dns`), `make vault` and `make ca` |
| `DNS_UPSTREAM` | `192.168.50.1` | DNS server that every name outside `DOMAIN` is forwarded to (the home router) |
| `K3S_TAILSCALE_IP` | `100.104.165.48` | The host's Tailscale address. With `K3S_NODE_IP`, the only addresses that may fetch the encrypted unseal keys from this laptop |
| `NEW_KEYS` | `0` | `1` = `make auto-unseal` asks for the unseal keys again |
| `BACKUP_DIR` | `/mnt/NASO/Backup_Diezus.home.arpa` | Existing folder on this laptop where `make backup` saves the vault and this project |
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
`make netconf` to configure the internal HTTPS route. `make deploy` installs
K3s, the Dashboard, the LAN DNS server (see
[3. LAN DNS](#3-lan-dns-make-dns)) and, on a host with an NVIDIA driver, GPU
support for pods (see [6. GPU for pods](#6-gpu-for-pods-make-gpu)); `make netconf` by itself only configures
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

## 3. LAN DNS (`make dns`)

`make deploy` also deploys a DNS server for `*.diezus.home.arpa` on the
cluster: [k8s_gateway](https://github.com/k8s-gateway/k8s_gateway), a CoreDNS
build that answers from the hostnames of Kubernetes objects. `make dns` runs
only that step again, for example after changing its settings. It needs an
existing cluster: run before `make deploy`, it stops and says so.

What the `dns` role sets up:

- Helm release `k8s-gateway` in the `default` namespace, chart 4.0.1 from
  `oci://codeberg.org/k8s-gateway/charts/k8s-gateway`, image
  `codeberg.org/k8s-gateway/k8s_gateway:1.12.0` (both pinned in
  `roles/dns/defaults/main.yml`). Its values are written to
  `/etc/rancher/k3s/dns/values.yaml` on the host; the release is upgraded
  only when they or the chart version change.
- It answers for `DOMAIN` from the hosts of **Ingresses**, **LoadBalancer
  Services** and **Gateway API HTTPRoutes** (HTTPRoute only if its CRD is
  installed; K3s ships it) in **all namespaces**, with a read-only
  ClusterRole (get/list/watch). Records have a 30-second TTL.
- Every name outside `DOMAIN` is forwarded to `DNS_UPSTREAM` (the router), so
  the server is safe to use as a general resolver.
- It is published on `K3S_NODE_IP` (`192.168.50.33`), UDP and TCP port 53,
  through the Service's `externalIPs` (kube-proxy matches only that address).
  It deliberately does **not** use K3s's ServiceLB (a `LoadBalancer`
  Service): ServiceLB's port rule catches port 53 on *every* local address,
  including systemd-resolved's `127.0.0.53`, so the host itself loses DNS
  (and cannot even pull the DNS server's image). On the host,
  systemd-resolved listens only on `127.0.0.53`/`127.0.0.54`, so port 53 on
  the LAN address is free.
- **The Dashboard name.** The Dashboard is routed by a Traefik
  `IngressRoute` (see [2. After netconf](#2-after-netconf)), which
  k8s_gateway does not read. Converting it to a standard Ingress would need
  the Dashboard chart changed (Traefik ignores the ServersTransport on an
  Ingress, and earlier versions returned 500 that way), so the role adds a
  static record instead: `k3s.diezus.home.arpa -> K3S_NODE_IP`
  (`dns_cluster_records` in `roles/dns/defaults/main.yml`). This list is
  only for names that belong to the cluster project itself. Application
  names never go here.

At the end, `make dns` (and `make deploy`) queries the server from the host
with `dig` (if installed) and prints the answers for the static names,
a missing name and `example.com`.

For LAN devices to use it, set `192.168.50.33` as the DNS server in the router's
DHCP settings, and reconnect the devices. Do not add the router as a second DNS
server: devices may ask either one, and the router does not know these names.

> [!IMPORTANT]
> tomis is then the only DNS server at home. While it is off, or after
> `make clean`, websites do not load on any device that uses it, and tomis
> itself cannot download K3s. In that case set the DNS server in the router to
> `192.168.50.1` and reconnect the devices, tomis included. Set it back once
> `make deploy` has finished.

Once that works, the router's own `k3s` host-name entry is
no longer needed for name resolution (keep the DHCP reservation itself: it
pins the host's IP).

### Publishing a name from an application project

To publish a name, **create an Ingress with that host in your own namespace;
nothing changes in this repository.** k8s_gateway watches all namespaces and
answers for the new name within seconds, with the address Traefik publishes
(`192.168.50.33`):

```yaml
apiVersion: networking.k8s.io/v1
kind: Ingress
metadata:
  name: myapp
  namespace: myapp          # your own namespace
spec:
  ingressClassName: traefik # the default class, may be omitted
  rules:
    - host: myapp.diezus.home.arpa
      http:
        paths:
          - path: /
            pathType: Prefix
            backend:
              service:
                name: myapp
                port:
                  number: 80
```

A Gateway API `HTTPRoute` with `hostnames:` works the same way, and so does a
`LoadBalancer` Service (as `<service>.<namespace>.diezus.home.arpa`, or any
name set in its `coredns.io/hostname` annotation). Deleting the object removes
the name. Traefik `IngressRoute` objects are **not** read: use an Ingress or
HTTPRoute for the name, even if routing is done by an IngressRoute.

### Testing that a new name is published (do this after every DNS change)

> [!IMPORTANT]
> Run this test after `make deploy`, after `make dns`, and after any change
> to the DNS settings. It proves the split this setup relies on: an
> application project publishes a name just by creating an Ingress in its own
> namespace, with **no** change to k8s_gateway and no `make dns`.

On the host (`ssh <host>`) or any machine with the cluster kubeconfig:

1. Create a throwaway namespace and an Ingress with host
   `test.diezus.home.arpa`. The backend `dummy` does not need to exist:
   k8s_gateway only reads the Ingress host and the address Traefik gives it.

   ```sh
   kubectl create namespace dns-test
   kubectl -n dns-test create ingress test --rule="test.diezus.home.arpa/*=dummy:80"
   ```

2. Wait until Traefik gives the Ingress an address, then ask the DNS server:

   ```sh
   kubectl -n dns-test get ingress test               # ADDRESS: 192.168.50.33 after a few seconds
   dig @192.168.50.33 test.diezus.home.arpa +short    # expect 192.168.50.33
   ```

   It must answer within seconds, without redeploying anything.

3. Delete the namespace and confirm the name is gone:

   ```sh
   kubectl delete namespace dns-test
   sleep 35                                           # the DNS server caches answers for 30 s
   dig @192.168.50.33 test.diezus.home.arpa           # status: NXDOMAIN
   ```

If step 2 does not answer, see [Debugging a name with dig](#debugging-a-name-with-dig).

### Debugging a name with dig

Ask the cluster's DNS server directly, from any machine on the LAN:

```sh
dig @192.168.50.33 myapp.diezus.home.arpa +short   # expect 192.168.50.33
dig @192.168.50.33 k3s.diezus.home.arpa +short     # Dashboard (static record)
dig @192.168.50.33 nope.diezus.home.arpa           # status: NXDOMAIN
dig @192.168.50.33 example.com +short              # answered through the router
dig myapp.diezus.home.arpa +short                  # the way this device resolves names
```

If a name does not resolve:

```sh
kubectl get ingress -A                    # is the host listed, with ADDRESS 192.168.50.33?
kubectl -n default get svc k8s-gateway    # TYPE ClusterIP, EXTERNAL-IP 192.168.50.33
kubectl -n default logs deploy/k8s-gateway   # logs NXDOMAIN answers and errors
```

An Ingress without an `ADDRESS` (no `status.loadBalancer`) is not published:
check its `ingressClassName`. If `dig @192.168.50.33` works but a plain `dig`
does not, the device is not using `192.168.50.33` as its DNS server (reconnect it
to the network), or it caches an old answer.

## 4. OpenBao vault (`make vault`)

`make vault` deploys [OpenBao](https://openbao.org), the open-source fork of
HashiCorp Vault, for storing secrets. It needs an existing cluster (run
`make deploy` first) and is not part of `make` or `make deploy`.

What the `vault` role sets up:

- Helm release `openbao` in the `default` namespace, chart 0.30.8 (OpenBao
  2.7.3), pinned in `roles/vault/defaults/main.yml`;
- one server with integrated (raft) storage on a 512 MiB volume;
- `https://vault.diezus.home.arpa/` for the web page and the API, through a
  standard Ingress. The LAN DNS picks the name up from that Ingress by
  itself. Browsers warn about the certificate until you run
  [`make ca`](#5-certificate-authority-make-ca). Traefik ends the TLS connection; between
  Traefik and OpenBao, inside the host, traffic is plain HTTP.

`make vault` does not initialize or unseal OpenBao; `make ca` does, because
someone must be there to save the keys. At the end, `make vault` prints the
current state (not initialized, sealed or ready) and the next step.

The commands at a glance. `make` runs on your specialist computer, `kubectl`
on the host:

| When | Command |
|---|---|
| Deploy or update | `make vault` |
| Initialize, unseal and set up the CA, after the first `make vault` | `make ca` |
| Unseal by itself after restarts, set up once | `make auto-unseal` |
| Unseal by hand after a restart | `make ca`, or `kubectl -n default exec -it openbao-0 -- bao operator unseal` 3 times |
| Check the state | `kubectl -n default exec openbao-0 -- bao status` |
| Back up to the NAS | `make backup`, see [Storage and backups](#storage-and-backups) |
| Remove only the vault, **with all its secrets and the CA** | `helm -n default uninstall openbao`, then `kubectl -n default delete pvc data-openbao-0` |
| Make this laptop trust the CA again | `make trust-ca` |
| Remove the whole cluster, vault included | `make clean` |

### First start: initialize and unseal

Have your password manager open, then run on your specialist computer:

```sh
make ca
```

On a new vault it initializes it, shows the keys, waits until you press Enter,
unseals the vault and sets up the [certificate authority](#5-certificate-authority-make-ca).

> [!CAUTION]
> The 5 unseal keys and the root token are shown **once** and are not saved
> anywhere. Store them in your password manager before pressing Enter, then
> clear the terminal. Opening the vault takes any 3 of the 5 keys. Without them
> the stored secrets are lost: nobody can recover them.

Until the vault is unsealed, the pod shows `0/1 Running`; that is normal.
Afterwards:

```sh
kubectl -n default get pods                           # openbao-0  1/1  Running
dig @192.168.50.33 vault.diezus.home.arpa +short      # 192.168.50.33
```

Open <https://vault.diezus.home.arpa/> and sign in with the root token. Use
that token only for the first setup, then create a personal admin login and
revoke it.

### After every restart: unseal

OpenBao starts **sealed** whenever its pod restarts, including after a reboot
of the host, and applications cannot read secrets until it is unsealed again.
[`make auto-unseal`](#unseal-automatically-make-auto-unseal) takes care of
that. By hand, run `make ca` and enter 3 different keys and an admin token when asked (the
input stays hidden). Or, without a token, run this 3 times on the host with a
different key each time:

```sh
kubectl -n default exec -it openbao-0 -- bao operator unseal
```

While it is sealed, the web page only shows `no available server` (503), so
unsealing from the browser is not possible.

A chart upgrade does not restart the pod by itself. After changing
`vault_chart_version` and running `make vault`, apply it with
`kubectl -n default delete pod openbao-0` and unseal again. The volume is kept.

### Unseal automatically (`make auto-unseal`)

Run this once, after `make ca`, on the laptop that will hold the key file:

```sh
make auto-unseal
```

It asks for the laptop's sudo password, the host's sudo password and 3 of your
unseal keys. The host's security chip (TPM) encrypts the keys, and the
encrypted file is stored **only on the laptop**, in
`~/.config/openbao-unseal/keys.cred`. The laptop cannot read it; only this
host's chip can.

From then on, whenever the vault is sealed, the service `openbao-auto-unseal`
on the host looks for the laptop every 15 seconds, over Tailscale and then on
the LAN. It reads the file (port 8299), decrypts it in memory and unseals the
vault. The laptop only has to be switched on and connected; nobody has to be
logged in. It gives the file to the host's addresses only.

| Situation | Result |
|---|---|
| The laptop is off when the host restarts | the vault stays sealed until the laptop is back |
| The laptop is switched off later | no effect, the vault stays open |
| The laptop is stolen | the file is useless without the host |
| The host is stolen | the vault stays sealed, unless the thief can reach the laptop |
| The host's TPM or mainboard is replaced | unseal by hand, then run `make auto-unseal NEW_KEYS=1` |

If the host is stolen, switch the laptop's key service off and remove the host
from your Tailscale network:

```sh
sudo systemctl disable --now openbao-unseal.socket
```

Your 5 unseal keys do not change and always work by hand: keep them in your
password manager. Deleting the laptop's file does not lock you out.

**Test it** from the laptop, now and after any change to this setup. Deleting
the pod only restarts OpenBao; its data, the CA and the certificates are kept:

```sh
kubectl -n default delete pod openbao-0
# wait a minute or two, then:
kubectl -n default get pod openbao-0                             # 1/1 Running
kubectl -n default exec openbao-0 -c openbao -- bao status       # Sealed  false
```

If it stays sealed, read the service's log. It is on the host, not on the
laptop:

```sh
ssh -t diezus@192.168.50.33 sudo journalctl -u openbao-auto-unseal -n 20 --no-pager
```

The log says why it is waiting, for example that the laptop does not
answer. After deleting the vault and creating a new one, run
`make auto-unseal NEW_KEYS=1` with the new keys.

### Storage and backups

There is no volume to define by hand. K3s includes the `local-path`
StorageClass (its default), which creates the volume as a directory on the
host, under `/var/lib/rancher/k3s/storage`.

The role requests 512 MiB (`vault_storage_size`), plenty for secrets.
`local-path` does not enforce that number, so if the vault ever outgrows it,
it simply keeps using the host's disk: **there is nothing to increase**. Do
not edit `vault_storage_size` after the first deployment: Kubernetes refuses
the change and `make vault` fails. Changing it would mean taking a snapshot,
deploying the vault anew and restoring the snapshot.

The data exists only on that one disk, so back it up to the NAS, at least after
every change to the vault's secrets:

```sh
make backup
```

It runs on the laptop, with the NAS share mounted and the vault unsealed, and
asks for an OpenBao token (root or admin). The token stays hidden and is not
stored. It saves three files in `BACKUP_DIR`
(default `/mnt/NASO/Backup_Diezus.home.arpa`) and checks them. Older backups
are never deleted; remove them by hand. `RESTORE.md` is replaced on every run.

| File | What it is |
|---|---|
| `vault-<date>-<time>.snap` | everything in the vault, encrypted |
| `k3s-ansible-<date>-<time>.bundle` | this project with its git history: all the settings, roles and playbooks. Committed work only |
| `RESTORE.md` | [how to restore](roles/vault/files/RESTORE.md), step by step for each situation |

It does **not** include the applications' own data, such as their databases and
files; back that up from the application's project.

To get the project back without GitHub:

```sh
git clone -b main k3s-ansible-<date>-<time>.bundle k3s-ansible
```

The vault file holds everything in the vault: the CA, the applications' secrets, settings
and tokens. It is encrypted, and **useless without the unseal keys that were in
use when it was made**. Keep those in your password manager, not on the NAS.

**To restore**, follow [RESTORE.md](roles/vault/files/RESTORE.md); a copy lies next
to the backups. After a restore the **old** unseal keys and tokens count. Do not
run `make ca` on an empty vault before restoring into it: it would create a new CA.

## 5. Certificate authority (`make ca`)

`make ca` (or `make CA`) makes the vault the certificate authority (CA) for
`*.diezus.home.arpa`, so HTTPS works without browser warnings on devices that
trust it. Run it after `make vault`. It asks for the sudo password and then
does what the vault needs:

| State of the vault | What `make ca` does first |
|---|---|
| New | initializes it, shows the 5 keys and the root token once, waits for Enter, unseals it |
| Sealed | asks for 3 unseal keys and an OpenBao token (root or admin) |
| Open | asks for the token |

What you type stays hidden. Keys and tokens are never written to a file.

What the `ca` role sets up:

- a root CA in OpenBao, valid for 10 years. Its private key is created inside
  the vault and never leaves it. The CA is limited to `diezus.home.arpa`: it
  cannot vouch for any other site to a device that trusts it;
- a certificate for `*.diezus.home.arpa`, valid for 1 year, as Traefik's
  default certificate. Every HTTPS name that does not bring its own
  certificate uses it: the vault, and application Ingresses without a `tls:`
  secret. Applications do not handle certificates, but an Ingress restricted
  to plain HTTP answers `404 page not found` over HTTPS. If it has the
  annotation `traefik.ingress.kubernetes.io/router.entrypoints: web`, change
  the value to `web,websecure` in the application's own project;
- the public root certificate, saved as `~/diezus.home.arpa-ca.crt` on your
  specialist computer.

The certificate covers one level of names: `s3.diezus.home.arpa`, but not
`a.b.diezus.home.arpa`. The Dashboard still uses its own self-signed
certificate from `make netconf`, so its browser warning stays.

### Trusting the root certificate

**This laptop:** `make ca` does it as its last step, for Chrome/Chromium and
for `curl` and other command-line tools. It asks for the laptop's own sudo
password the first time. `make trust-ca` repeats only this step. Restart
Chrome afterwards (`chrome://restart`), then check:

```sh
curl -I https://vault.diezus.home.arpa/ui/      # HTTP/2 200, no certificate error
```

**Chrome asks for a password** (`Enter Password or Pin for "NSS Certificate
DB"`): that is the password of Chrome's certificate store, set on this laptop
at some point. It is not your sudo password or a vault key. If you do not know
it, press Ctrl-C and start a new, empty store:

```sh
certutil -L -d sql:$HOME/.pki/nssdb        # what is in the store now
mkdir -p ~/nssdb-old && mv ~/.pki/nssdb/cert9.db ~/.pki/nssdb/key4.db ~/nssdb-old/
make trust-ca
```

Check the list from the first command before the second: any other
certificates in it, for example a personal one for a company login, are no
longer available to Chrome until you import them again. Smart card modules,
such as the Belgian eID, are kept.

**Other Ubuntu computers:** copy `~/diezus.home.arpa-ca.crt` to the home folder
there and run the same commands by hand (`certutil` is in `libnss3-tools`):

```sh
# Chrome
certutil -d sql:$HOME/.pki/nssdb -A -t "C,," -n "diezus.home.arpa Root CA" -i ~/diezus.home.arpa-ca.crt
# curl and other command-line tools
sudo cp ~/diezus.home.arpa-ca.crt /usr/local/share/ca-certificates/ && sudo update-ca-certificates
```

**Browsers, by hand:**

- **Firefox:** Settings → Privacy & Security → Certificates → View
  Certificates → Authorities → Import, and allow it to identify websites.
- **Chrome/Chromium:** open `chrome://certificate-manager` and import it as a
  trusted certificate.

The file is public and safe to copy to phones and other computers.

### Renewing

Nothing renews the certificate automatically. Run `make ca` again once a year:
it issues a new one when fewer than 30 days are left and otherwise changes
nothing. The root CA is kept, so devices do not need to be set up again. To
see the expiry date, on the host:

```sh
kubectl -n kube-system get secret wildcard-tls -o jsonpath='{.data.tls\.crt}' | base64 -d | openssl x509 -noout -enddate
```

A sealed vault does not affect HTTPS: Traefik has its own copy of the
certificate.

## 6. GPU for pods (`make gpu`)

Lets pods use the host's NVIDIA GPU. `make deploy` does this as its last step.
It needs a working NVIDIA driver on the host (`nvidia-smi` shows the card),
which this project does not install. Without one, `make deploy` skips the step
with a message and still succeeds.

After installing the driver later, or to repeat only this step, run:

```sh
make gpu
```

Without a driver or without the cluster, `make gpu` stops and says so. Running
it again is safe: it reinstalls nothing and does not restart K3s. What it does:

1. installs the NVIDIA Container Toolkit from NVIDIA's package repository;
2. restarts K3s if it does not use the toolkit yet. Running pods keep running,
   but the Kubernetes API is away for a few seconds;
3. deploys the NVIDIA device plugin (Helm release `nvidia-device-plugin` in
   `kube-system`), which tells Kubernetes how many GPUs the node has;
4. runs `nvidia-smi` in a throwaway pod and shows the result. This test is
   skipped while another pod uses the GPU.

The `nvidia` RuntimeClass alone does not mean that this is done: K3s creates it
on every cluster.

An application asks for the GPU in its own project. It needs **both** settings:

```yaml
spec:
  runtimeClassName: nvidia
  containers:
    - name: app
      resources:
        limits:
          nvidia.com/gpu: 1
```

One GPU goes to one pod at a time. A second pod that asks for it stays
`Pending` until the first one is gone.

Check it at any time from the laptop:

```sh
kubectl describe node tomis | grep nvidia.com/gpu     # nvidia.com/gpu: 1
kubectl -n kube-system get pods | grep nvidia         # 1/1 Running
```

## Removing the remote installation

`make clean` runs the separate cleanup Makefile and playbook against the same
host selected by `K3S_HOST` or `INVENTORY`.

> [!CAUTION]
> `make clean` also deletes the OpenBao vault **with all its secrets**. If you
> need them, run `make backup` first (the vault must be unsealed) and keep the
> unseal keys too: the backup is useless without them.
>
> The certificate authority lives in the vault and is deleted with it. After a
> new `make ca`, every device must trust the new root certificate; remove the
> old one from each.

It removes the GPU device plugin, and the NVIDIA Container Toolkit if `make gpu`
installed it; the NVIDIA driver stays. It removes the automatic unsealing from the host and the key file and its
service from this laptop. It removes the CA's certificates from Traefik and the host, and the root
certificate from this laptop (Chrome, command-line tools and
`~/diezus.home.arpa-ca.crt`), but not from Firefox or other devices. It
uninstalls the LAN DNS
server (Helm release `k8s-gateway` and `/etc/rancher/k3s/dns`). It removes the netconf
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

This is destructive and requires typing `CLEAN` to confirm. If your devices use
the host as their DNS server, first set the router's DNS server back to
`192.168.50.1` (see [3. LAN DNS](#3-lan-dns-make-dns)). Remove the local
DNS record and any forwarding of `diezus.home.arpa` to the host from your
router separately; `make clean` cannot change router DNS.

## On the specialist computer

The specialist computer needs `make` and an SSH client. Run `make all` to
check/install Ansible, install the `kubernetes.core` collection locally, deploy
K3s and the Dashboard, and then configure the internal HTTPS route. Use
`make deploy` to install K3s and the Dashboard without running `netconf`; you
can run `make netconf` afterward. The K3s role installs Helm on the host and
uses it to install the Dashboard; a separate laptop-side Helm installation is
not needed.

You can run `make install_ansible` separately to prepare Ansible and its
collection without deploying. `make clean` cleans the remote host and
removes the root certificate from the specialist computer; it does not remove
Ansible or collections.

## Suggested test order

Test on a machine you can restore: snapshot the host or use a VM first.

1. **Connectivity:** `make ping` should report `pong` for the host.
2. **Deploy:** `make deploy`. At the end it prints the Dashboard admin token
   (store it in your vault right away, see
   [Dashboard admin token](#dashboard-admin-token)), the path of the laptop
   kubeconfig and the DNS answers from the host.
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
8. **DNS:** run the `dig` checks in
   [Debugging a name with dig](#debugging-a-name-with-dig), then the
   [new-name test](#testing-that-a-new-name-is-published-do-this-after-every-dns-change)
   with a throwaway `test.diezus.home.arpa` Ingress. Run `make dns` again:
   it should report no changes.
9. **Cleanup, last and only on the test machine:** `make clean`, type `CLEAN`,
   then confirm `ssh <host> 'command -v k3s'` prints nothing.
10. **Full run:** run `make` (deploy + netconf) on the clean host to check the
   whole flow end to end.
