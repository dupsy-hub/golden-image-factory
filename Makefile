SHELL := /bin/bash
.DEFAULT_GOAL := help

APPS       := nginx postgresql docker
BOOTSTRAP  := bootstrap/github-oidc
SHELLCHECK ?= shellcheck
ACTIONLINT ?= actionlint
PYTHON     ?= python3

.PHONY: help init lint validate test tf-check check build scan prune clean

help: ## Show this help
	@grep -E '^[a-zA-Z_-]+:.*?## ' $(MAKEFILE_LIST) | \
		awk 'BEGIN {FS = ":.*?## "}; {printf "  \033[36m%-10s\033[0m %s\n", $$1, $$2}'

init: ## Install git hooks, Packer plugins and tflint plugins
	pre-commit install
	packer init packer/
	tflint --init --config "$(CURDIR)/.tflint.hcl"

lint: ## Lint YAML, Ansible, shell scripts, workflows and Packer formatting
	yamllint --strict -c .yamllint.yml .
	$(ACTIONLINT)
	ansible-lint
	$(SHELLCHECK) scripts/*.sh
	packer fmt -check -diff -recursive packer

validate: ## Validate the Packer template for every app, and the playbooks
	@for app in $(APPS); do \
		echo "==> packer validate ($$app)"; \
		packer validate -var app=$$app packer/ || exit 1; \
		echo "==> ansible syntax check ($$app)"; \
		ANSIBLE_CONFIG=ansible/ansible.cfg ansible-playbook -i localhost, --syntax-check ansible/$$app.yml || exit 1; \
	done

test: ## Run the unit tests for the release gate and build record
	$(PYTHON) -m unittest discover -s tests/unit -v

tf-check: ## Format check, validate, lint and scan the bootstrap Terraform
	terraform fmt -recursive -check -diff bootstrap
	terraform -chdir=$(BOOTSTRAP) init -backend=false -input=false >/dev/null
	terraform -chdir=$(BOOTSTRAP) validate
	tflint --chdir=$(BOOTSTRAP) --config "$(CURDIR)/.tflint.hcl"
	trivy config --severity HIGH,CRITICAL --exit-code 1 bootstrap

check: lint validate test tf-check ## Run every free check (no AWS needed)

build: ## Build one image with your own AWS credentials: make build APP=nginx
	@test -n "$(APP)" || { echo "usage: make build APP=<$(APPS)>"; exit 1; }
	packer build -var app=$(APP) packer/

scan: ## Re-scan a saved SBOM against today's CVEs: make scan DIR=output/nginx/<version>
	@test -n "$(DIR)" || { echo "usage: make scan DIR=output/<app>/<version>"; exit 1; }
	scripts/scan-sbom.sh $(DIR)

prune: ## List images that would be pruned: make prune APP=nginx (set DRY_RUN=false to delete)
	@test -n "$(APP)" || { echo "usage: make prune APP=<$(APPS)>"; exit 1; }
	DRY_RUN=$${DRY_RUN:-true} scripts/prune-amis.sh $(APP) 2

clean: ## Remove local build output
	rm -rf output/
