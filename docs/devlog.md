# Devlog: TU Wien PIaaS Task 3 (Kubernetes on Proxmox)

(Almost) All of the resources used for this exercise can be found here: https://github.com/Bratanis/tuw-k8s-deployment.git

## Part A: preparation (set up on our macs)
- NOTE: some of these steps were already partly or completly done in our previous thinkering

### Step 1: Private VM network on Proxmox (`vmbr0`, DHCP, NAT)

A bridge with no physical port, `192.168.100.0/24`, dnsmasq DHCP on it, IP
forwarding, and a MASQUERADE rule so the VMs can reach apt/registries through
the Proxmox Wi-Fi uplink (`wlo1`). Saved in `/etc/iptables/rules.v4` and
`sysctl` so the settings survive a reboot.

- (`ssh root@192.168.0.129 ...`):
```
# /etc/network/interfaces
iface vmbr0 inet static
	address 192.168.100.1/24
	bridge-ports none
	bridge-stp off
	bridge-fd 0

# ip -br addr show vmbr0
vmbr0            UP             192.168.100.1/24 fe80::68e9:ff:fe03:1ccf/64

# /etc/dnsmasq.d/vmbr0.conf
dhcp-range=192.168.100.50,192.168.100.100,12h

# iptables -t nat -S POSTROUTING
-A POSTROUTING -s 192.168.100.0/24 -o wlan0 -j MASQUERADE
-A POSTROUTING -s 192.168.100.0/24 -o wlo1 -j MASQUERADE

# cat /proc/sys/net/ipv4/ip_forward ; grep -rn ip_forward /etc/sysctl.d/
1
/etc/sysctl.d/99-ip-forward.conf:1:net.ipv4.ip_forward=1
```

### Step 2: Proxmox API token for Ansible

Created in Datacenter → Permissions → API Tokens: token `ansible` for
`root@pam`, privilege separation off. The secret is exported on the Mac as
`PROXMOX_TOKEN_SECRET` before running the playbooks. It is never committed.

- (`pveum user token list root@pam`):
```
┌─────────┬─────────┬────────┬─────────┐
│ tokenid │ comment │ expire │ privsep │
╞═════════╪═════════╪════════╪═════════╡
│ ansible │         │      0 │ 0       │
└─────────┴─────────┴────────┴─────────┘
```
`ansible/inventory/group_vars/all.yml`: `proxmox_api_user: root@pam`,
`proxmox_api_token_id: ansible`, secret read with `lookup('ansible.builtin.env', 'PROXMOX_TOKEN_SECRET')`.

### Step 3: Controller dependencies on the Mac

`ansible-galaxy collection install -r requirements.yml`, and `proxmoxer` in Ansible's
own Python. For kubernetes also helm and kubectl were installed.

```
$ ansible --version | head -1
ansible [core 2.22.1]
$ ansible-galaxy collection list
ansible.posix                            2.2.2
community.general                        14.1.0
community.proxmox                        2.1.0
$ "$(brew --prefix ansible)/libexec/bin/python" -c 'import proxmoxer; print(proxmoxer.__version__)'
proxmoxer 2.3.0
$ helm version --short
v4.3.3+gcd79a89
$ kubectl version   # client
Client Version: v1.37.3
```

### Step 4: Inventory values set for this environment

```
hosts.yml:      pve ansible_host: 192.168.0.129
hosts.yml:      ansible_ssh_common_args: "-o ProxyJump=root@{{ hostvars['pve'].ansible_host }}"
hosts.yml:      k8s-cp-1 vmid 201 / 192.168.100.201
                k8s-worker-1..3 vmid 211-213 / 192.168.100.211-213
all.yml:        proxmox_node: kuba
all.yml:        template_vmid: 9000, template_name: debian-13-cloud
```

---

## Part B: Cluster creation (Ansible)

- NOTE: since ansible was part of the previous exercise, the playbooks were largely AI generated. Instructions on how the playbooks should be structured as well as the specific configurations (values described above) were done by us.

### Step 5: Build the Debian 13 cloud-init template (once)

`cd ansible && ansible-playbook playbooks/00-proxmox-template.yml`

