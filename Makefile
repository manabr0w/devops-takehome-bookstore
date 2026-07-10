.PHONY: install dev build start worker migrate seed test lint \
        compose-up compose-down compose-build compose-logs compose-ps \
        build-runner build-worker

SHA ?= local
APP_DIR := app

install:
	cd $(APP_DIR) && npm ci

dev:
	cd $(APP_DIR) && npm run dev

build:
	cd $(APP_DIR) && npm run build

start:
	cd $(APP_DIR) && npm run start

worker:
	cd $(APP_DIR) && npm run worker

migrate:
	cd $(APP_DIR) && npm run migrate

seed:
	cd $(APP_DIR) && npm run seed

test:
	cd $(APP_DIR) && npm test

compose-up: 
	docker compose up -d --build

compose-down: 
	docker compose down -v --remove-orphans

compose-build: 
	docker compose build --no-cache

build-runner: 
	docker build -t bookstore-runner:$(SHA) -f docker/Dockerfile . --target runner

build-worker: 
	docker build -t bookstore-worker:$(SHA) -f docker/Dockerfile . --target worker-runner

docker-clean:
	docker compose down -v --remove-orphans
	-docker images "bookstore-runner" -q | xargs -r docker rmi -f
	-docker images "bookstore-worker" -q | xargs -r docker rmi -f
	-docker image prune -f
	-docker builder prune -f

clean-artifacts:
	rm -rf $(APP_DIR)/node_modules
	rm -rf $(APP_DIR)/.nuxt
	rm -rf $(APP_DIR)/.output
	rm -f $(APP_DIR)/npm-debug.log*
	rm -f .env

clean: docker-clean clean-artifacts
