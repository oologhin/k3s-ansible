# Makefile for setting up K3s and Kubernetes Dashboard using Ansible

# Variables
ANSIBLE_PLAYBOOK ?= ansible-playbook

# Deploy k3s with Ansible. Runs on the laptop; Ansible reaches the node over SSH.
# Override settings per run, e.g.:
# make ping K3S_HOST=192.168.1.20 K3S_USER=ubuntu ASK_SSH_PASS=1

# ---- Settings ----
# Any name or address that works with `ssh <name>`. Default: tomis on the LAN.
# Away from home: K3S_HOST=100.104.165.48 (Tailscale, see the README).
K3S_HOST     ?= 192.168.50.33
# Remote SSH username. Set K3S_USER= (empty) to use the SSH/Ansible default
K3S_USER     ?= diezus
# Set to 1 to have Ansible prompt for an SSH password instead of relying on keys
ASK_SSH_PASS ?= 0
# sudo program Ansible uses on the host. Ubuntu 25.10+ defaults to sudo-rs,
# whose password prompt Ansible times out on; sudo.ws is the classic sudo that
# Ubuntu still ships. Set BECOME_EXE= (empty) for hosts without sudo.ws.
BECOME_EXE   ?= sudo.ws
# Cluster name: cluster/context/user name in the laptop kubeconfig,
# written to ~/.kube/$(CLUSTER_NAME).yaml
CLUSTER_NAME ?= metamorphosis
# Node IP for k3s (empty = auto-detect)
K3S_NODE_IP  ?= 192.168.50.33
# The host's Tailscale address; `make auto-unseal` lets it fetch the encrypted
# keys from this laptop over Tailscale as well as over the LAN
K3S_TAILSCALE_IP ?= 100.104.165.48
# Set to 1 to enter the unseal keys again in `make auto-unseal`
NEW_KEYS     ?= 0
# Internal DNS domain used by the netconf, dns, vault and ca roles
DOMAIN       ?= diezus.home.arpa
# Existing folder on this laptop (a mounted NAS share) for `make backup`
BACKUP_DIR   ?= /mnt/NASO/Backup_Diezus.home.arpa
# Optional source network allowed through the host firewall (e.g. 192.168.50.0/24);
# empty = any source. Used by netconf only when ufw or firewalld is active.
FIREWALL_SOURCE ?=
# DNS server that `make dns` forwards every name outside DOMAIN to (the router)
DNS_UPSTREAM ?= 192.168.50.1

# Inline inventory: "<host>," (trailing comma = host list, not a file).
# For multi-node later: make deploy INVENTORY=inventory/metamorphosis.ini
INVENTORY ?= $(K3S_HOST),
PLAYBOOK  := playbooks/k3s_pb.yml
NETCONF_PLAYBOOK := playbooks/netconf.yml
DNS_PLAYBOOK := playbooks/dns.yml
VAULT_PLAYBOOK := playbooks/vault.yml
CA_PLAYBOOK := playbooks/ca.yml
AUTO_UNSEAL_PLAYBOOK := playbooks/auto_unseal.yml
GPU_PLAYBOOK := playbooks/gpu.yml
VARS      := -e cluster_name=$(CLUSTER_NAME) $(if $(K3S_NODE_IP),-e k3s_node_ip=$(K3S_NODE_IP))
DNS_VARS  := -e "domain=$(DOMAIN)" -e "dns_upstream=$(DNS_UPSTREAM)"
SSH_ARGS  := $(if $(K3S_USER),-u "$(K3S_USER)") $(if $(filter 1,$(ASK_SSH_PASS)),-k) $(if $(BECOME_EXE),-e ansible_become_exe=$(BECOME_EXE))

.DEFAULT_GOAL := all

help:  ## list targets
	@grep -E '^[a-z-]+:.*##' $(MAKEFILE_LIST) | awk -F':.*## ' '{printf "  %-12s %s\n", $$1, $$2}'

laptop-deps:  ## check and install Ansible on this laptop
	@if command -v ansible >/dev/null 2>&1; then \
		echo "Ansible is already installed."; \
	elif command -v apt-get >/dev/null 2>&1; then \
		echo "Ansible is missing; installing it..."; \
		sudo apt-get update && sudo apt-get install -y ansible; \
	elif command -v dnf >/dev/null 2>&1; then \
		echo "Ansible is missing; installing it..."; \
		sudo dnf install -y epel-release && sudo dnf install -y ansible; \
	else \
		echo "Unsupported package manager. Supported: apt-get, dnf" >&2; \
		exit 1; \
	fi

