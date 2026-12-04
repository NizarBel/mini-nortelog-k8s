#!/usr/bin/env bash
# Ejecuta las pruebas de docs/pruebas.md y guarda la salida en docs/evidencias/prueba-N.txt
#
# Uso:  scripts/pruebas.sh <número de prueba | todas>
#       scripts/pruebas.sh 1          # solo la prueba 1
#       scripts/pruebas.sh todas      # de la 1 a la 7 (unos 25-30 minutos)
#
# Requisitos: el entorno levantado (make cluster secret deploy test) y un .env válido.
# AVISO: las pruebas 6 y 7 BORRAN y recrean el clúster.
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1

NS=mini-nortelog
K="kubectl --context k3d-mini-nortelog -n ${NS}"
PORT=8080
EVID=docs/evidencias
mkdir -p "$EVID"

# --- utilidades -------------------------------------------------------------------
titulo() { printf '\n=== %s ===\n' "$*"; }
# run: muestra el comando (como en una terminal) y lo ejecuta
run() { printf '\n$ %s\n' "$*"; eval "$*"; }
ahora() { date +%s; }
hora() { date +%H:%M:%S; }
url() { curl -s -o /dev/null -w '%{http_code}' --max-time 3 -H "Host: $1.nortelog.localhost" "http://localhost:${PORT}/"; }
psql_q() { $K exec deploy/postgres -- sh -c "psql -U \"\$POSTGRES_USER\" -d \"\$POSTGRES_DB\" -c \"$1\""; }
espera_postgres() {
  $K rollout status deploy/postgres --timeout=180s >/dev/null
  for _ in $(seq 60); do
    $K exec deploy/postgres -- sh -c 'pg_isready -q -U "$POSTGRES_USER"' 2>/dev/null && return 0
    sleep 2
  done
  return 1
}

# --- 1. Autorreparación -------------------------------------------------------------
prueba1() {
  titulo "Prueba 1 · Autorreparación: borro un Pod de la web ($(date '+%F %T'))"
  run "$K get pods -l app=web -o wide"
  local pod; pod=$($K get pods -l app=web -o jsonpath='{.items[0].metadata.name}')
  local t0; t0=$(ahora)
  run "$K delete pod $pod --wait=false"
  run "$K get pods -l app=web -o wide"
  run "$K wait --for=condition=Available deploy/web --timeout=120s"
  run "$K rollout status deploy/web"
  echo "Tiempo hasta volver a tener 2 réplicas disponibles: $(( $(ahora) - t0 )) s"
  run "$K get pods -l app=web -o wide"
  run "$K get replicaset -l app=web"
  run "$K get events --field-selector involvedObject.kind=Pod --sort-by=.lastTimestamp | grep web- | tail -n 8"
  echo "Web: HTTP $(url web)"
}

# --- 2. Reparto de carga ------------------------------------------------------------
prueba2() {
  titulo "Prueba 2 · Reparto de carga en Envíos ($(date '+%F %T'))"
  run "$K get pods -l app=envios -o wide"
  printf '\n$ for i in $(seq 12); do curl -s -H "Host: envios.nortelog.localhost" http://localhost:%s | grep Hostname; done\n' "$PORT"
  for _ in $(seq 12); do
    curl -s -H "Host: envios.nortelog.localhost" "http://localhost:${PORT}" | grep Hostname
  done | tee /tmp/reparto.txt
  printf '\nPeticiones atendidas por cada Pod:\n'
  sort /tmp/reparto.txt | uniq -c
}

# --- 3. Escalado --------------------------------------------------------------------
prueba3() {
  titulo "Prueba 3 · Escalado de Envíos: 3 -> 5 -> 2 ($(date '+%F %T'))"
  run "$K get deploy envios"
  run "$K scale deploy/envios --replicas=5"
  run "$K rollout status deploy/envios --timeout=120s"
  run "$K get pods -l app=envios -o wide"
  run "$K scale deploy/envios --replicas=2"
  run "$K rollout status deploy/envios --timeout=120s"
  sleep 5
  run "$K get pods -l app=envios -o wide"
  echo "Vuelvo al estado declarado en Git (3 réplicas):"
  run "$K apply -k k8s"
  run "$K rollout status deploy/envios --timeout=120s"
  run "$K get deploy envios"
}

# --- 4. Actualización y vuelta atrás ------------------------------------------------
prueba4() {
  titulo "Prueba 4 · Actualización y vuelta atrás de Envíos ($(date '+%F %T'))"
  run "$K get deploy envios -o jsonpath='{.spec.template.spec.containers[0].image}{\"\\n\"}'"
  run "$K annotate deploy/envios kubernetes.io/change-cause='Versión inicial v1.10.3' --overwrite"
  run "$K set image deploy/envios whoami=traefik/whoami:v1.11.0"
  run "$K annotate deploy/envios kubernetes.io/change-cause='Actualización a v1.11.0' --overwrite"
  run "$K rollout status deploy/envios --timeout=180s"
  run "$K get pods -l app=envios -o custom-columns=POD:.metadata.name,IMAGEN:.spec.containers[0].image"
  run "$K rollout history deploy/envios"
  echo "Envíos durante la nueva versión: HTTP $(url envios)"
  run "$K rollout undo deploy/envios"
  run "$K rollout status deploy/envios --timeout=180s"
  run "$K get pods -l app=envios -o custom-columns=POD:.metadata.name,IMAGEN:.spec.containers[0].image"
  run "$K rollout history deploy/envios"
  echo "Envíos tras el undo: HTTP $(url envios)"
}