- (`qm config 9000` on Proxmox):
```
name: debian-13-cloud
ostype: l26
template: 1
```
- example run (not first run of this playbook):
```
PLAY RECAP *****************************************************************************************************
pve                        : ok=3    changed=1    unreachable=0    failed=0    skipped=4    rescued=0    ignored=0
```

### Step 6: Provision VMs and install Kubernetes

```sh
export PROXMOX_TOKEN_SECRET=...
cd ansible && ansible-playbook site.yml      # 01 provision → 02 base config → 03 kubeadm
```
Playbook 03 also writes `k8s/kubeconfig.yaml` for the Mac.

- VMs on Proxmox (`qm list`, k8s VMs only):
```
VMID NAME          STATUS   MEM(MB)  BOOTDISK(GB)
 201 k8s-cp-1      running  3000     20.00
 211 k8s-worker-1  running  3000     40.00
 212 k8s-worker-2  running  3000     40.00
 213 k8s-worker-3  running  3000     40.00
9000 debian-13-cloud stopped 2048     3.00
```

- nodes (`kubectl get nodes -o wide`):
```
NAME           STATUS   ROLES           AGE     VERSION   INTERNAL-IP       OS-IMAGE                       CONTAINER-RUNTIME
k8s-cp-1       Ready    control-plane   4d22h   v1.37.3   192.168.100.201   Debian GNU/Linux 13 (trixie)   containerd://1.7.24
k8s-worker-1   Ready    <none>          4d22h   v1.37.3   192.168.100.211   Debian GNU/Linux 13 (trixie)   containerd://1.7.24
k8s-worker-2   Ready    <none>          4d22h   v1.37.3   192.168.100.212   Debian GNU/Linux 13 (trixie)   containerd://1.7.24
k8s-worker-3   Ready    <none>          4d22h   v1.37.3   192.168.100.213   Debian GNU/Linux 13 (trixie)   containerd://1.7.24
```

- base config on `k8s-cp-1` (`ssh -J root@192.168.0.129 debian@192.168.100.201 ...`):
```
# apt-mark showhold
kubeadm
kubectl
kubelet
# /proc/swaps        → header only (swap off)
# sysctl
net.ipv4.ip_forward = 1
net.bridge.bridge-nf-call-iptables = 1
# /etc/hosts
192.168.100.201 k8s-cp-1
192.168.100.211 k8s-worker-1
192.168.100.212 k8s-worker-2
192.168.100.213 k8s-worker-3
# /etc/containerd/config.toml (CNI path fix)
[plugins."io.containerd.grpc.v1.cri".cni]
  bin_dir = "/opt/cni/bin"
```

- control plane pods (`kubectl get pods -n kube-system`): `etcd`,
`kube-apiserver`, `kube-controller-manager`, `kube-scheduler` on k8s-cp-1, 4×
`kube-proxy` (one per node), 2× `coredns`. All `1/1 Running`, 0 restarts, age 4d22h.

- snippet from the second run of the site.yml playbook (our playbooks are idempotent)
```
TASK [Run kubeadm join] ****************************************************************************************
skipping: [k8s-worker-1]
skipping: [k8s-worker-2]
skipping: [k8s-worker-3]

PLAY [Verify the cluster] **************************************************************************************

TASK [Gathering Facts] *****************************************************************************************
ok: [k8s-cp-1]

TASK [Wait until every node is registered] *********************************************************************
ok: [k8s-cp-1]

TASK [Show the nodes] ******************************************************************************************
ok: [k8s-cp-1] =>
    nodes.stdout_lines:
    - k8s-cp-1       Ready   control-plane   4d23h   v1.37.3
    - k8s-worker-1   Ready   <none>          4d23h   v1.37.3
    - k8s-worker-2   Ready   <none>          4d23h   v1.37.3
    - k8s-worker-3   Ready   <none>          4d23h   v1.37.3

PLAY RECAP *****************************************************************************************************
k8s-cp-1                   : ok=31   changed=0    unreachable=0    failed=0    skipped=2    rescued=0    ignored=0
k8s-worker-1               : ok=24   changed=0    unreachable=0    failed=0    skipped=4    rescued=0    ignored=0
k8s-worker-2               : ok=24   changed=0    unreachable=0    failed=0    skipped=4    rescued=0    ignored=0
k8s-worker-3               : ok=24   changed=0    unreachable=0    failed=0    skipped=4    rescued=0    ignored=0
```

