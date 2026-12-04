# Pruebas de mini-nortelog

Cada prueba incluye los comandos, la salida relevante y la explicación del resultado.

**De dónde salen las evidencias.** Las pruebas se ejecutan con `scripts/pruebas.sh <1-7|todas>`, que muestra cada
comando como en una terminal y guarda la salida completa. Las he ejecutado en dos entornos con el mismo clúster
(mismo `k3d/cluster.yaml`, K3s v1.31.5, 1 server y 2 agents):

| Entorno | Salida completa | Capturas |
|---|---|---|
| **Mi portátil** (Windows + WSL2 Ubuntu, Docker Desktop 4.95), 2026-12-04 | [`docs/evidencias/wsl/`](evidencias/wsl/) | [`docs/evidencias/capturas/`](evidencias/capturas/) |
| GitHub Actions (clúster k3d limpio, `ubuntu-24.04`), 2026-12-04 | [`docs/evidencias/ci/`](evidencias/ci/) | — |

Los comportamientos coinciden; cambian los tiempos (sobre todo la descarga de imágenes) y en qué nodo cae cada Pod.
Las salidas de cada apartado de abajo son las de GitHub Actions; las de mi portátil están completas en
`docs/evidencias/wsl/` y resumidas en la tabla y en [Resultados en mi portátil](#resultados-en-mi-portátil-wsl2).
`$K` significa `kubectl --context k3d-mini-nortelog -n mini-nortelog`.

| # | Prueba | Mi portátil (WSL2) | GitHub Actions |
|---|---|---|---|
| 1 | Autorreparación | ✅ 2/2 réplicas en **16 s** (el nodo descargó nginx: 12,6 s) | ✅ 2/2 en 3 s |
| 2 | Reparto de carga | ✅ **4/4/4** entre 3 Pods en 3 nodos | ✅ 4/4/4 |
| 3 | Escalado 3 → 5 → 2 | ✅ 5 Pods en ~5 s; bajada a 2 inmediata | ✅ igual |
| 4 | Actualización y vuelta atrás | ✅ sin cortes (HTTP 200) en los dos sentidos | ✅ igual |
| 5 | Caída de `agent-1` | ✅ ~40 s con fallos puntuales; después todo responde (Adminer y PostgreSQL estaban en otro nodo) | ✅ Adminer (1 réplica, en el nodo caído) sin servicio ~5 min 30 s |
| 6 | Persistencia | ✅ Pod borrado y `stop/start`; ❌ `destroy` (esperado) | ✅ / ❌ igual |
| 7 | Reconstrucción total | ✅ **4 min 4 s** | ✅ 37 s |

---

## 1. Autorreparación

**Objetivo:** comprobar que, si se borra un Pod de la web, el Deployment crea otro sin intervención.

```console
$ $K get pods -l app=web -o wide
NAME                  READY   STATUS    AGE   IP          NODE
web-6fcb585bc-j27pz   1/1     Running   22s   10.42.2.5   k3d-mini-nortelog-agent-0
web-6fcb585bc-mj7sk   1/1     Running   22s   10.42.1.5   k3d-mini-nortelog-agent-1

$ $K delete pod web-6fcb585bc-j27pz --wait=false
pod "web-6fcb585bc-j27pz" deleted

$ $K get pods -l app=web -o wide
NAME                  READY   STATUS              AGE   NODE
web-6fcb585bc-j27pz   1/1     Terminating         22s   k3d-mini-nortelog-agent-0
web-6fcb585bc-m7pb6   0/1     ContainerCreating   0s    k3d-mini-nortelog-agent-0
web-6fcb585bc-mj7sk   1/1     Running             22s   k3d-mini-nortelog-agent-1

$ $K rollout status deploy/web
deployment "web" successfully rolled out
Tiempo hasta volver a tener 2 réplicas disponibles: 3 s

$ $K get replicaset -l app=web
NAME            DESIRED   CURRENT   READY   AGE
web-6fcb585bc   2         2         2       25s
```

**Explicación.** El Deployment no gestiona los Pods directamente: mantiene un ReplicaSet con `DESIRED 2`. Al borrar
un Pod, el controlador del ReplicaSet ve que hay 1 de 2 y crea otro (`web-…-m7pb6`) en **0 s**. El Pod nuevo pasa a
Ready en **3 s**, porque la imagen ya estaba en el nodo (`already present on machine`). Mientras tanto, la web sigue
respondiendo (HTTP 200) con la otra réplica. Los eventos muestran un `Readiness probe failed` durante el primer
segundo: es la sonda de disponibilidad haciendo su trabajo, porque el Pod no recibe tráfico hasta que nginx escucha.

---

## 2. Reparto de carga

**Objetivo:** ver que varias peticiones a Envíos las atienden Pods distintos.

```console
$ $K get pods -l app=envios -o wide
NAME                      READY   STATUS    IP          NODE
envios-56d965bb45-7ddn9   1/1     Running   10.42.1.4   k3d-mini-nortelog-agent-1
envios-56d965bb45-lckp5   1/1     Running   10.42.2.6   k3d-mini-nortelog-agent-0
envios-56d965bb45-rt79n   1/1     Running   10.42.0.8   k3d-mini-nortelog-server-0

$ for i in $(seq 12); do curl -s -H "Host: envios.nortelog.localhost" http://localhost:8080 | grep Hostname; done
Hostname: envios-56d965bb45-7ddn9
Hostname: envios-56d965bb45-rt79n
Hostname: envios-56d965bb45-lckp5
Hostname: envios-56d965bb45-7ddn9
...                                    (12 respuestas en total)

Peticiones atendidas por cada Pod:
      4 Hostname: envios-56d965bb45-7ddn9
      4 Hostname: envios-56d965bb45-lckp5
      4 Hostname: envios-56d965bb45-rt79n
```

**Explicación.** Las 12 peticiones se reparten exactamente 4/4/4 y en orden cíclico. Traefik no envía el tráfico a la
IP del Service, sino directamente a los Pods que el Service tiene como endpoints, con **round robin**. Los 3 Pods
están, además, en 3 nodos distintos, así que la carga también se reparte entre nodos. Desde el navegador se ve lo
mismo recargando <http://envios.nortelog.localhost:8080>: el `Hostname` cambia en cada recarga.

---

## 3. Escalado

**Objetivo:** pasar Envíos de 3 a 5 réplicas y bajar a 2.

```console
$ $K scale deploy/envios --replicas=5
deployment.apps/envios scaled
$ $K rollout status deploy/envios
Waiting for deployment "envios" rollout to finish: 3 of 5 updated replicas are available...
Waiting for deployment "envios" rollout to finish: 4 of 5 updated replicas are available...
deployment "envios" successfully rolled out
$ $K get pods -l app=envios -o wide
NAME                      READY   STATUS    AGE   NODE
envios-56d965bb45-7ddn9   1/1     Running   31s   k3d-mini-nortelog-agent-1
envios-56d965bb45-djh5k   1/1     Running   5s    k3d-mini-nortelog-agent-0
envios-56d965bb45-lckp5   1/1     Running   31s   k3d-mini-nortelog-agent-0
envios-56d965bb45-lvj8x   1/1     Running   5s    k3d-mini-nortelog-agent-1
envios-56d965bb45-rt79n   1/1     Running   31s   k3d-mini-nortelog-server-0

$ $K scale deploy/envios --replicas=2
$ $K get pods -l app=envios -o wide
NAME                      READY   STATUS    AGE   NODE
envios-56d965bb45-lckp5   1/1     Running   36s   k3d-mini-nortelog-agent-0
envios-56d965bb45-rt79n   1/1     Running   36s   k3d-mini-nortelog-server-0

$ $K apply -k k8s          # vuelvo al estado declarado en Git
deployment.apps/envios configured
$ $K get deploy envios
NAME     READY   UP-TO-DATE   AVAILABLE
envios   3/3     3            3
```

**Explicación.** `kubectl scale` solo cambia `spec.replicas`; el ReplicaSet crea o borra Pods hasta cuadrar la cifra.
Los 2 Pods nuevos estaban disponibles en unos **5 s**, porque solo tienen que esperar a la `readinessProbe`. Al bajar a
2, Kubernetes elimina primero los Pods más nuevos, y el scheduler procura dejar los que quedan en nodos distintos.
Al final, `kubectl apply -k` devuelve el Deployment a las 3 réplicas declaradas en Git. Escalar a mano es un cambio
imperativo que el siguiente despliegue deshace.

---

## 4. Actualización y vuelta atrás

**Objetivo:** cambiar la versión de Envíos, seguir el despliegue y volver atrás.

```console
$ $K set image deploy/envios whoami=traefik/whoami:v1.11.0
deployment.apps/envios image updated
$ $K rollout status deploy/envios
Waiting for deployment "envios" rollout to finish: 1 out of 3 new replicas have been updated...
Waiting for deployment "envios" rollout to finish: 2 out of 3 new replicas have been updated...
Waiting for deployment "envios" rollout to finish: 1 old replicas are pending termination...
deployment "envios" successfully rolled out
$ $K rollout history deploy/envios
REVISION  CHANGE-CAUSE
1         Versión inicial v1.10.3
2         Actualización a v1.11.0
Envíos durante la nueva versión: HTTP 200

$ $K rollout undo deploy/envios
deployment.apps/envios rolled back
$ $K rollout status deploy/envios
deployment "envios" successfully rolled out
$ $K get pods -l app=envios -o custom-columns=POD:.metadata.name,IMAGEN:.spec.containers[0].image
POD                       IMAGEN
envios-56d965bb45-2kpbc   traefik/whoami:v1.10.3
envios-56d965bb45-cwbmr   traefik/whoami:v1.10.3
envios-56d965bb45-tt5tw   traefik/whoami:v1.10.3
envios-5b5d84dd75-rcvxn   traefik/whoami:v1.11.0     <- terminando
$ $K rollout history deploy/envios
REVISION  CHANGE-CAUSE
2         Actualización a v1.11.0
3         Versión inicial v1.10.3
```

**Explicación.** Cambiar la imagen crea un ReplicaSet nuevo (`…-5b5d84dd75`). La estrategia `RollingUpdate` con
`maxSurge: 1` y `maxUnavailable: 0` sustituye los Pods de uno en uno: primero arranca uno nuevo y, cuando la
`readinessProbe` lo da por listo, borra uno viejo. Así nunca hay menos de 3 réplicas disponibles y el servicio responde
con HTTP 200 durante todo el proceso. `rollout undo` repite lo mismo hacia el ReplicaSet anterior, que Kubernetes
conserva (`revisionHistoryLimit: 5`). La revisión 1 pasa a ser la 3, y por eso desaparece del historial. El último Pod
v1.11.0 que se ve está terminando.

> En el repositorio la versión sigue fijada en `v1.10.3`. Una actualización real se haría cambiando el YAML en una PR,
> no con `kubectl set image`.

---

## 5. Caída de un nodo

**Objetivo:** parar `k3d-mini-nortelog-agent-1` y observar qué sigue respondiendo, qué se recupera solo y cuánto tarda.

Antes de pararlo, en `agent-1` estaban **adminer** (su única réplica), **web** (1 de 2) y **envios** (1 de 3).
PostgreSQL estaba en `agent-0`.

```console
$ k3d node stop k3d-mini-nortelog-agent-1
t(s)   hora      web    envios  adminer  postgres  estado del nodo
0      08:31:26  200    200     000      ok        Ready
20     08:31:46  000    000     000      ok        Ready
45     08:32:11  200    200     404      ok        NotReady
...    (igual cada 15 s)
335    08:37:01  200    200     404      ok        NotReady
353    08:37:19  200    200     200      ok        NotReady
417    08:38:23  200    200     200      ok        NotReady

$ $K get events | grep -E 'NodeNotReady|TaintManagerEviction'
Warning   NodeNotReady           pod/adminer-89689d47-97dzb    Node is not ready
Normal    TaintManagerEviction   pod/adminer-89689d47-97dzb    Marking for deletion Pod …
$ $K get pods -o wide        # a los 7 minutos
adminer-89689d47-xrmmk    1/1  Running      89s   k3d-mini-nortelog-agent-0
web-6fcb585bc-zrxpk       1/1  Running      89s   k3d-mini-nortelog-server-0
envios-56d965bb45-xnwcg   1/1  Running      89s   k3d-mini-nortelog-agent-0
adminer-89689d47-97dzb    1/1  Terminating  8m    k3d-mini-nortelog-agent-1
web-6fcb585bc-mj7sk       1/1  Terminating  8m    k3d-mini-nortelog-agent-1
envios-56d965bb45-cwbmr   1/1  Terminating  8m    k3d-mini-nortelog-agent-1

$ k3d node start k3d-mini-nortelog-agent-1
$ kubectl wait --for=condition=Ready node/k3d-mini-nortelog-agent-1
node/k3d-mini-nortelog-agent-1 condition met
web=200 envios=200 adminer=200
```

**Qué pasa, fase a fase:**

| Momento | Qué ocurre | Efecto |
|---|---|---|
| 0-40 s | El nodo está parado, pero el plano de control aún lo cree `Ready` (espera ~40 s sin noticias del kubelet) | Algunas peticiones fallan (`000`): el loadbalancer de k3d y Traefik todavía envían tráfico a los Pods y al proxy de `agent-1` |
| ~40 s | El nodo pasa a `NotReady`; sus Pods dejan de estar Ready y salen de los endpoints de los Services | **Web y envíos vuelven a responder** con las réplicas de otros nodos. **Adminer da 404**: su Service se queda sin endpoints y Traefik retira la ruta |
| ~5 min | Se cumplen los 300 s de tolerancia por defecto (`node.kubernetes.io/unreachable:NoExecute`) y el TaintManager desaloja los Pods | El ReplicaSet crea Pods nuevos en `agent-0` y `server-0` |
| ~5 min 50 s | El nuevo Pod de Adminer está Ready | **Adminer vuelve (HTTP 200)**. Caída total de Adminer: ~5 min 30 s |
| Al arrancar el nodo | El kubelet vuelve, termina los Pods viejos (`Terminating`) y el nodo queda `Ready` | Sin impacto: los Pods nuevos ya atienden el tráfico |

**Conclusiones.**
- Lo que tiene **varias réplicas repartidas en varios nodos** (web y envíos) sobrevive a la caída con solo unos
  segundos de errores.
- Lo que tiene **una réplica** (Adminer) cae unos 5-6 minutos. Ese tiempo sale de los ~40 s de detección más los
  300 s de tolerancia antes del desalojo. Se puede acortar con `tolerationSeconds`, pero lo correcto es tener réplicas.
- **PostgreSQL** no se vio afectado porque estaba en `agent-0`. Si hubiera estado en `agent-1`, **no se habría
  recuperado solo**: el volumen `local-path` tiene `nodeAffinity` a su nodo (ver prueba 6), así que el Pod nuevo se
  quedaría en `Pending` hasta que el nodo volviera. Es la limitación más importante del almacenamiento local.
- Los Pods viejos se quedan en `Terminating` mientras el nodo está caído, porque nadie puede confirmar que se han parado.

---

## 6. Persistencia en tres niveles

**Preparación:** tabla `envios` con 3 filas.

```console
$ psql -c "CREATE TABLE envios (id serial PRIMARY KEY, destino text, estado text);"
$ psql -c "INSERT INTO envios (destino, estado) VALUES ('Bilbao','en reparto'),('Oviedo','entregado'),('Santander','en almacén');"
INSERT 0 3
$ psql -c "SELECT * FROM envios;"
 id |  destino  |   estado
----+-----------+------------
  1 | Bilbao    | en reparto
  2 | Oviedo    | entregado
  3 | Santander | en almacén
(3 rows)
```

(`psql` se ejecuta dentro del Pod con `$K exec deploy/postgres -- psql -U "$POSTGRES_USER" -d "$POSTGRES_DB"`, o con `make psql`.)

**¿Dónde están realmente los datos?**

```console
$ $K get pvc postgres-data
NAME            STATUS   VOLUME                                     CAPACITY   STORAGECLASS
postgres-data   Bound    pvc-4b880e2c-8510-4e63-b920-ff611259f249   1Gi        local-path
$ kubectl get pv pvc-4b880e2c-… -o jsonpath='{.spec.hostPath.path} {.spec.nodeAffinity…values[0]}'
/var/lib/rancher/k3s/storage/pvc-4b880e2c-…_mini-nortelog_postgres-data
k3d-mini-nortelog-agent-0
$ docker exec k3d-mini-nortelog-agent-0 du -sh /var/lib/rancher/k3s/storage/*
47M   /var/lib/rancher/k3s/storage/pvc-4b880e2c-…_mini-nortelog_postgres-data
```

`local-path` no crea un disco: crea un **directorio en el nodo** donde se programó el Pod
(`/var/lib/rancher/k3s/storage/…`) y ata el PV a ese nodo con `nodeAffinity`. En k3d cada nodo es un **contenedor de
Docker**, así que ese directorio vive en el sistema de ficheros del contenedor `k3d-mini-nortelog-agent-0`, no en tu WSL
ni en un volumen de Docker (`docker volume ls` no muestra nada).

### 6a. Borrar el Pod de PostgreSQL: ✅ los datos sobreviven

```console
$ $K delete pod -l app=postgres
pod "postgres-59544cfdff-nlqlr" deleted
$ $K get pods -l app=postgres -o wide
postgres-59544cfdff-mbqtd   1/1   Running   6s   k3d-mini-nortelog-agent-0
$ psql -c "SELECT * FROM envios;"
(3 rows)                          -> Bilbao, Oviedo, Santander
```

El Pod es efímero, pero el PVC y el PV no. El Pod nuevo monta el mismo PVC y se programa en el mismo nodo
(`agent-0`), obligado por la `nodeAffinity` del PV. Encuentra el directorio `pgdata` intacto.

### 6b. `make stop` y `make start`: ✅ los datos sobreviven

```console
$ make stop
$ docker ps -a --filter name=k3d-mini-nortelog
k3d-mini-nortelog-serverlb   Exited (137)
k3d-mini-nortelog-agent-1    Exited (143)
k3d-mini-nortelog-agent-0    Exited (143)
k3d-mini-nortelog-server-0   Exited (143)
$ make start
$ psql -c "SELECT * FROM envios;"
(3 rows)                          -> Bilbao, Oviedo, Santander
```

`k3d cluster stop` **para** los contenedores (`Exited`), pero no los borra. Un contenedor parado conserva su sistema de
ficheros, incluido `/var/lib/rancher/k3s/storage`. Al arrancarlos, K3s recupera su estado (también la base de datos del
propio clúster, en el server) y PostgreSQL vuelve a leer los mismos ficheros.

### 6c. `make destroy` y `make cluster secret deploy`: ❌ los datos se pierden

```console
$ make destroy
k3d cluster delete mini-nortelog
$ docker volume ls --filter name=k3d-mini-nortelog
DRIVER    VOLUME NAME                       (ninguno)
$ make cluster secret deploy
$ $K get pvc postgres-data
postgres-data   Bound   pvc-d6670871-1bb7-4049-8c08-8b77a11ca05e   1Gi   local-path    <- PV nuevo
$ psql -c "SELECT * FROM envios;"
ERROR:  relation "envios" does not exist
```

`k3d cluster delete` **borra** los contenedores de los nodos, y con ellos sus sistemas de ficheros: el directorio de
`local-path` desaparece. El clúster nuevo crea un PVC nuevo con otro PV (`pvc-d667…` en vez de `pvc-4b88…`) y
PostgreSQL arranca con una base de datos vacía.

> Después de `make destroy` hay que volver a ejecutar `make secret`, porque el Secret también vivía en el clúster borrado.
> Sin él, PostgreSQL se queda en `CreateContainerConfigError`. Por eso el comando correcto es
> `make cluster secret deploy`.

**Resumen y cómo se haría bien:**

| Acción | ¿Qué se borra? | ¿Sobreviven los datos? |
|---|---|---|
| Borrar el Pod | Solo el Pod | ✅ Sí |
| `make stop` / `make start` | Nada (los contenedores se paran) | ✅ Sí |
| `make destroy` | Los contenedores de los nodos con su disco | ❌ No |

Para que los datos sobrevivan a `destroy` habría que sacarlos de los contenedores: montar un directorio de WSL en los
nodos (`volumes:` en `k3d/cluster.yaml`, por ejemplo `/var/lib/rancher/k3s/storage`), usar almacenamiento externo
(NFS, Longhorn) o, como en producción, hacer **copias de seguridad** (`pg_dump` o un operador como CloudNativePG).

---

## 7. Reconstrucción total

**Objetivo:** desde un clúster borrado hasta las 3 URLs funcionando, midiendo el tiempo.

```console
$ make destroy
$ time make cluster secret deploy test
...
Comprobando el entorno en el puerto 8080:
  OK     Traefik (http://localhost:8080)               HTTP 404
  OK     http://web.nortelog.localhost:8080            HTTP 200
  OK     http://envios.nortelog.localhost:8080         HTTP 200
  OK     http://adminer.nortelog.localhost:8080        HTTP 200
Todo responde correctamente.
Reconstrucción total (make cluster secret deploy test): 37 s
```

**Explicación.** Con un solo comando se pasa de nada a todo funcionando en **37 s** en el ejecutor de GitHub Actions:
unos 15 s para crear los 3 nodos y el resto para descargar las imágenes y que pasen las sondas. En WSL el tiempo
depende de la conexión, porque cada clúster nuevo descarga de nuevo las imágenes en los nodos; con `make images` se
precargan desde la caché de Docker. Que la reconstrucción sea tan rápida y repetible es lo que da el enfoque
«todo como código»: clúster, manifiestos y Makefile en Git.

---

## Resultados en mi portátil (WSL2)

Salidas completas en [`docs/evidencias/wsl/`](evidencias/wsl/) y capturas en [`docs/evidencias/capturas/`](evidencias/capturas/).

- **Prueba 1.** El Pod nuevo se programó en `agent-0`, que no tenía la imagen de nginx: los eventos muestran
  `Successfully pulled image "nginx:1.27.3-alpine" in 12.614s`, por eso tardó 16 s en vez de 3 s.
- **Prueba 2.** Las 12 peticiones, en orden cíclico, 4 a cada Pod (`agent-0`, `server-0` y `agent-1`). En el navegador
  se ve lo mismo ([captura 9](evidencias/capturas/09-envios-pod-1.png) y [captura 10](evidencias/capturas/10-envios-pod-2.png)):
  cambia el Pod y también la red de la IP (`10.42.2.x` frente a `10.42.0.x`), porque cada nodo tiene su propio rango.
- **Prueba 5.** En `agent-1` solo había una réplica de la web y otra de envíos:

  ```text
  t(s)   hora      web    envios  adminer  postgres  estado del nodo
  2      11:03:47  200    200     200      ok        Ready
  20     11:04:05  000    000     200      ok        Ready
  41     11:04:26  000    200     200      ok        Ready
  59     11:04:44  200    200     200      ok        NotReady
  ...    (todo 200 cada 15 s hasta el final)
  ```

  A los ~5 min 36 s llegaron los `TaintManagerEviction` y se recrearon los Pods en otros nodos. Al arrancar el nodo,
  todo quedó disponible en 7 s.
- **Prueba 6.** El volumen estaba en `agent-1` (47 MB). Al borrar el Pod, el nuevo volvió a `agent-1` (por la
  `nodeAffinity` del PV) y los datos seguían; también tras `stop/start`. Tras `destroy` el clúster nuevo creó otro PV
  (`pvc-aa1b52d0-…` en lugar de `pvc-d0526d67-…`) y `SELECT * FROM envios` dio `relation "envios" does not exist`.
- **Prueba 7.** 4 min 4 s, casi todo descargando imágenes. En las pruebas 6 y 7, `kubectl wait` llegó a su límite de
  180 s (`timed out waiting for the condition on deployments/postgres`) aunque todo terminó arrancando; por eso
  `make deploy` espera ahora hasta 300 s. Con `make cluster images secret deploy` las imágenes se importan desde la
  caché de Docker y no hay que descargarlas en cada clúster nuevo.

**Problema encontrado:** la primera vez el clúster ya existía y cambié la contraseña en `.env`. El Secret se actualizó,
pero PostgreSQL seguía con la antigua: la imagen solo aplica `POSTGRES_PASSWORD` al **inicializar** el volumen. Se
resolvió con `make destroy` y `make cluster secret deploy test` (volumen nuevo).

## Cómo repetir las pruebas

```bash
nano .env      # rellenar POSTGRES_USER, POSTGRES_PASSWORD y POSTGRES_DB
make cluster secret deploy test
scripts/pruebas.sh todas            # o una sola: scripts/pruebas.sh 5
```

O en GitHub: **Actions → Pruebas → Run workflow**. Las salidas quedan como artefacto `evidencias-pruebas`.
