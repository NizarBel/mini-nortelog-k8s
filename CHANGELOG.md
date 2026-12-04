# Changelog

Formato basado en [Keep a Changelog](https://keepachangelog.com/es-ES/1.1.0/) y en
[versionado semántico](https://semver.org/lang/es/).

## [1.0.0] · 2026-12-04 · Proyecto terminado

### Añadido
- README completo: arquitectura en dos niveles, tecnologías, requisitos, limitaciones y aprendizajes. (#7)
- Runbook `RB-01-despliegue-desde-cero.md`.
- `docs/pruebas.md` con las 7 pruebas, sus comandos, la salida y la explicación de cada una; evidencias en `docs/evidencias/`.
- `scripts/pruebas.sh` y el workflow `Pruebas`, que repite las 7 pruebas en un clúster limpio.
- Memoria del proyecto en Word (`docs/memoria-mini-nortelog.docx`), con las capturas de mi portátil.
- Evidencias de las 7 pruebas ejecutadas en WSL2 (`docs/evidencias/wsl/`) y capturas (`docs/evidencias/capturas/`). (#22)

### Cambiado
- El fichero `.env` se sube vacío, solo con los nombres de las variables; `make secret` avisa si falta algún valor y la CI rellena los suyos.
- La memoria sigue el formato de la plantilla de UAX.
- `make deploy` espera hasta 300 s: en WSL, la descarga de imágenes de un clúster nuevo superaba los 180 s.

## [0.4.0] · 2026-12-04 · Adminer e Ingress completo

### Añadido
- Adminer `4.8.1` conectado a PostgreSQL por el nombre del Service (`postgres`). (#6, #13)
- Ingress de Traefik con los 3 hosts: `web`, `envios` y `adminer.nortelog.localhost`.
- `make images`: descarga las imágenes de `k8s/` y las importa con `k3d image import`.
- `make db-test` comprueba que Adminer alcanza `postgres:5432` por DNS; la CI lo ejecuta.

## [0.3.0] · 2026-12-04 · Base de datos

### Añadido
- PostgreSQL `16.6-alpine` con PVC de 1 GiB (`local-path`), estrategia `Recreate`, sondas `pg_isready` y credenciales desde el Secret `postgres-secret`, creado con `make secret` a partir de `.env`. (#5, #12)
- `make db-test` y `make psql`.

### Corregido
- Nombre completo del autor en la web.

## [0.2.0] · 2026-12-04 · Seguimiento de envíos

### Añadido
- `traefik/whoami:v1.10.3` con 3 réplicas, `readinessProbe` y `livenessProbe` HTTP y RollingUpdate sin pérdida de disponibilidad. (#4, #11)
- Host `envios.nortelog.localhost` en el Ingress.

## [0.1.0] · 2026-12-04 · Clúster y web

### Añadido
- Clúster k3d como código (`k3d/cluster.yaml`): 1 server, 2 agents, K3s `v1.31.5-k3s1` y puerto 8080 → loadbalancer. (#1, #8)
- Pipeline de CI: `yamllint`, `kubeconform` y `gitleaks`, y despliegue real en k3d con comprobación por curl. (#2, #9)
- Web corporativa: nginx `1.27.3-alpine` con 2 réplicas y `index.html` desde un ConfigMap, en `web.nortelog.localhost`. (#3, #10)
- Makefile (`cluster`, `secret`, `deploy`, `test`, `stop`, `start`, `destroy`) y ADR 001.

[1.0.0]: https://github.com/NizarBel/mini-nortelog-k8s/compare/v0.4.0...v1.0.0
[0.4.0]: https://github.com/NizarBel/mini-nortelog-k8s/compare/v0.3.0...v0.4.0
[0.3.0]: https://github.com/NizarBel/mini-nortelog-k8s/compare/v0.2.0...v0.3.0
[0.2.0]: https://github.com/NizarBel/mini-nortelog-k8s/compare/v0.1.0...v0.2.0
[0.1.0]: https://github.com/NizarBel/mini-nortelog-k8s/releases/tag/v0.1.0
