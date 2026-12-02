# Cyber Range Linux — orchestrazione.
# Tutti i target delegano a scripts/range (che impone verify come gate).
SHELL := /usr/bin/env bash
RANGE := ./scripts/range

.DEFAULT_GOAL := help
.PHONY: help up verify healthcheck reset teardown report lint fmt test

help: ## Mostra questo aiuto
	@grep -E '^[a-zA-Z_-]+:.*?## .*$$' $(MAKEFILE_LIST) | \
		awk 'BEGIN{FS=":.*?## "}{printf "  \033[36m%-10s\033[0m %s\n", $$1, $$2}'

up: ## Provisioning completo + verify
	$(RANGE) up

verify: ## Esegue tutti i self-check (gate)
	$(RANGE) verify

healthcheck: ## Smoke test end-to-end dell'infra (verde/rosso)
	$(RANGE) healthcheck

reset: ## Ripristino allo stato noto (usa TO=tag opzionale) + verify
	$(RANGE) reset $(if $(TO),--to $(TO),)

teardown: ## Rimozione COMPLETA (cold) del range + pulizia residui di apply abortiti
	$(RANGE) teardown

report: ## Report di debrief (richiede TEAM=... WINDOW=START/END)
	$(RANGE) report --team $(TEAM) --window $(WINDOW)

lint: ## Check statici (terraform/ansible/shell/yaml)
	$(RANGE) lint

fmt: ## Formatta il codice Terraform
	terraform -chdir=terraform fmt -recursive

test: ## Regressione INTERNA: PoC exploit dei binari + self-test scoring
	$(MAKE) -C services/binaries test
	python3 scoring/grade.py --selftest