---

## Part C: Getting the apps running (Helm)

### Step 7: Route from the Mac to the VM network

The home router doesn't know `192.168.100.0/24`, so the Mac sends it through
Proxmox. This route is not persistent. 

`sudo route -n add -net 192.168.100.0/24 192.168.0.129`

- (`netstat -rn -f inet`):
```
Destination        Gateway            Flags               Netif Expire
192.168.100        192.168.0.129      UGSc                  en0
```
The API server answers through this route (`kubectl version` → `Server Version: v1.37.3`).

### Step 8: Build and push the app image to GHCR

```sh
colima start                      # Docker engine
docker login ghcr.io              # GitHub PAT with write:packages
k8s/build-image.sh                # linux/amd64, tag = chart appVersion
```

```
$ docker context show         → colima
$ colima status               → colima is running ... runtime: docker
$ docker image ls ghcr.io/bratanis/wildcam-logger
IMAGE                                   ID             DISK USAGE   CONTENT SIZE
ghcr.io/bratanis/wildcam-logger:0.1.0   17a36eb6df0c        252MB         60.9MB
$ kubectl get deploy -n wildcam  → both Deployments run ghcr.io/bratanis/wildcam-logger:0.1.0
```

The pushed package on GitHub (private, tag `0.1.0`):

![wildcam-logger 0.1.0 package on GHCR](gh-package.png)

### Step 9: Create a GHCR read token and deploy everything

The package is private, so the nodes need credentials. A GitHub PAT with
`read:packages` was created and passed to the deploy script. The script must get it on every run.

`GHCR_USER=bratanis GHCR_TOKEN=<pat> k8s/deploy.sh`

- releases (`helm list -A`):
```
NAME          NAMESPACE       REVISION  STATUS    CHART               APP VERSION
flannel       kube-flannel    3         deployed  flannel-v0.28.11    v0.28.11
metallb       metallb-system  2         deployed  metallb-0.16.2      v0.16.2
metallb-pool  metallb-system  2         deployed  metallb-pool-0.1.0
traefik       traefik         2         deployed  traefik-43.2.0      v3.8.1
postgres      wildcam         2         deployed  wildcam-db-0.1.0    17
landair       wildcam         2         deployed  wildcam-0.1.0       0.1.0
sea           wildcam         1         deployed  wildcam-0.1.0       0.1.0
```
- Flannel on every node (`kubectl get pods -n kube-flannel -o wide`):
```
kube-flannel-ds-wms85   1/1 Running   k8s-cp-1
kube-flannel-ds-zhkt8   1/1 Running   k8s-worker-1
kube-flannel-ds-hv7fr   1/1 Running   k8s-worker-2
kube-flannel-ds-44dzg   1/1 Running   k8s-worker-3
```

- MetalLB (controller on the CP, speaker on all nodes, pool):
```
metallb-controller-58f4c47465-lwxlv   1/1 Running   k8s-cp-1
metallb-speaker-*                     1/1 Running   k8s-cp-1, k8s-worker-1, -2, -3
ipaddresspool.metallb.io/metallb-pool   AUTO ASSIGN true   ["192.168.100.240-192.168.100.250"]
l2advertisement.metallb.io/metallb-pool ["metallb-pool"]
```

- Traefik (on the CP, gets the MetalLB IP, default IngressClass):
```
pod/traefik-5bc7d448f5-vpkw9   1/1 Running   k8s-cp-1
service/traefik   LoadBalancer   10.111.167.235   192.168.100.240   80:30207/TCP,443:32362/TCP
traefik (default)   traefik.io/ingress-controller
```

