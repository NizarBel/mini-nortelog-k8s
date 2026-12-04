# mini-nortelog-k8s: ciclo de vida completo del entorno.
# Arranque rápido:  cp .env.example .env && make cluster secret deploy test

CLUSTER   := mini-nortelog
NAMESPACE := mini-nortelog
CONTEXT   := k3d-$(CLUSTER)
KUBECTL   := kubectl --context $(CONTEXT)
PORT      := 8080
TIMEOUT   := 180s
# Hosts publicados en el Ingress (se comprueban con "make test")
HOSTS     := web.nortelog.localhost envios.nortelog.localhost adminer.nortelog.localhost
# Imágenes que usan los manifiestos (una sola fuente de verdad: k8s/)
IMAGES    := $(shell grep -rhoE 'image: *[^ ]+' k8s | awk '{print $$2}' | sort -u)

.DEFAULT_GOAL := help
.PHONY: help cluster secret deploy test db-test psql images stop start destroy status

help: ## Muestra esta ayuda
	@grep -hE '^[a-z-]+:.*## ' $(MAKEFILE_LIST) | \
	  awk 'BEGIN {FS = ":.*## "}; {printf "  make %-9s %s\n", $$1, $$2}'

cluster: ## Crea el clúster desde k3d/cluster.yaml (si no existe)
	@if k3d cluster list $(CLUSTER) >/dev/null 2>&1; then \
	  echo "El clúster $(CLUSTER) ya existe"; \
	else \
	  k3d cluster create --config k3d/cluster.yaml; \
	fi
	$(KUBECTL) get nodes -o wide

secret: ## Crea (o actualiza) el Secret de PostgreSQL a partir de .env
	@test -f .env || { echo "Falta .env: ejecuta 'cp .env.example .env'"; exit 1; }
	$(KUBECTL) apply -f k8s/namespace.yaml
	$(KUBECTL) -n $(NAMESPACE) create secret generic postgres-secret \
	  --from-env-file=.env --dry-run=client -o yaml | \
	  $(KUBECTL) label --local -f - -o yaml app=postgres part-of=mini-nortelog | \
	  $(KUBECTL) apply -f -

deploy: ## Despliega todo con kubectl apply -k y espera a que esté listo
	$(KUBECTL) apply -k k8s
	@if [ -n "$$($(KUBECTL) -n $(NAMESPACE) get deployment -o name)" ]; then \
	  $(KUBECTL) -n $(NAMESPACE) wait --for=condition=Available deployment --all --timeout=$(TIMEOUT); \
	  for d in $$($(KUBECTL) -n $(NAMESPACE) get deployment -o name); do \
	    $(KUBECTL) -n $(NAMESPACE) rollout status $$d --timeout=$(TIMEOUT); \
	  done; \
	fi
	$(KUBECTL) -n $(NAMESPACE) get pods -o wide

test: ## Comprueba que Traefik y las URLs del Ingress responden
	@scripts/smoke-test.sh $(PORT) $(HOSTS)

db-test: ## Comprueba PostgreSQL y que Adminer lo alcanza por el nombre del Service
	$(KUBECTL) -n $(NAMESPACE) exec deploy/postgres -- \
	  sh -c 'psql -U "$$POSTGRES_USER" -d "$$POSTGRES_DB" -tAc "SELECT version();"'
	@echo "Adminer -> PostgreSQL por el nombre del Service:"
	$(KUBECTL) -n $(NAMESPACE) exec deploy/adminer -- \
	  php -r '$$ip = gethostbyname("postgres"); $$s = @fsockopen("postgres", 5432, $$e, $$m, 5); \
	  echo "postgres -> $$ip:5432 " . ($$s ? "conecta" : "NO conecta") . PHP_EOL; exit($$s ? 0 : 1);'

psql: ## Abre una consola psql dentro del Pod de PostgreSQL
	$(KUBECTL) -n $(NAMESPACE) exec -it deploy/postgres -- \
	  sh -c 'psql -U "$$POSTGRES_USER" -d "$$POSTGRES_DB"'

images: ## Descarga las imágenes y las importa al clúster con k3d image import
	@for img in $(IMAGES); do echo "docker pull $$img"; docker pull -q $$img || exit 1; done
	k3d image import --cluster $(CLUSTER) $(IMAGES)

stop: ## Para el clúster sin borrarlo (libera memoria en WSL)
	k3d cluster stop $(CLUSTER)

start: ## Arranca de nuevo el clúster parado
	k3d cluster start $(CLUSTER)
	$(KUBECTL) get nodes

destroy: ## Borra el clúster (y los datos de local-path)
	k3d cluster delete $(CLUSTER)

status: ## Muestra el estado de los objetos del namespace
	$(KUBECTL) -n $(NAMESPACE) get all,ingress,pvc,configmap,secret -o wide
