#!/usr/bin/env bash
# Orchestration des 3 scenarios de LoadTest (LT) demandes par le brief HA.
# Prerequis : siege installe (brew install siege), cluster up, api-service
# joignable sur http://localhost:8080 (NodePort mappe via kind-config.yaml).
set -uo pipefail

URL="http://localhost:8080/data"
DURATION="60S"
CONCURRENCY="15"
RESULTS_DIR="loadtest/results"
mkdir -p "$RESULTS_DIR"

run_siege() {
  siege -c "$CONCURRENCY" -t "$DURATION" "$URL" > "$1" 2>&1
}

echo "======================================================"
echo " Scenario 1 : LoadTest normal (aucune panne)"
echo " Succes attendu : ~100%"
echo "======================================================"
run_siege "$RESULTS_DIR/scenario-1-normal.log"
tail -n 15 "$RESULTS_DIR/scenario-1-normal.log"

echo ""
echo "======================================================"
echo " Scenario 2 : LoadTest + panne d'un seul node"
echo "======================================================"
kubectl get nodes -L topology.kubernetes.io/zone
read -rp "Nom du node a drainer pendant le test : " NODE_TO_DRAIN

run_siege "$RESULTS_DIR/scenario-2-node-down.log" &
SIEGE_PID=$!
sleep 10
./chaos/drain-node.sh "$NODE_TO_DRAIN"
wait $SIEGE_PID
tail -n 15 "$RESULTS_DIR/scenario-2-node-down.log"
kubectl uncordon "$NODE_TO_DRAIN"

echo ""
echo "======================================================"
echo " Scenario 3 : LoadTest + panne d'une zone entiere"
echo "======================================================"
kubectl get nodes -L topology.kubernetes.io/zone
read -rp "Zone a couper pendant le test (ex: francecentral-2) : " ZONE_TO_DRAIN

run_siege "$RESULTS_DIR/scenario-3-zone-down.log" &
SIEGE_PID=$!
sleep 10
./chaos/drain-zone.sh "$ZONE_TO_DRAIN"
wait $SIEGE_PID
tail -n 15 "$RESULTS_DIR/scenario-3-zone-down.log"

echo ""
echo "Restauration de tous les nodes..."
./chaos/restore.sh

echo ""
echo "======================================================"
echo " Resultats complets dans : $RESULTS_DIR/"
echo " -> reporte le % 'availability' de chaque scenario"
echo "    dans le tableau du README."
echo "======================================================"