# --- 5. Caída de un nodo ------------------------------------------------------------
prueba5() {
  local nodo=k3d-mini-nortelog-agent-1 minutos=${MINUTOS_CAIDA:-7}
  titulo "Prueba 5 · Caída del nodo ${nodo} ($(date '+%F %T'))"
  run "$K get pods -o wide --sort-by=.spec.nodeName"
  echo "Pods en ${nodo} antes de pararlo:"
  $K get pods -o wide --field-selector spec.nodeName=${nodo} --no-headers | awk '{print "  - "$1}'
  local t0; t0=$(ahora)
  run "k3d node stop ${nodo}"
  printf '\nObservo cada 15 s durante %s minutos (t = segundos desde la parada):\n' "$minutos"
  printf '%-6s %-9s %-6s %-7s %-8s %-12s %s\n' "t(s)" "hora" "web" "envios" "adminer" "postgres" "estado del nodo"
  local fin=$(( t0 + minutos * 60 ))
  while [ "$(ahora)" -lt "$fin" ]; do
    local pg nodo_estado
    pg=$($K exec deploy/postgres -- sh -c 'pg_isready -q -U "$POSTGRES_USER"' >/dev/null 2>&1 && echo ok || echo "NO")
    nodo_estado=$(kubectl --context k3d-mini-nortelog get node ${nodo} --no-headers 2>/dev/null | awk '{print $2}')
    printf '%-6s %-9s %-6s %-7s %-8s %-12s %s\n' "$(( $(ahora) - t0 ))" "$(hora)" \
      "$(url web)" "$(url envios)" "$(url adminer)" "$pg" "$nodo_estado"
    sleep 15
  done
  run "kubectl --context k3d-mini-nortelog get nodes"
  run "$K get pods -o wide --sort-by=.spec.nodeName"
  run "$K get events --sort-by=.lastTimestamp | grep -Ei 'evict|taint|NodeNotReady|FailedScheduling|Scheduled' | tail -n 20"
  local t1; t1=$(ahora)
  run "k3d node start ${nodo}"
  run "kubectl --context k3d-mini-nortelog wait --for=condition=Ready node/${nodo} --timeout=180s"
  run "$K wait --for=condition=Available deploy --all --timeout=300s"
  echo "Recuperación completa tras arrancar el nodo: $(( $(ahora) - t1 )) s"
  run "$K get pods -o wide --sort-by=.spec.nodeName"
  echo "web=$(url web) envios=$(url envios) adminer=$(url adminer)"
}

# --- 6. Persistencia en tres niveles -----------------------------------------------
prueba6() {
  titulo "Prueba 6 · Persistencia de PostgreSQL ($(date '+%F %T'))"
  espera_postgres
  run "psql_q 'DROP TABLE IF EXISTS envios; CREATE TABLE envios (id serial PRIMARY KEY, destino text, estado text);'"
  run "psql_q \"INSERT INTO envios (destino, estado) VALUES ('Bilbao','en reparto'),('Oviedo','entregado'),('Santander','en almacén');\""
  run "psql_q 'SELECT * FROM envios;'"
  run "$K get pvc postgres-data"
  local pv nodo
  pv=$($K get pvc postgres-data -o jsonpath='{.spec.volumeName}')
  nodo=$($K get pod -l app=postgres -o jsonpath='{.items[0].spec.nodeName}')
  run "kubectl --context k3d-mini-nortelog get pv ${pv} -o jsonpath='{.spec.local.path}{\"\\n\"}{.spec.hostPath.path}{\"\\n\"}{.spec.nodeAffinity.required.nodeSelectorTerms[0].matchExpressions[0].values[0]}{\"\\n\"}'"
  echo "¿Dónde están realmente los datos? Dentro del contenedor Docker del nodo ${nodo}:"
  run "docker exec ${nodo} sh -c 'ls -d /var/lib/rancher/k3s/storage/*'"
  run "docker exec ${nodo} sh -c 'du -sh /var/lib/rancher/k3s/storage/*'"

  titulo "6a · Borro el Pod de PostgreSQL"
  run "$K delete pod -l app=postgres"
  espera_postgres
  run "$K get pods -l app=postgres -o wide"
  run "psql_q 'SELECT * FROM envios;'"

  titulo "6b · make stop y make start"
  run "make stop"
  run "docker ps -a --filter name=k3d-mini-nortelog --format 'table {{.Names}}\t{{.Status}}'"
  run "make start"
  run "$K wait --for=condition=Available deploy --all --timeout=300s"
  espera_postgres
  run "psql_q 'SELECT * FROM envios;'"

  titulo "6c · make destroy y make cluster secret deploy"
  run "make destroy"
  run "docker volume ls --filter name=k3d-mini-nortelog"
  run "make cluster secret deploy"
  espera_postgres
  run "$K get pvc postgres-data"
  run "psql_q 'SELECT * FROM envios;'" || echo "(esperado: la tabla ya no existe)"
}

# --- 7. Reconstrucción total --------------------------------------------------------
prueba7() {
  titulo "Prueba 7 · Reconstrucción total desde cero ($(date '+%F %T'))"
  run "make destroy"
  local t0; t0=$(ahora)
  run "make cluster secret deploy test"
  local total=$(( $(ahora) - t0 ))
  echo "Reconstrucción total (make cluster secret deploy test): ${total} s ($(( total / 60 )) min $(( total % 60 )) s)"
}

ejecuta() {
  local n=$1
  echo "Guardando la salida en ${EVID}/prueba-${n}.txt"
  { echo "# Evidencia de la prueba ${n} · $(date '+%F %T') · $(hostname)"; "prueba${n}"; } 2>&1 | tee "${EVID}/prueba-${n}.txt"
}

case "${1:-}" in
  [1-7]) ejecuta "$1" ;;
  todas) for n in 1 2 3 4 5 6 7; do ejecuta "$n"; done ;;
  *) echo "Uso: $0 <1-7|todas>"; exit 1 ;;
esac
