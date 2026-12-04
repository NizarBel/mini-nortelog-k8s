#!/usr/bin/env bash
# Comprueba que el loadbalancer de k3d (Traefik) y cada host del Ingress responden.
# Uso: scripts/smoke-test.sh <puerto> [host ...]
# Equivale a: curl -H "Host: web.nortelog.localhost" http://localhost:8080
set -uo pipefail

PORT="${1:?Uso: $0 <puerto> [host ...]}"
shift
INTENTOS="${INTENTOS:-40}"   # 40 intentos x 3 s = 2 minutos como máximo por URL
ESPERA=3

# espera_codigo <descripción> <códigos aceptados> [args de curl...]
espera_codigo() {
  local desc="$1" aceptados="$2" code=""
  shift 2
  for ((i = 1; i <= INTENTOS; i++)); do
    code=$(curl -s -o /dev/null -w '%{http_code}' --max-time 5 "$@" "http://localhost:${PORT}/")
    if [[ " ${aceptados} " == *" ${code} "* ]]; then
      printf '  OK     %-45s HTTP %s\n' "$desc" "$code"
      return 0
    fi
    sleep "$ESPERA"
  done
  printf '  FALLO  %-45s HTTP %s (tras %s intentos)\n' "$desc" "$code" "$INTENTOS"
  return 1
}

fallos=0
echo "Comprobando el entorno en el puerto ${PORT}:"
# Sin cabecera Host, Traefik responde 404: prueba que la ruta WSL -> k3d -> Traefik funciona.
espera_codigo "Traefik (http://localhost:${PORT})" "404 200" || fallos=$((fallos + 1))

for host in "$@"; do
  espera_codigo "http://${host}:${PORT}" "200" -H "Host: ${host}" || fallos=$((fallos + 1))
done

if ((fallos > 0)); then
  echo "${fallos} comprobación(es) fallida(s)."
  exit 1
fi
echo "Todo responde correctamente."