ping: laptop-deps  ## check Ansible can reach the node
	ansible all -i "$(INVENTORY)" $(SSH_ARGS) -m ping

check: install_ansible  ## dry run against an existing install (run deploy first)
	$(ANSIBLE_PLAYBOOK) -i "$(INVENTORY)" $(SSH_ARGS) $(PLAYBOOK) $(VARS) $(DNS_VARS) --check --diff -K

deploy: install_ansible  ## install k3s, the Dashboard, the LAN DNS (k8s_gateway) and GPU support
	$(ANSIBLE_PLAYBOOK) -i "$(INVENTORY)" $(SSH_ARGS) $(PLAYBOOK) $(VARS) $(DNS_VARS) -K

netconf: laptop-deps  ## configure Dashboard ingress and local HTTPS
	$(ANSIBLE_PLAYBOOK) -i "$(INVENTORY)" $(SSH_ARGS) $(NETCONF_PLAYBOOK) -e "domain=$(DOMAIN)" -e "netconf_firewall_source=$(FIREWALL_SOURCE)" -K

dns: install_ansible  ## (re)deploy only the LAN DNS server; needs make deploy first
	$(ANSIBLE_PLAYBOOK) -i "$(INVENTORY)" $(SSH_ARGS) $(DNS_PLAYBOOK) $(VARS) $(DNS_VARS) -K

vault: install_ansible  ## deploy the OpenBao vault; needs make deploy first
	$(ANSIBLE_PLAYBOOK) -i "$(INVENTORY)" $(SSH_ARGS) $(VAULT_PLAYBOOK) -e "domain=$(DOMAIN)" -K

ca: install_ansible  ## initialize/unseal the vault and make it the CA for *.diezus.home.arpa
	$(ANSIBLE_PLAYBOOK) -i "$(INVENTORY)" $(SSH_ARGS) $(CA_PLAYBOOK) -e "domain=$(DOMAIN)" -K
	@$(MAKE) --no-print-directory trust-ca

CA: ca

# Not an Ansible task: sudo here needs this laptop's password, not the host's.
trust-ca:  ## make this laptop trust the CA (make ca already does it)
	@./roles/ca/files/trust-on-laptop.sh add "$(DOMAIN)"

# The laptop part comes first, so the host can test fetching the keys.
auto-unseal: install_ansible  ## unseal the vault by itself after restarts, with a key file on this laptop
	@./roles/auto_unseal/files/serve-on-laptop.sh add "$(strip $(K3S_NODE_IP) $(K3S_TAILSCALE_IP))"
	$(ANSIBLE_PLAYBOOK) -i "$(INVENTORY)" $(SSH_ARGS) $(AUTO_UNSEAL_PLAYBOOK) $(VARS) -e auto_unseal_new_keys=$(if $(filter 1,$(NEW_KEYS)),true,false) -K

# Runs on the laptop only: needs its kubeconfig from make deploy, no sudo.
backup:  ## back up the vault and this project's code to BACKUP_DIR (the NAS)
	@KUBECONFIG="$(HOME)/.kube/$(CLUSTER_NAME).yaml" ./roles/vault/files/backup.sh "$(BACKUP_DIR)"

gpu: install_ansible  ## (re)run only the GPU setup for pods; needs make deploy and the NVIDIA driver
	$(ANSIBLE_PLAYBOOK) -i "$(INVENTORY)" $(SSH_ARGS) $(GPU_PLAYBOOK) -K

clean: laptop-deps  ## uninstall K3s and remove remote cluster data
	$(MAKE) --no-print-directory -f Makefile.clean clean \
		INVENTORY="$(INVENTORY)" SSH_ARGS='$(SSH_ARGS)' DOMAIN="$(DOMAIN)"

.PHONY: all help laptop-deps ping check deploy netconf dns vault ca CA trust-ca auto-unseal backup gpu clean install_ansible

# The playbook requires this collection on the specialist laptop.
install_ansible: laptop-deps  ## install Ansible and required collections on this laptop
	ansible-galaxy collection install kubernetes.core

# Default target: deploy K3s, then configure the Dashboard ingress.
all: deploy  ## install K3s and configure the Dashboard ingress
	$(MAKE) netconf
