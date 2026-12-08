# tuw-k8s-deployment
This repository contains (almost) everything we needed for  PIaaS Task 3 at the TU Wien in WS26

## VM provisioning (Ansible + Proxmox)

Creates 4 Debian 13 VMs on Proxmox: `k8s-cp-1` (control plane) and
`k8s-worker-1..3`, prepares them, and installs Kubernetes 1.37 with kubeadm
(containerd runtime, Flannel pod network).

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
├── playbooks/03-kubernetes.yml       # containerd, kubeadm init/join, Flannel
└── site.yml                          # runs 01, 02, 03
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
```

Use the cluster from the control-plane VM:

```sh
ssh -J root@<pve-ip> debian@192.168.100.201
kubectl get nodes
```