- PostgreSQL (`kubectl get sts,pv,pvc -n wildcam`, database list via `psql`):
```
statefulset.apps/postgres   1/1   docker.io/library/postgres:17
pod/postgres-0              1/1 Running   k8s-worker-1
pv  wildcam-postgres-data   2Gi  RWO  Retain  Bound  wildcam/postgres-data
pvc postgres-data           Bound  wildcam-postgres-data  2Gi
$ kubectl exec -n wildcam postgres-0 -- psql -U "$POSTGRES_USER" -d postgres -Atc "select datname from pg_database where not datistemplate"
postgres
wildcam
wildcam_landair
wildcam_sea
```
Secret `postgres` holds keys `POSTGRES_PASSWORD`, `POSTGRES_USER` (values not shown).

- apps (`kubectl get pods,svc,ingress,secrets -n wildcam -o wide`):
```
landair-7696cbd8bb-9gw6j  1/1 Running  k8s-worker-2
landair-7696cbd8bb-w5674  1/1 Running  k8s-worker-3
landair-7696cbd8bb-xqktr  1/1 Running  k8s-worker-3
sea-6d984864c-gqhtq       1/1 Running  k8s-worker-2
sea-6d984864c-mftns       1/1 Running  k8s-worker-1
sea-6d984864c-p6mv4       1/1 Running  k8s-worker-3
deployment.apps/landair   3/3     deployment.apps/sea   3/3
service/landair  ClusterIP 10.106.3.36   80/TCP
service/sea      ClusterIP 10.104.172.210 80/TCP
ingress/landair  traefik  *  192.168.100.240  80
ingress/sea      traefik  *  192.168.100.240  80
secret/landair-pull, secret/sea-pull   kubernetes.io/dockerconfigjson
```

### Step 10: Check the apps from the Mac

- (`curl` from the Mac):
```
$ curl -s -o /dev/null -w '%{http_code}' http://192.168.100.240/landair/   → 200
$ curl -s http://192.168.100.240/landair/health
{"host":"landair-7696cbd8bb-w5674","status":"ok"}
$ curl -s -o /dev/null -w '%{http_code}' http://192.168.100.240/sea/       → 200
$ curl -s http://192.168.100.240/sea/health
{"host":"sea-6d984864c-gqhtq","status":"ok"}
```
Browser: one test entry was saved per app, which shows that writes reach Postgres. Each
page prints the pod that served it ("Ausgeliefert von"). For each app the page was loaded twice, and the two
requests were answered by **different pods**. So the Service really load-balances over the 3
replicas instead of sending everything to one pod.

**Land & Air:** `landair-7696cbd8bb-w5674` and `landair-7696cbd8bb-xqktr`

![landair served by pod w5674](landair-node-wp6.png)
![landair served by pod xqktr](landair-node-xqk.png)

**Sea:** `sea-6d984864c-gqhtq` (on k8s-worker-2) and `sea-6d984864c-p6mv4` (on k8s-worker-3)

![sea served by pod gqhtq](sea-node-gqh.png)
![sea served by pod p6mv4](sea-node-p6m.png)

Both pods of an app show the same entry (`testtier` / `testenv` for landair,
`testmeertier` / `testenvmeer` for sea), so the state lives in the shared Postgres database
and not in the pod. The pod names match the running pods listed in Step 9. Note that both
landair pods happen to run on `k8s-worker-3`, so for landair the screenshots show
two different pods rather than two different nodes. For sea they are two different nodes.

### Arch overview:
``` mermaid
flowchart TB
    mac["Mac (browser, kubectl, helm)"]
    ip["192.168.100.240<br/>MetalLB L2 (ARP)<br/>one elected node answers"]

    subgraph nsT["namespace: traefik (on k8s-cp-1)"]
        traefik["Traefik Ingress controller"]
    end

    subgraph nsW["namespace: wildcam"]
        subgraph relL["release: landair (chart wildcam)"]
            svcL["Service landair"]
            podsL["3 landair pods<br/>on workers"]
        end
        subgraph relS["release: sea (chart wildcam)"]
            svcS["Service sea"]
            podsS["3 sea pods<br/>on workers"]
        end
        subgraph db["chart: wildcam-db"]
            pg[("postgres-0 (StatefulSet)<br/>wildcam_landair, wildcam_sea<br/>PVC: local-path")]
        end
    end

    mac -->|"route or tunnel to 192.168.100.0/24"| ip
    ip -->|"kube-proxy"| traefik
    traefik -->|"/landair"| podsL
    traefik -->|"/sea"| podsS
    svcL -.->|"supplies pod IPs"| traefik
    svcS -.->|"supplies pod IPs"| traefik
    podsL --> pg
    podsS --> pg

    flannel["Flannel (DaemonSet on all 4 nodes)<br/>Pod traffic between nodes uses VXLAN<br/>node IPs .201 and .211 to .213"]
    db ~~~ flannel
```

