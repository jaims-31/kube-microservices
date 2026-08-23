# kube-microservices — Haute Disponibilité (HA)

Déploiement d'une architecture microservices (API Gateway, Books, Movies) en
mode Haute Disponibilité sur un cluster Kubernetes local (Kind), réparti sur
3 zones de disponibilité simulées.

## Architecture

- **Cluster** : 1 control-plane + **9 worker nodes**, répartis 3 par 3 sur
  3 zones simulées (`topology.kubernetes.io/zone=francecentral-1/-2/-3`),
  définies dans [`kind-config.yaml`](./kind-config.yaml) via des labels
  kubelet posés au join de chaque node.
- **Services** : 3 microservices Go (Gin) — `api-gateway` (agrège books +
  movies), `books`, `movies` — packagés dans une seule image (voir
  [`Dockerfile`](./Dockerfile)), déployés séparément via
  [`api.yaml`](./api.yaml), [`books.yaml`](./books.yaml),
  [`movies.yaml`](./movies.yaml).
- **Stratégie HA** : 3 replicas par service, un par zone, forcés par
  `topologySpreadConstraints` strict (`maxSkew: 1`,
  `whenUnsatisfiable: DoNotSchedule` sur `topology.kubernetes.io/zone`).
- **Anti-stacking (bonus)** : une règle `podAntiAffinity` *souple*
  (`preferredDuringSchedulingIgnoredDuringExecution`) évite, quand c'est
  possible, de cumuler plusieurs microservices différents sur le même node
  — pour privilégier les nodes vides.
- **Santé** : chaque service expose `/healthz`, utilisé par les 3 probes
  (`startupProbe`, `readinessProbe`, `livenessProbe`) — le trafic n'est
  routé que vers des pods prêts.
- **Zéro-downtime** : `RollingUpdate` avec `maxSurge: 1` / `maxUnavailable: 0`
  — un nouveau pod doit être prêt avant qu'un ancien ne soit arrêté.
