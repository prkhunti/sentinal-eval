.PHONY: help env build up up-build down down-v restart logs logs-api logs-worker \
	dev dev-build dev-up dev-down dev-restart dev-logs dev-logs-api dev-logs-worker \
	shell-api shell-worker migrate migrate-new db-shell \
	ensure-test-deps \
	test test-unit test-integration test-eval lint typecheck format check \
	demo smoke provider-smoke qwen-up qwen-down qwen-smoke clean

COMPOSE     := docker compose --env-file $(if $(wildcard .env),.env,.env.example) -f infra/docker-compose.yaml
COMPOSE_DEV := $(COMPOSE) \
                              -f infra/docker-compose.dev.yaml
API = api
WORKER = worker


# ── Help ──────────────────────────────────────────────────────────────────────

help: ## Show this help
	@echo ""
	@echo "SentinelEval — Docker-first workflow"
	@echo ""
	@grep -E '^[a-zA-Z0-9_.-]+:.*?## .*$$' $(MAKEFILE_LIST) | \
		awk 'BEGIN {FS = ":.*?## "}; {printf "  \033[36m%-18s\033[0m %s\n", $$1, $$2}' | \
		sort
	@echo ""


# ── Setup ─────────────────────────────────────────────────────────────────────

env: ## Copy .env.example to .env if missing
	@test -f .env && echo ".env already exists — skipping." || \
		(cp .env.example .env && echo "Created .env from .env.example — edit it before running.")


# ── Lifecycle ─────────────────────────────────────────────────────────────────

build: ## Build the production-style Docker images
	$(COMPOSE) build

up: env ## Start the production-style local stack
	$(COMPOSE) up -d

up-build: env ## Rebuild images then start the production-style stack
	$(COMPOSE) up -d --build --wait

down: ## Stop the production-style local stack
	$(COMPOSE) down

down-v: ## Stop the production-style stack and remove volumes
	$(COMPOSE) down -v

restart: down build up ## Rebuild and restart the production-style stack

dev-build: env ## Build the development Docker images
	$(COMPOSE_DEV) build

dev: env ## Start the development stack (alias for dev-up)
	$(COMPOSE_DEV) up -d

dev-up: env ## Start the development stack
	$(COMPOSE_DEV) up -d

dev-down: ## Stop the development stack
	$(COMPOSE_DEV) down

dev-restart: dev-down dev-build dev-up ## Rebuild and restart the development stack


# ── Logs ──────────────────────────────────────────────────────────────────────

logs: ## Tail logs for the production-style stack
	$(COMPOSE) logs -f

logs-api: ## Tail API logs for the production-style stack
	$(COMPOSE) logs -f $(API)

logs-worker: ## Tail worker logs for the production-style stack
	$(COMPOSE) logs -f $(WORKER)

dev-logs: ## Tail logs for the development stack
	$(COMPOSE_DEV) logs -f

dev-logs-api: ## Tail API logs for the development stack
	$(COMPOSE_DEV) logs -f $(API)

dev-logs-worker: ## Tail worker logs for the development stack
	$(COMPOSE_DEV) logs -f $(WORKER)


# ── Shells ────────────────────────────────────────────────────────────────────

shell-api: ## Open a shell in the running production-style API container
	$(COMPOSE) exec $(API) /bin/sh

shell-worker: ## Open a shell in the running production-style worker container
	$(COMPOSE) exec $(WORKER) /bin/sh


# ── Database ──────────────────────────────────────────────────────────────────

migrate: ## Run Alembic migrations through the migration job
	$(COMPOSE) run --rm migrate

migrate-new: ## Create a new Alembic migration (MSG=<message>)
	$(COMPOSE_DEV) run --rm migrate alembic revision --autogenerate -m "$(MSG)"

db-shell: ## Open a psql shell in the running database container
	$(COMPOSE) exec db psql -U $${POSTGRES_USER:-sentinel} $${POSTGRES_DB:-sentinel_eval}


# ── Demo ──────────────────────────────────────────────────────────────────────

demo: env ## Run the offline demo without services
	$(COMPOSE) --profile test run --build --rm --no-deps test python scripts/demo.py

smoke: up-build ## Test API, queue, worker, model adapter, judges, and persistence offline
	$(COMPOSE) --profile test run --build --rm --no-deps test python scripts/e2e_smoke.py

provider-smoke: env ## Call one hosted provider (PROVIDER=... MODEL=...)
	$(COMPOSE) --profile test build test
	$(COMPOSE) --profile test run --rm --no-deps \
		-e OPENAI_API_KEY -e ANTHROPIC_API_KEY \
		test python scripts/provider_smoke.py \
		--provider "$(PROVIDER)" --model "$(MODEL)"

qwen-up: env ## Start the full stack and pull the free local Qwen model
	$(COMPOSE) --profile local-llm up -d --build --wait ollama
	$(COMPOSE) --profile local-llm run --rm --no-deps ollama-pull
	$(COMPOSE) --profile local-llm up -d --build --wait api worker dashboard

qwen-down: ## Stop the Qwen stack while preserving model and database volumes
	$(COMPOSE) --profile local-llm down

qwen-smoke: qwen-up ## Test the complete pipeline against local Qwen
	$(COMPOSE) --profile local-llm --profile test run --build --rm --no-deps \
		test python scripts/e2e_smoke.py \
		--provider ollama --model "$${OLLAMA_MODEL:-qwen2.5:1.5b-instruct}"


# ── Quality ───────────────────────────────────────────────────────────────────

ensure-test-deps: ## Start test dependencies and migrate the database
	$(COMPOSE) up -d --wait db redis
	$(COMPOSE) --profile test run --no-deps --rm test alembic upgrade head

test: env ## Run the full test suite inside Docker
	$(COMPOSE) --profile test build test
	$(MAKE) ensure-test-deps
	$(COMPOSE) --profile test run --no-deps --rm test pytest tests/ -v --tb=short

test-unit: env ## Run unit tests only inside Docker
	$(COMPOSE) --profile test build test
	$(MAKE) ensure-test-deps
	$(COMPOSE) --profile test run --no-deps --rm test pytest tests/unit -v --tb=short

test-integration: env ## Run integration tests only inside Docker
	$(COMPOSE) --profile test build test
	$(MAKE) ensure-test-deps
	$(COMPOSE) --profile test run --no-deps --rm test pytest tests/integration -v --tb=short

test-eval: env ## Run eval tests only inside Docker
	$(COMPOSE) --profile test build test
	$(MAKE) ensure-test-deps
	$(COMPOSE) --profile test run --no-deps --rm test pytest tests/eval -v --tb=short

lint: env ## Run Ruff checks inside Docker
	$(COMPOSE) --profile test build test
	$(COMPOSE) --profile test run --no-deps --rm test ruff check .

typecheck: env ## Run mypy inside Docker
	$(COMPOSE) --profile test build test
	$(COMPOSE) --profile test run --no-deps --rm test mypy .

format: env ## Run Ruff formatting inside Docker
	$(COMPOSE) --profile test build test
	$(COMPOSE) --profile test run --no-deps --rm test ruff format .

check: lint typecheck test ## Run lint, typecheck, and tests


# ── Cleanup ───────────────────────────────────────────────────────────────────

clean: ## Remove containers, volumes, and locally built images
	$(COMPOSE) down -v --rmi local
	$(COMPOSE_DEV) down -v --rmi local
