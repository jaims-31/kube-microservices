#!/usr/bin/env bash
# Restaure tous les nodes (annule tous les drains en cours)
set -euo pipefail
for NODE in $(kubectl get nodes -o jsonpath='{.items[*].metadata.name}'); do
  kubectl uncordon "$NODE" 2>/dev/null || true
done
echo "Tous les nodes sont de nouveau schedulables."
kubectl get nodes -L topology.kubernetes.io/zone
