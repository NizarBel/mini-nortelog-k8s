# mini-nortelog-k8s

[![CI](https://github.com/NizarBel/mini-nortelog-k8s/actions/workflows/ci.yml/badge.svg)](https://github.com/NizarBel/mini-nortelog-k8s/actions/workflows/ci.yml)
[![Pruebas](https://github.com/NizarBel/mini-nortelog-k8s/actions/workflows/pruebas.yml/badge.svg)](https://github.com/NizarBel/mini-nortelog-k8s/actions/workflows/pruebas.yml)
![K3s](https://img.shields.io/badge/K3s-v1.31.5-ffc61c?logo=k3s)
![Licencia](https://img.shields.io/badge/licencia-MIT-blue)

## 1. Qué es

Una versión reducida de los servicios de **NorteLog**, una empresa de logística ficticia,
desplegada en un clúster local de Kubernetes creado con **k3d** en WSL2. Con Docker, k3d y
kubectl, se clona y se levanta en unos minutos con un solo comando de `make`.

> **In English:** A small, reproducible Kubernetes lab: a k3d (K3s) cluster defined as code,
> running nginx, a load-balanced "shipment tracking" service, PostgreSQL with persistent storage
> and Adminer behind Traefik Ingress. A GitHub Actions pipeline lints, scans for secrets and deploys
> everything to a fresh k3d cluster on every push.

| Servicio | URL (desde el navegador de Windows) | Qué es |
|---|---|---|
| Web corporativa | <http://web.nortelog.localhost:8080> | nginx, 2 réplicas, HTML desde un ConfigMap |
| Seguimiento de envíos | <http://envios.nortelog.localhost:8080> | `traefik/whoami`, 3 réplicas: muestra qué Pod responde |
| Adminer | <http://adminer.nortelog.localhost:8080> | Administración web de PostgreSQL |

## 2. Arquitectura

### Nivel exterior: Windows, WSL y los contenedores de k3d

```mermaid
flowchart LR
  subgraph WIN["Windows"]
    NAV["Navegador<br/>*.nortelog.localhost:8080"]
  end
  subgraph WSL["WSL2 · Ubuntu"]
    P["localhost:8080"]
    subgraph DOCKER["Docker · red k3d-mini-nortelog"]
      LB["k3d-mini-nortelog-serverlb<br/>loadbalancer (nginx) :80"]
      S0["server-0<br/>plano de control + cargas"]
      A0["agent-0"]
      A1["agent-1"]
    end
  end
  NAV -- "*.localhost resuelve a 127.0.0.1;<br/>WSL reenvía el puerto a Windows" --> P
  P -- "-p 8080:80@loadbalancer" --> LB
  LB --> S0 & A0 & A1
```

### Nivel interior: el clúster (namespace `mini-nortelog`)

```mermaid
flowchart TB
  T["Traefik (kube-system)<br/>Ingress nortelog · 3 hosts"]
  subgraph NS["namespace mini-nortelog"]
    direction TB
    SW["Service web :80"] --> DW["Deployment web<br/>2 Pods nginx:1.27.3-alpine"]
    CM[("ConfigMap web-html<br/>index.html")] -. volumen .-> DW
    SE["Service envios :80"] --> DE["Deployment envios<br/>3 Pods whoami:v1.10.3<br/>readiness + liveness"]
    SA["Service adminer :80"] --> DA["Deployment adminer<br/>1 Pod adminer:4.8.1"]
    DA -- "postgres:5432 (DNS)" --> SP["Service postgres :5432"]
    SP --> DP["Deployment postgres<br/>1 Pod postgres:16.6-alpine<br/>estrategia Recreate"]
    SEC[("Secret postgres-secret<br/>creado desde .env")] -. envFrom .-> DP
    PVC[("PVC postgres-data<br/>1 GiB · local-path")] -. volumen .-> DP
  end
  T -- web.nortelog.localhost --> SW
  T -- envios.nortelog.localhost --> SE
  T -- adminer.nortelog.localhost --> SA
```

## 3. Tecnologías

| Herramienta | Versión | Para qué se usa |
|---|---|---|
| **Docker** | Engine 24+ | Ejecuta los nodos de k3d como contenedores |
| **k3d** | v5.8.3 | Crea el clúster desde `k3d/cluster.yaml` (1 server, 2 agents, loadbalancer) |
| **K3s** | v1.31.5+k3s1 | Distribución ligera y certificada de Kubernetes que corre en cada nodo |
| **kubectl** | v1.31 | Cliente de Kubernetes; `kubectl apply -k` usa Kustomize integrado |
| **Kustomize** | integrado en kubectl | Agrupa los manifiestos en `k8s/kustomization.yaml` |
| **Traefik** | el que trae K3s | Controlador de Ingress: enruta cada host a su Service |
| **local-path-provisioner** | el que trae K3s | StorageClass `local-path`: crea el volumen del PVC en el nodo |
| **nginx** | 1.27.3-alpine | Web corporativa |
| **traefik/whoami** | v1.10.3 | Simula el seguimiento de envíos y muestra el reparto de carga |
| **PostgreSQL** | 16.6-alpine | Base de datos con datos persistentes |
| **Adminer** | 4.8.1 | Interfaz web para administrar PostgreSQL |
| **GNU Make** | 4.x | Ciclo de vida completo con un comando por acción |
| **GitHub Actions** | — | CI: validación y despliegue real en k3d |
| **yamllint, kubeconform, gitleaks** | 1.35 · 0.6.7 · 8.21 | Estilo YAML, validez de los manifiestos y ningún secreto en el historial |

## 4. Requisitos previos

| Requisito | Versión probada |
|---|---|
| Windows 10/11 con **WSL2 + Ubuntu** | Probado en WSL2 con Ubuntu y Docker Desktop 4.95 |
| Docker (Docker Desktop con integración WSL o Docker Engine dentro de WSL) | Engine 29.8 (24 o superior) |
| k3d | v5.8.3 |
| kubectl | v1.31.x |
| make, curl, git | los de Ubuntu |

**Memoria:** el clúster con todo desplegado usa unos **2-2,5 GiB**. Conviene darle a WSL al menos
**4 GiB** (mejor 6 GiB) en `%UserProfile%\.wslconfig`:

```ini
[wsl2]
memory=6GB
```

Instalación rápida de k3d y kubectl en Ubuntu:

```bash
curl -s https://raw.githubusercontent.com/k3d-io/k3d/main/install.sh | TAG=v5.8.3 bash
curl -LO https://dl.k8s.io/release/v1.31.5/bin/linux/amd64/kubectl
sudo install -m 0755 kubectl /usr/local/bin/kubectl
```

## 5. Cómo levantarlo

```bash
git clone https://github.com/NizarBel/mini-nortelog-k8s.git
cd mini-nortelog-k8s
nano .env          # rellena POSTGRES_USER, POSTGRES_PASSWORD y POSTGRES_DB
make cluster secret deploy test
```

Después abre en el navegador de Windows <http://web.nortelog.localhost:8080>,
<http://envios.nortelog.localhost:8080> y <http://adminer.nortelog.localhost:8080>
(en Adminer: sistema *PostgreSQL*, servidor `postgres` y el usuario, la contraseña y la base de datos de tu `.env`).

| Comando | Qué hace |
|---|---|
| `make cluster` | Crea el clúster desde `k3d/cluster.yaml` |
| `make secret` | Crea el Secret `postgres-secret` a partir de `.env` |
| `make deploy` | `kubectl apply -k k8s` y espera (`kubectl wait` + `rollout status`) |
| `make test` | Comprueba que Traefik y las 3 URLs responden |
| `make db-test` | Consulta PostgreSQL y comprueba que Adminer lo alcanza por DNS |
| `make images` | `docker pull` de las imágenes y `k3d image import` (sin depender de Docker Hub) |
| `make stop` / `make start` | Para y arranca el clúster sin borrarlo (libera memoria en WSL) |
| `make destroy` | Borra el clúster |
| `make status` / `make psql` | Estado del namespace / consola de PostgreSQL |

El paso a paso con comprobaciones y resolución de problemas está en el runbook
[RB-01 · Despliegue desde cero](runbooks/RB-01-despliegue-desde-cero.md).

## 6. Estructura del repositorio

```text
mini-nortelog-k8s/
├── README.md
├── LICENSE                     # MIT
├── CHANGELOG.md                # cambios de cada versión
├── .gitignore                  # kubeconfig
├── .env                        # variables de PostgreSQL, vacías: se rellenan en local
├── .yamllint
├── Makefile                    # ciclo de vida completo
├── k3d/
│   └── cluster.yaml            # definición del clúster (kind: Simple)
├── k8s/
│   ├── kustomization.yaml
│   ├── namespace.yaml
│   ├── web/                    # configmap, deployment, service
│   ├── envios/                 # deployment (con sondas), service
│   ├── postgres/               # deployment, service, pvc (el Secret NO)
│   ├── adminer/                # deployment, service
│   └── ingress.yaml            # 3 hosts en Traefik
├── scripts/
│   ├── smoke-test.sh           # usado por make test
│   ├── adminer-check.php       # usado por make db-test
│   └── pruebas.sh              # ejecuta las 7 pruebas y guarda las evidencias
├── docs/
│   ├── pruebas.md
│   ├── evidencias/             # salidas: wsl/ (mi portátil), ci/ (GitHub Actions) y capturas/
│   ├── memoria-mini-nortelog.docx
│   └── adr/
│       └── 001-k3d.md
├── runbooks/
│   └── RB-01-despliegue-desde-cero.md
└── .github/workflows/
    ├── ci.yml                  # validar + desplegar en cada push y PR
    └── pruebas.yml             # las 7 pruebas en un clúster limpio (manual)
```

## 7. Pruebas realizadas

Todas están documentadas, con comandos, salida y explicación, en **[docs/pruebas.md](docs/pruebas.md)**.
Se pueden repetir con `scripts/pruebas.sh <1-7|todas>` o desde **Actions → Pruebas → Run workflow**.

| # | Prueba | Resultado en mi portátil (WSL2) |
|---|---|---|
| 1 | Autorreparación: borrar un Pod de la web | El ReplicaSet crea otro Pod: 2/2 disponibles en 16 s |
| 2 | Reparto de carga en Envíos | 12 peticiones repartidas 4/4/4 entre 3 Pods en 3 nodos |
| 3 | Escalado 3 → 5 → 2 | 5 Pods disponibles en ~5 s; bajada a 2 inmediata |
| 4 | Actualización y `rollout undo` | v1.10.3 → v1.11.0 → v1.10.3 sin dejar de responder |
| 5 | Caída de `agent-1` | ~40 s con fallos puntuales; después todo responde y los Pods se recrean a los ~5 min |
| 6 | Persistencia en 3 niveles | Los datos sobreviven al borrado del Pod y a `stop/start`, **no** a `destroy` |
| 7 | Reconstrucción total | De cero a las 3 URLs en 4 min 4 s (37 s en GitHub Actions) |

Evidencias: salidas completas en [`docs/evidencias/wsl/`](docs/evidencias/wsl/) y capturas en
[`docs/evidencias/capturas/`](docs/evidencias/capturas/). La memoria del proyecto está en
[`docs/memoria-mini-nortelog.docx`](docs/memoria-mini-nortelog.docx).

![Web de NorteLog desde el navegador de Windows](docs/evidencias/capturas/06-navegador-web.png)

## 8. Limitaciones

Esto es un laboratorio, **no un entorno de producción**:

- **k3d:** todos los «nodos» son contenedores en una sola máquina; si cae WSL, cae todo. Solo hay
  un server, así que el plano de control no tiene alta disponibilidad. Ver el [ADR 001](docs/adr/001-k3d.md).
- **local-path:** el volumen vive en un directorio *dentro del contenedor del nodo*. No se replica,
  ata PostgreSQL a ese nodo y desaparece con `make destroy`. No hay copias de seguridad.
- **PostgreSQL con una réplica** y un Deployment, en lugar de un StatefulSet o un operador
  (CloudNativePG) con réplicas, failover y backups.
- **Secretos:** el Secret de Kubernetes solo está codificado en base64, no cifrado. En producción
  se usaría Sealed Secrets, External Secrets o Vault, y cifrado en etcd.
- **Sin TLS** en el Ingress, sin NetworkPolicies, sin RBAC por usuario y con un kubeconfig de administrador.
- **Sin observabilidad:** no hay métricas ni alertas (Prometheus/Grafana) ni logs centralizados.
- **Adminer** expuesto sin autenticación adicional, aceptable solo en local.

## 9. Lo que he aprendido

- Definir la infraestructura como código (`k3d/cluster.yaml`, manifiestos y Makefile) hace que el
  entorno sea idéntico en mi WSL y en GitHub Actions.
- Cómo encaja la red de extremo a extremo: navegador → WSL → loadbalancer de k3d → Traefik → Service → Pod.
- La diferencia entre lo que Kubernetes recupera solo (Pods, réplicas) y lo que depende del
  almacenamiento: un PVC `local-path` es tan persistente como el nodo donde vive.
- Que una CI que despliega de verdad detecta errores que un `kubectl apply --dry-run` no ve.

**Qué mejoraría:** PostgreSQL con StatefulSet o CloudNativePG y backups; Sealed Secrets; TLS con
cert-manager; Prometheus y Grafana; y despliegue con GitOps (Argo CD o Flux).

## 10. Autor y licencia

**Nizar Belhadi** · [@NizarBel](https://github.com/NizarBel) · Proyecto del ciclo de ASIR.

Publicado con licencia [MIT](LICENSE).

> **Proyecto formativo.** NorteLog es una empresa ficticia; este repositorio no representa los
> servicios ni los datos de ninguna empresa real.
