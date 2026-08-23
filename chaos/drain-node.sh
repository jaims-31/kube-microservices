#!/usr/bin/env bash
# Scenario 2 du brief HA : panne d'un seul worker node
# Usage: ./chaos/drain-node.sh <nom-du-node>
set -euo pipefail

NODE="${1:-}"
if [ -z "$NODE" ]; then
  echo "Nodes disponibles :"
  kubectl get nodes -L topology.kubernetes.io/zone
  echo ""
  echo "Usage: $0 <nom-du-node>"
  exit 1
fi

echo ">> Drain du node $NODE (simulation panne de node)..."
kubectl drain "$NODE" \
  --ignore-daemonsets \
  --delete-emptydir-data \
  --force

echo ""
echo ">> Etat des pods juste apres (surveille la reprogrammation) :"
kubectl get pods -o wide

echo ""
echo ">> Pour restaurer le node ensuite : kubectl uncordon $NODE"
