.PHONY: lint test lab-up lab-down build

lint:
	yamllint -d "{extends: relaxed, rules: {line-length: disable}}" policies network runtime manifests tests
	docker run --rm -i hadolint/hadolint < app/Dockerfile

test:
	kyverno test tests/

build:
	docker build -t ghcr.io/smadadad/demo-api:1.0.0 app/

lab-up:
	bash scripts/kind-up.sh

lab-down:
	kind delete cluster --name hardening-lab
