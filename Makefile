PODMAN ?= podman
COMPOSE := PODMAN_COMPOSE_PROVIDER=podman-compose $(PODMAN) compose

POSTGRES_IMAGE ?= docker.io/library/postgres:17.12-alpine3.25
POSTGRES_PORT ?= 54329
POSTGRES_DB ?= libvirtex_dev
POSTGRES_USER ?= libvirtex
POSTGRES_PASSWORD ?= libvirtex_dev_password
POSTGRES_START_TIMEOUT ?= 30

export POSTGRES_IMAGE POSTGRES_PORT POSTGRES_DB POSTGRES_USER POSTGRES_PASSWORD

.PHONY: postgres-up postgres-down postgres-destroy postgres-logs postgres-psql postgres-status postgres-wait database-test

postgres-up:
	@$(COMPOSE) up --detach
	@$(MAKE) --no-print-directory postgres-wait

postgres-wait:
	@container_id="$$($(PODMAN) ps --quiet --filter label=io.podman.compose.service=postgres)"; \
	test -n "$$container_id" || { echo "PostgreSQL container was not created."; exit 1; }; \
	attempt=0; \
	while [ $$attempt -lt $(POSTGRES_START_TIMEOUT) ]; do \
		status="$$($(PODMAN) inspect --format '{{.State.Health.Status}}' $$container_id)"; \
		if [ "$$status" = "healthy" ]; then \
			echo "PostgreSQL is ready at postgresql://$(POSTGRES_USER):$(POSTGRES_PASSWORD)@127.0.0.1:$(POSTGRES_PORT)/$(POSTGRES_DB)"; \
			exit 0; \
		fi; \
		if [ "$$status" = "unhealthy" ]; then \
			$(COMPOSE) logs postgres; \
			exit 1; \
		fi; \
		sleep 1; \
		attempt=$$((attempt + 1)); \
	done; \
	echo "PostgreSQL did not become healthy within $(POSTGRES_START_TIMEOUT) seconds."; \
	$(COMPOSE) logs postgres; \
	exit 1

postgres-down:
	@$(COMPOSE) down

postgres-destroy:
	@test "$(CONFIRM)" = "1" || { echo "Refusing to delete development PostgreSQL data. Re-run with CONFIRM=1."; exit 2; }
	@$(COMPOSE) down --volumes

postgres-logs:
	@$(COMPOSE) logs --follow postgres

postgres-psql:
	@$(COMPOSE) exec postgres psql --username $(POSTGRES_USER) --dbname $(POSTGRES_DB)

postgres-status:
	@$(COMPOSE) ps

database-test:
	@LIBVIRTEX_DATABASE_URL="postgresql://$(POSTGRES_USER):$(POSTGRES_PASSWORD)@127.0.0.1:$(POSTGRES_PORT)/$(POSTGRES_DB)" \
		mix test --include database
