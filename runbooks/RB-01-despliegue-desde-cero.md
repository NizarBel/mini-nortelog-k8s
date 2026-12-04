# RB-01 · Despliegue de mini-nortelog desde cero

| Campo | Valor |
|---|---|
| **Objetivo** | Pasar de un equipo sin clúster a las 3 URLs de NorteLog funcionando |
| **Cuándo usarlo** | Primera instalación, equipo nuevo o reconstrucción tras `make destroy` |
| **Duración estimada** | 2-4 min (con las imágenes ya descargadas) · 5-8 min la primera vez |
| **Entorno** | Windows + WSL2 (Ubuntu) con Docker, k3d v5.8.3 y kubectl v1.31 |
| **Responsable** | Nizar Belhadi |

## 0. Comprobaciones previas

```bash
docker info --format '{{.ServerVersion}}'   # Docker responde
k3d version                                 # v5.8.3
kubectl version --client                    # v1.31.x
free -h                                     # al menos ~3 GiB libres
ss -ltn | grep ':8080 ' || echo "8080 libre"
```

**Correcto:** los tres comandos responden y el puerto 8080 está libre.
**Si falla:** arranca Docker Desktop (o `sudo service docker start`). Si el 8080 está ocupado, para el proceso o cambia el puerto en `k3d/cluster.yaml` y `PORT` en el `Makefile`.

## 1. Obtener el código y las credenciales

```bash
git clone https://github.com/NizarBel/mini-nortelog-k8s.git
cd mini-nortelog-k8s
nano .env        # rellena POSTGRES_USER, POSTGRES_PASSWORD y POSTGRES_DB
```

**Correcto:** las tres variables tienen valor. **No hagas `git add .env`** con la contraseña puesta: en el repositorio el `.env` se sube vacío.

## 2. Crear el clúster

```bash
make cluster
```

**Correcto:** 3 nodos `Ready` (`k3d-mini-nortelog-server-0`, `-agent-0` y `-agent-1`), y `kubectl config current-context` muestra `k3d-mini-nortelog`.
**Si falla:** `k3d cluster list`; si quedó a medias, `make destroy` y repite.

## 3. (Opcional) Precargar las imágenes

```bash
make images
```

Descarga las imágenes de `k8s/` y las importa en los nodos con `k3d image import`. Sirve cuando Docker Hub va lento o limita las descargas.

## 4. Crear el Secret de PostgreSQL

```bash
make secret
kubectl -n mini-nortelog get secret postgres-secret
```

**Correcto:** `postgres-secret` con 3 claves (`DATA 3`). El Secret nunca se guarda en Git.

## 5. Desplegar

```bash
make deploy
```

**Correcto:** termina con `deployment "…" successfully rolled out` para `adminer`, `envios`, `postgres` y `web`, y la lista de Pods en `Running`.

| Síntoma | Causa probable | Solución |
|---|---|---|
| `postgres` en `CreateContainerConfigError` | Falta el Secret | `make secret` y `kubectl -n mini-nortelog rollout restart deploy/postgres` |
| `ImagePullBackOff` | Sin acceso a Docker Hub o límite de descargas | `make images` y repite `make deploy` |
| PVC `Pending` | Normal hasta que se crea el Pod (`WaitForFirstConsumer`) | Esperar; si no avanza, `kubectl -n kube-system logs deploy/local-path-provisioner` |
| Timeout en `wait` | Nodo lento o sin memoria | `make status`, `kubectl -n mini-nortelog describe pod <pod>` |

## 6. Verificar

```bash
make test       # Traefik + las 3 URLs -> HTTP 200
make db-test    # SELECT version() y Adminer -> postgres:5432
```

En el navegador de Windows:

- <http://web.nortelog.localhost:8080>
- <http://envios.nortelog.localhost:8080>
- <http://adminer.nortelog.localhost:8080> (sistema PostgreSQL, servidor `postgres` y los datos de `.env`)

**Si `make test` va bien pero el navegador no carga:** prueba `http://localhost:8080` (debe dar 404 de Traefik). Si no responde, reinicia WSL (`wsl --shutdown` en PowerShell) y vuelve a `make start`.

## 7. Operación diaria

| Acción | Comando |
|---|---|
| Liberar memoria sin perder nada | `make stop` |
| Volver a trabajar | `make start` y luego `make test` |
| Ver el estado | `make status` |
| Borrar todo (**se pierden los datos de PostgreSQL**) | `make destroy` |

## 8. Vuelta atrás

`make destroy` deja el equipo como estaba: borra los contenedores de los nodos, la red y el contexto `k3d-mini-nortelog` del kubeconfig.

## Historial

| Fecha | Cambio |
|---|---|
| 2026-12-04 | Primera versión |
