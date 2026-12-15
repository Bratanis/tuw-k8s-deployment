# tuw-k8s-deployment
This repository contains (almost) everything we needed for  PIaaS Task 3 at the TU Wien in WS26

## VM provisioning (Ansible + Proxmox)

Creates 4 Debian 13 VMs on Proxmox: `k8s-cp-1` (control plane) and
`k8s-worker-1..3`, prepares them, and installs Kubernetes 1.37 with kubeadm
(containerd runtime). Everything inside the cluster (Flannel, MetalLB,
Traefik, PostgreSQL, the wildcam apps) is installed with Helm, see
[Cluster add-ons and apps](#cluster-add-ons-and-apps-helm).

The VMs live on `vmbr0` (`192.168.100.0/24`), a private network inside Proxmox.
Ansible reaches them by jumping through the Proxmox host (`ProxyJump`, set in
`inventory/hosts.yml`).

All Ansible files live in `ansible/`. Run every command from inside that
directory (`cd ansible`) so Ansible picks up `ansible/ansible.cfg`.

```
ansible/
├── ansible.cfg                       # project-wide Ansible settings
├── requirements.yml                  # collections to install
├── inventory/hosts.yml               # which VMs exist (names, VM IDs, IPs)
├── inventory/group_vars/*.yml        # settings per group (sizing, network, API)
├── playbooks/00-proxmox-template.yml # once: build the Debian cloud-init template
├── playbooks/01-provision-vms.yml    # clone + configure + start the VMs (Proxmox API)
├── playbooks/02-base-config.yml      # SSH into the VMs: hostname, packages, k8s prereqs
├── playbooks/03-kubernetes.yml       # containerd, kubeadm init/join, kubeconfig for the Mac
├── playbooks/04-healthcheck.yml      # read-only cluster health check (re-run any time)
└── site.yml                          # runs 01, 02, 03, 04
```

### Setup

1. Edit every line marked `CHANGE` in `ansible/inventory/hosts.yml` and
   `ansible/inventory/group_vars/all.yml`.
2. Create a Proxmox API token (Datacenter → Permissions → API Tokens; untick
   "Privilege Separation" for a quick lab setup) and export its secret:
   `export PROXMOX_TOKEN_SECRET=...`
3. Install dependencies:
   ```sh
   cd ansible
   ansible-galaxy collection install -r requirements.yml
   "$(brew --prefix ansible)/libexec/bin/pip" install proxmoxer requests
   ```

### Run

```sh
cd ansible
ansible-playbook playbooks/00-proxmox-template.yml   # once
ansible-playbook site.yml
ansible k8s_cluster -m ping                          # verify
ansible-playbook playbooks/04-healthcheck.yml        # health check, any time
```

The health check uses `kubernetes.core.k8s_info` on the control plane to check
that every node is registered and Ready, no pod is Pending/Failed and every
Deployment has all replicas ready.
Until `k8s/deploy.sh` installs Flannel only the "registered" check runs (nodes
are NotReady by design).

Use the cluster from the control-plane VM:

```sh
ssh -J root@<pve-ip> debian@192.168.100.201
kubectl get nodes
```

## Cluster add-ons and apps (Helm)

```
k8s/
├── deploy.sh              # installs/upgrades everything below, in order (idempotent)
├── build-image.sh         # builds the app image (amd64) and pushes it to GHCR
├── platform/              # values for upstream charts: flannel, metallb, traefik
├── charts/metallb-pool/   # MetalLB IPAddressPool + L2Advertisement (192.168.100.240-250)
├── charts/wildcam-db/     # PostgreSQL (one DB per app, data in a hostPath on k8s-worker-1)
├── charts/wildcam/        # the app; installed twice (landair, sea)
└── values/                # per-app values: landair.yaml, sea.yaml
```

| Release | Namespace | Runs on |
|---|---|---|
| `flannel` | `kube-flannel` | every node (DaemonSet) |
| `metallb`, `metallb-pool` | `metallb-system` | controller on the CP, speaker on every node |
| `traefik` | `traefik` | CP; LoadBalancer IP `192.168.100.240` |
| `postgres`, `landair`, `sea` | `wildcam` | workers |

### Run

```sh
# 1. Cluster (also writes k8s/kubeconfig.yaml)
cd ansible && ansible-playbook site.yml && cd ..

# 2. Route the VM network through Proxmox (API server + app IP; not persistent)
sudo route -n add -net 192.168.100.0/24 192.168.0.129

# 3. App image (once per appVersion in k8s/charts/wildcam/Chart.yaml)
colima start                                     # Docker engine (Linux VM)
docker login ghcr.io                             # GitHub PAT with write:packages
k8s/build-image.sh                               # ENGINE=podman to use Podman instead

# 4. Everything in the cluster
k8s/deploy.sh      # private image: GHCR_USER=... GHCR_TOKEN=... k8s/deploy.sh
```

Then open http://192.168.100.240/landair/ and http://192.168.100.240/sea/.
Use the cluster from the Mac with `export KUBECONFIG=$PWD/k8s/kubeconfig.yaml`.