---

## Overview of the Helm charts

A request goes through the charts in this order:

```
browser ─► 192.168.100.240 ─► Traefik ─► Service landair / sea ─► app pods ─► Service postgres ─► postgres-0
           (metallb + pool)   (traefik)  (wildcam)                (wildcam)   (wildcam-db)
           all pod-to-pod traffic between nodes: flannel
```

### But why Helm? 
Our cluster runs two apps, landair and sea. They use the same image and need the same set of objects: a Deployment, a Service, a ConfigMap and an Ingress. Only a few values differ.
With plain kubectl you would write the four YAML files twice and keep them in sync by hand. Change the memory limit and you have to remember to change it in both copies. Then there are the third-party tools (Flannel, MetalLB, Traefik), each made of dozens of objects you would have to download, edit and keep track of. 
If we decide to split land and air or add a third deployment later, helm helps us scale our operations faster and in a more coordinated way.

`deploy.sh` installs them in dependency order: each chart needs the ones before it.

### `flannel` (upstream, namespace `kube-flannel`)
- **What:** the pod network (CNI plugin). A DaemonSet puts one `flanneld` pod on every
  node. It gives each node's pods their own subnet from `10.244.0.0/16` and connects the
  nodes through a VXLAN overlay (UDP 8472 between the node IPs).
- **With the rest:** the kubelet calls Flannel's CNI plugin whenever it creates a pod,
  to give the pod an IP. Services, Ingress and MetalLB all end up forwarding to pod
  IPs, which other nodes can only reach through this overlay.
- **Why:** kubeadm doesn't include a pod network. Without one, nodes stay `NotReady`, CoreDNS
  never starts, and pods on different nodes can't talk to each other.

### `metallb` (upstream, namespace `metallb-system`)
- **What:** a load balancer for bare-metal clusters. The **controller** (Deployment, on the
  CP) gives every `type: LoadBalancer` Service an IP from a pool. The **speaker**
  (DaemonSet, every node) answers ARP requests for that IP on the VM network.