- **PodDisruptionBudget (bonus)** : `minAvailable: 2` par service — garantit
  qu'un `kubectl drain` ne peut jamais faire tomber plus d'une réplique à la
  fois par service, tout en restant compatible avec le drain d'une zone
  entière (chaque zone ne porte qu'1 réplique par service).
- **Accès host** : `api-service` en `NodePort` (30080), mappé sur le port
  `8080` de la machine hôte via `extraPortMappings` dans `kind-config.yaml`
  — accessible en permanence sur `http://localhost:8080`, sans
  port-forward manuel.

> Note : contrairement aux autres briefs de ce repo (déploiement AKS via
> ACR), ce brief impose un cluster **local**. Les images sont donc buildées
> et chargées directement dans Kind (`kind load docker-image`), sans
> dépendance à Azure — plus simple et plus fiable pour une démo live.

## Prérequis

- Docker
- [kind](https://kind.sigs.k8s.io/) (`brew install kind`)
- kubectl (`brew install kubectl`)
- [siege](https://github.com/JoeDog/siege) (`brew install siege`)

## Lancer l'environnement

```bash
# 1. Créer le cluster (10 nodes : 1 control-plane + 9 workers)
kind create cluster --config kind-config.yaml

# 2. Vérifier les zones simulées
kubectl get nodes -L topology.kubernetes.io/zone

# 3. Builder l'image et la charger dans le cluster (pas de registre distant)
docker build -t api-gateway:v1 .
kind load docker-image api-gateway:v1 --name ha-microservices

# 4. Déployer avec Kustomize
kubectl apply -k .

# 5. Attendre que tout soit prêt
kubectl get pods -o wide -w
```

Vérifier l'accès depuis la machine hôte :

```bash
curl http://localhost:8080/data
```

## Démo — structure du déploiement

```bash
kubectl get deploy,pods -o wide
kubectl describe deploy api-deployment | grep -A5 "Pod Template"
kubectl get pods -o custom-columns=NAME:.metadata.name,NODE:.spec.nodeName,ZONE:.metadata.labels
```

## Démo — Rolling Update sans coupure

Terminal 1 (observation continue) :
```bash
watch kubectl get pods -o wide
```

Terminal 2 (déclenche une mise à jour) :
```bash
kubectl set image deployment/api-deployment api-container=api-gateway:v2 \
  --record
kubectl rollout status deployment/api-deployment
```

## Chaos Engineering

```bash
# Panne d'un seul node
./chaos/drain-node.sh <nom-du-node>
kubectl uncordon <nom-du-node>

# Panne d'une zone entière (3 nodes)
./chaos/drain-zone.sh francecentral-2

# Tout restaurer
./chaos/restore.sh
```

## Tests de charge (3 scénarios)

```bash
./loadtest/run-loadtest.sh
```

Le script enchaîne les 3 scénarios demandés par le brief et écrit les
résultats dans `loadtest/results/`. Compléter le tableau ci-dessous après
exécution (le pourcentage `Availability` est donné par Siege dans son
résumé final) :

| Scénario                              | Availability attendue | Availability mesurée | Failed transactions |
|----------------------------------------|:---------------------:|:---------------------:|:--------------------:|
| 1. LoadTest normal                     | ~100 %                 | _à compléter_          | _à compléter_         |
| 2. LoadTest + panne d'un node          | > 98-99 %              | _à compléter_          | _à compléter_         |
| 3. LoadTest + panne d'une zone entière | > 98-99 %              | _à compléter_          | _à compléter_         |

## Analyse — impact théorique des pannes

**Panne d'un node unique (sur 9).** Chaque service a 1 réplique sur ce
node ; le `drain` évince proprement ces pods (le `PodDisruptionBudget`
l'autorise puisque 2 répliques restent disponibles par service). Le
`topologySpreadConstraints` recrée le pod manquant sur un autre node de la
**même zone** si possible (2 nodes restants dans la zone), sinon
l'ordonnanceur privilégie une zone qui respecte encore `maxSkew: 1`. Impact
attendu : quasi nul, l'`api-gateway` continue de répondre via les répliques
saines des 2 autres zones — Siege ne devrait montrer qu'un pic transitoire
d'erreurs le temps que `readinessProbe` retire les pods en cours d'éviction
du load-balancing interne.

**Panne d'une zone entière (3 nodes).** Chaque service perd exactement 1
réplique sur 3 (celle qui vivait dans cette zone) — le
`PodDisruptionBudget` (`minAvailable: 2`) l'autorise de justesse. En
revanche, la réplique évincée **ne peut pas être re-créée dans une zone
existante** sans violer la contrainte stricte `whenUnsatisfiable:
DoNotSchedule` (recréer un 2ᵉ pod du même service dans une zone qui en a
déjà un romprait le `maxSkew: 1`) : elle reste `Pending` tant que la zone
n'est pas restaurée. Chaque service tourne donc temporairement en
**mode dégradé à 2 répliques sur 2 zones**, plutôt que 3 sur 3. C'est un
compromis assumé : la contrainte stricte garantit qu'on ne recolle jamais
2 répliques du même service dans la même zone (donc pas de second point de
défaillance caché), au prix d'une capacité réduite le temps de l'incident.
Une alternative moins stricte (`whenUnsatisfiable: ScheduleAnyway`)
regagnerait la 3ᵉ réplique plus vite, mais autoriserait alors 2 répliques
dans la même zone en cas de saturation — un vrai choix d'architecture à
justifier en démo.

**Rôle de l'orchestrateur.** Kubernetes ne fait ici que réagir aux
signaux qu'on lui donne : `topologySpreadConstraints` définit la règle de
répartition, les probes définissent ce qu'est un pod "sain", le
`PodDisruptionBudget` protège contre les évictions volontaires excessives,
et le contrôleur de déploiement recrée automatiquement tout pod manquant
tant que la règle de placement reste satisfiable. La haute disponibilité
n'est donc pas une propriété binaire du cluster, mais le résultat direct de
la façon dont ces contraintes ont été dimensionnées par rapport au nombre
de répliques et de zones disponibles.

## Bonus réalisés

- ✅ `PodDisruptionBudget` par service (`pdb.yaml`)
- ⬜ Traffic Distribution Policy (weighted routing / local affinity) — à
  faire si le temps le permet
