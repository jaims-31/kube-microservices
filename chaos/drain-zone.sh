#!/usr/bin/env bash
# Scenario 3 du brief HA : panne d'une zone entiere (3 nodes)
# Usage: ./chaos/drain-zone.sh <zone>   (ex: francecentral-2)
set -euo pipefail

ZONE="${1:-}"
if [ -z "$ZONE" ]; then
  echo "Zones disponibles :"
  kubectl get nodes -L topology.kubernetes.io/zone
  echo ""
  echo "Usage: $0 <zone>   (ex: francecentral-2)"
  exit 1
fi

NODES=$(kubectl get nodes -l topology.kubernetes.io/zone="$ZONE" -o jsonpath='{.items[*].metadata.name}')

if [ -z "$NODES" ]; then
  echo "Aucun node trouve pour la zone $ZONE"
  exit 1
fi

echo ">> Nodes de la zone $ZONE : $NODES"
for NODE in $NODES; do
  echo ">> Drain de $NODE..."
  kubectl drain "$NODE" \
    --ignore-daemonsets \
    --delete-emptydir-data \
    --force
done

echo ""
echo ">> Etat des pods juste apres (la zone $ZONE est down) :"
kubectl get pods -o wide

echo ""
echo ">> Pour restaurer la zone ensuite :"
for NODE in $NODES; do
  echo "   kubectl uncordon $NODE"
done
