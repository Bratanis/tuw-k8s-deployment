#!/usr/bin/env bash
# Install / upgrade everything inside the cluster with Helm. Idempotent:
# re-run it after any change to the charts or values.
#   Flannel (pod network) -> MetalLB (+ IP pool) -> Traefik (Ingress)
#   -> PostgreSQL -> wildcam apps "landair" and "sea"
#
#   TUW_KUBECONFIG        kubeconfig (default: k8s/kubeconfig.yaml, fetched by
#                         ansible/playbooks/03-kubernetes.yml)
#   GHCR_USER, GHCR_TOKEN only if the image on ghcr.io is private
set -euo pipefail
cd "$(dirname "$0")"

# Always use the cluster's own kubeconfig (never the current kubectl context).
export KUBECONFIG="${TUW_KUBECONFIG:-$PWD/kubeconfig.yaml}"

FLANNEL_VERSION=v0.28.11
METALLB_VERSION=0.16.2
TRAEFIK_VERSION=43.2.0

helm_up() { helm upgrade --install "$@" --wait --timeout 5m; }

[ -s "$KUBECONFIG" ] || {
  echo "$KUBECONFIG not found: run ansible/playbooks/03-kubernetes.yml first (it fetches it)" >&2
  exit 1
}
kubectl get nodes >/dev/null || {
  echo "Cannot reach the API server with $KUBECONFIG (route to 192.168.100.0/24 missing?)" >&2
  exit 1
}

echo "==> Flannel (pod network)"
# One-time migration from the old `kubectl apply` install: its DaemonSet has a
# different (immutable) selector than the chart's. The kernel keeps the pod
# routes while the DaemonSet is replaced.
if kubectl -n kube-flannel get ds kube-flannel-ds >/dev/null 2>&1 &&
  [ -z "$(kubectl -n kube-flannel get ds kube-flannel-ds -o jsonpath='{.metadata.annotations.meta\.helm\.sh/release-name}')" ]; then
  kubectl -n kube-flannel delete ds kube-flannel-ds
fi
# --take-ownership: adopt the ConfigMap/RBAC created by `kubectl apply`.
# --force-conflicts: Helm 4 uses server-side apply; fields that kubectl set
# (and the chart sets differently) would otherwise be reported as conflicts.
helm_up flannel flannel --repo https://flannel-io.github.io/flannel/ --version "$FLANNEL_VERSION" \
  -n kube-flannel --create-namespace --take-ownership --force-conflicts -f platform/flannel-values.yaml
kubectl wait --for=condition=Ready nodes --all --timeout=5m

echo "==> MetalLB (load balancer)"
helm_up metallb metallb --repo https://metallb.github.io/metallb --version "$METALLB_VERSION" \
  -n metallb-system --create-namespace -f platform/metallb-values.yaml
helm_up metallb-pool charts/metallb-pool -n metallb-system

echo "==> Traefik (Ingress)"
helm_up traefik traefik --repo https://traefik.github.io/charts --version "$TRAEFIK_VERSION" \
  -n traefik --create-namespace -f platform/traefik-values.yaml

echo "==> PostgreSQL"
helm_up postgres charts/wildcam-db -n wildcam --create-namespace

echo "==> wildcam apps"
pull_args=()
if [ -n "${GHCR_TOKEN:-}" ]; then
  pull_args=(--set-string "imageCredentials.username=${GHCR_USER:?set GHCR_USER too}"
             --set-string "imageCredentials.password=$GHCR_TOKEN")
fi
for app in landair sea; do
  helm_up "$app" charts/wildcam -n wildcam -f "values/$app.yaml" ${pull_args[@]+"${pull_args[@]}"}
done

ip=$(kubectl get svc -n traefik traefik -o jsonpath='{.status.loadBalancer.ingress[0].ip}')
echo
echo "Done:  http://$ip/landair/   http://$ip/sea/"