- **With the rest:** in L2 mode one speaker answers for the IP at a time. The CP never
  answers (kubeadm's `exclude-from-external-load-balancers` label), so it is a worker. That
  node's kube-proxy forwards the traffic to the Traefik pod. If that node fails, another
  speaker takes over the IP.
- **Why:** on a cloud provider, the provider creates the load balancer. On Proxmox nothing
  does, so a `LoadBalancer` Service would stay `<pending>` forever.

### `metallb-pool` (local, namespace `metallb-system`)
- **What:** two MetalLB custom resources: an `IPAddressPool` (`192.168.100.240–250`)
  and an `L2Advertisement` that tells the speakers to announce addresses from it via ARP.
- **With the rest:** the MetalLB controller reads the pool when it assigns IPs; the
  speakers read the advertisement.
- **Why:** MetalLB doesn't assign any IPs until a pool exists. It is a separate chart
  because the resource types (CRDs) only exist after the `metallb` chart is installed, and its
  webhook has to be running first.

### `traefik` (upstream, namespace `traefik`)
- **What:** the Ingress controller, one Traefik pod on the CP behind a `LoadBalancer`
  Service that is pinned to `192.168.100.240`. It also creates the default IngressClass `traefik`.
- **With the rest:** MetalLB gives its Service the external IP. Traefik watches the
  Ingress objects (`/landair`, `/sea`) and the EndpointSlices of the Services behind them, and
  sends each request straight to a ready app pod. It writes its IP into the Ingress
  status, which is why `kubectl get ingress` shows `.240`.
- **Why:** without it every app would need its own external IP and port. With it, one IP
  serves both apps, routed by URL path (the job the `ptraefik` VM did in Task 2).

### `wildcam-db` (local, release `postgres`, namespace `wildcam`)
- **What:** PostgreSQL 17 as a StatefulSet (`postgres-0`), a headless Service `postgres`,
  a Secret with a generated password, an init script that creates `wildcam_landair` and
  `wildcam_sea`, and a PersistentVolume + Claim for a folder on k8s-worker-1.
- **With the rest:** the PV's `nodeAffinity` makes the scheduler place the pod on
  k8s-worker-1, where the data folder is. The app chart reads the same Secret for its database
  credentials and connects to the DNS name `postgres`.
- **Why:** each app pod would otherwise keep its own SQLite file, so the 3 replicas
  would show different data. One shared database outside the app pods keeps all replicas
  in sync, and the data survives pod restarts and `helm uninstall` (`resource-policy: keep`).

### `wildcam` (local, installed twice: releases `landair` and `sea`, namespace `wildcam`)
- **What:** the app itself: a Deployment (3 replicas spread over the workers), a ConfigMap
  (`APP_TITLE`, `SCRIPT_NAME`), a ClusterIP Service, an Ingress for the path prefix, and
  optionally the GHCR pull Secret.
- **With the rest:** the `wait-for-db` init container waits for the `postgres` Service. The
  pods build `DATABASE_URL` from the `wildcam-db` Secret, and readiness probes on
  `/<prefix>/health` decide which pods Traefik sends traffic to. The Ingress hooks the
  release into Traefik. The pull Secret lets the nodes download the private image.
- **Why:** the same image runs as two apps that differ only in their settings
  (`values/landair.yaml`, `values/sea.yaml`). One chart installed twice replaces the
  `apps:` loop from Task 2, with history and rollback for each release (`helm history`, `helm rollback`).

---

## Monitoring

Basic health check as an Ansible playbook: `ansible/playbooks/04-healthcheck.yml`.
It runs at the end of `site.yml` and can be re-run on its own at any time
(`cd ansible && ansible-playbook playbooks/04-healthcheck.yml`). It only reads, so it
never changes the cluster. The single exception: on its first run it installs
`python3-kubernetes` on the control plane.

**How it works**
- Runs on `k8s-cp-1` with its `admin.conf`, not on the Mac. That way it also works
  right after `site.yml`, before the Mac has the route to `192.168.100.0/24`.
- Uses the `kubernetes.core.k8s_info` module (based on the [oneuptime guide](https://oneuptime.com/blog/post/2026-02-21-ansible-get-kubernetes-resource-info/view)).
  It asks the API server for objects (Nodes, Pods, Deployments) and returns them as data.
  We filter that data with Jinja2 (`selectattr`, `map`, `flatten`) instead of parsing `kubectl` text output.
- Every check is a `k8s_info` call with `until` / `retries` / `delay`. It keeps asking
  (up to ~3–5 min) until the condition holds and fails the task if it never does. So a
  cluster that is still starting up isn't reported as broken.
- Before `k8s/deploy.sh` has installed Flannel, nodes are NotReady by design. The playbook
  looks for the `kube-flannel` DaemonSet first and runs only the "registered" check if it's missing.

**What it proves** (when every task is green)
1. **Every node in the inventory is registered.** This also proves the API server and etcd
   answer, since the query goes through them.
2. **Every node is Ready.** The node's `Ready` condition is `True`, so kubelet, containerd and
   the pod network work on all 4 VMs. A stopped kubelet would show up here, which is why there's no separate service check.
3. **No pod is Pending or Failed.** A server-side `field_selectors` query
   (`status.phase!=Running`, `status.phase!=Succeeded`) returns nothing. This catches unschedulable
   pods, image pull errors and crashed Jobs.
4. **Every Deployment has all replicas ready** (`status.unavailableReplicas` is unset). This catches
   crash-looping pods, which still count as phase `Running`. Because the wildcam pods have
   readiness probes on `/<prefix>/health`, this means landair and sea answer HTTP inside the cluster.

Verified on the running cluster: all checks green, with 4/4 nodes Ready and 5/5 Deployments
fully ready (coredns, metallb-controller, traefik, landair, sea):
```
PLAY [Check cluster health] ********************************************************************************************************************************************

TASK [Install the Python kubernetes library (needed by k8s_info)] ******************************************************************************************************
ok: [k8s-cp-1]

TASK [Every node is registered] ****************************************************************************************************************************************
ok: [k8s-cp-1]

TASK [Check whether the pod network (Flannel) is installed] ************************************************************************************************************
ok: [k8s-cp-1]

TASK [Every node is Ready] *********************************************************************************************************************************************
ok: [k8s-cp-1]

TASK [No pod is Pending or Failed] *************************************************************************************************************************************
ok: [k8s-cp-1]

TASK [Every Deployment has all replicas ready] *************************************************************************************************************************
ok: [k8s-cp-1]

PLAY RECAP *************************************************************************************************************************************************************
k8s-cp-1                   : ok=6    changed=0    unreachable=0    failed=0    skipped=0    rescued=0    ignored=0
```

**Limitations**
- It only checks when someone runs it. It isn't continuous monitoring and sends no alerts.
  It could run from `cron`, but the proper way is Prometheus + Alertmanager (e.g.
  `kube-prometheus-stack`) with Grafana dashboards. We didn't set that up.
- It only checks the *state Kubernetes reports*. It doesn't test the apps from outside
  (MetalLB IP → Traefik → Ingress). Step 10's `curl .../health` does that by hand.
- DaemonSets and StatefulSets (Flannel, MetalLB speaker, Postgres) aren't checked directly.
  A broken Flannel pod usually shows up as a NotReady node, and a broken Postgres as apps
  failing their readiness probe.
- No resource checks: disk, memory and CPU pressure and the size of the Postgres hostPath volume aren't checked.
- On failure it only says *which check* failed. The raw `k8s_info` output shows the details, but
  you still need `kubectl describe` / `kubectl logs` to find the cause.


---

## Second control-plane node (`k8s-cp-2`)

A second control plane is a second VM that runs its own copy of the API server, scheduler,
controller-manager and etcd as static pods, joined with `kubeadm join --control-plane`.
This is for practice, not for high availability (see the limitations below).

**What had to change**
- **Inventory:** `k8s-cp-2` added to `k8s_control` with VM ID/IP **204 / 192.168.100.204**.
  202 and 203 are taken by unrelated VMs on the Proxmox host. `01`/`02` and the package play
  of `03` then handle the new VM automatically.
- **`kubeadm init` only on the first CP:** that play now targets `k8s_control[0]`. On all of
  `k8s_control` it would have created a second, separate cluster on `cp-2`.
- **`controlPlaneEndpoint`:** `kubeadm join --control-plane` refuses to run without it, and our
  cluster was initialised without it. Fresh builds now pass
  `--control-plane-endpoint=192.168.100.201:6443` to `kubeadm init`. For the existing
  cluster a task adds `controlPlaneEndpoint: 192.168.100.201:6443` to the `kubeadm-config`
  ConfigMap once. It is cp-1's own IP, which its API server certificate already covers, so no
  certificates had to be regenerated.
- **New play "Join additional control-plane nodes"** (`k8s_control[1:]`). On cp-1 it runs
  `kubeadm init phase upload-certs --upload-certs` (shares the CA, etcd and service-account keys
  encrypted for 2 h and prints the decryption key) and `kubeadm token create --print-join-command`.
  Then on cp-2 it runs `kubeadm join … --control-plane --certificate-key <key>`. It is skipped
  once `/etc/kubernetes/kubelet.conf` exists.
- **Health check:** `04-healthcheck.yml` now runs only on `k8s_control[0]`. It expects as many
  Ready nodes as the inventory lists, so 5 now.

**Limitations**
- No VIP or load balancer in front of the API servers. All kubelets, `k8s/kubeconfig.yaml` and the
  endpoint itself point at cp-1, so the cluster still goes down with cp-1.
- 2 etcd members need both to be up for quorum. Losing *either* CP stops the cluster, which is
  worse than 1 member. Real HA needs 3 CPs plus a VIP (e.g. kube-vip) as `controlPlaneEndpoint`.
- Traefik and the MetalLB controller select `node-role.kubernetes.io/control-plane`, so they
  may now be scheduled on either CP.

---

## Summary of the automation

**Ansible (`ansible/`)**: builds the cluster from nothing. Runs from the Mac and
reaches the VMs through Proxmox (`ProxyJump`).
- `00-proxmox-template.yml` (once, SSH + `qm`): downloads the Debian 13 generic cloud
  image and turns it into template 9000. Fails with clean-up steps if it finds a half-built template.
- `01-provision-vms.yml` (Proxmox API from localhost): clones the template into
  `k8s-cp-1` + 3 workers, sets CPU/RAM/cloud-init (static IPs, user `debian`),
  resizes disks, starts them. Checks VM names so it never changes a VM it doesn't own, and only
  reconfigures when the values differ.
- `02-base-config.yml`: hostname, `/etc/hosts` (Jinja2 template), packages, swap off,
  `overlay`/`br_netfilter` modules, Kubernetes sysctls.
- `03-kubernetes.yml`: containerd (systemd cgroups + CNI `bin_dir` fix), Kubernetes apt
  repo with held `kubeadm/kubelet/kubectl` v1.37, `kubeadm init` (pod CIDR
  `10.244.0.0/16`, extra API cert SAN), `kubeadm join` for the workers, fetches
  `admin.conf` to `k8s/kubeconfig.yaml`.
- `04-healthcheck.yml`: read-only health check with `kubernetes.core.k8s_info` (see
  [Monitoring](#monitoring)).
- `site.yml` runs 01 → 02 → 03 → 04. Re-runs make no changes (idempotent).

**Helm (`k8s/`)**: everything inside the cluster.
- Upstream charts with pinned versions and values in `k8s/platform/`: Flannel v0.28.11
  (pod network), MetalLB 0.16.2 (L2 only, controller on the CP), Traefik 43.2.0 (on the CP,
  fixed LB IP `.240`, default IngressClass).
- Local charts: `metallb-pool` (IP pool `.240–.250` + L2Advertisement), `wildcam-db`
  (Postgres 17 StatefulSet, hostPath PV on k8s-worker-1, generated password kept
  across upgrades, init script creates one DB per app), `wildcam` (Deployment ×3 with
  topology spread, wait-for-db init container, health probes, ConfigMap, Service,
  path-prefix Ingress, optional GHCR pull Secret). Installed twice through
  `values/landair.yaml` and `values/sea.yaml`.

**Scripts**
- `k8s/build-image.sh`: builds `../../wildcam-logger` for `linux/amd64` and pushes it.
  It reads the image name and tag from the chart, so the chart and the image always match.
  `ENGINE` and `APP_DIR` override the defaults.
- `k8s/deploy.sh`: one idempotent `helm upgrade --install --wait` sequence:
  Flannel → nodes Ready → MetalLB → pool → Traefik → Postgres → landair, sea. Always uses
  `k8s/kubeconfig.yaml`, first checks that the file exists and the API server is reachable, does the one-time
  migration of the old kubectl-installed Flannel DaemonSet, adds the pull credentials when
  `GHCR_USER`/`GHCR_TOKEN` are set, and prints the app URLs.

--- 

## AI usage and sources:

### Claude 5.5 (Opus, Sonnet and Haiku) was used for:
- initial planning and getting an understanding of the task with the ["grill-me" skill](https://github.com/mattpocock/skills/tree/main/skills/productivity/grill-me)
- debugging, answering questions
- generating and fixing code after a first manual draft
- most of the ansible deployment (was already part of the previous task)
- for the formatting of this document and filling in details

### Online sources:
- [Official Helm documentation](https://helm.sh/docs/intro/quickstart)
- [Official K8s documentation](https://kubernetes.io/docs/setup/)
- [Youtube helm guide](https://www.youtube.com/watch?v=IQxjkwRKtAc&t=198s)
- [Healthchecks w ansible](https://oneuptime.com/blog/post/2026-02-21-ansible-get-kubernetes-resource-info/view)
