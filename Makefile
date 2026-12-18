.PHONY: lint test scan lab-up lab-down build

lint:
	kustomize build overlays/lab >/dev/null
	kustomize build overlays/prod-reference >/dev/null
	yamllint -d "{extends: relaxed, rules: {line-length: disable}}" base overlays optional tests .github
	hadolint app/Dockerfile
	kubeconform -strict -summary -kubernetes-version 1.32.2 base/tenants/

test:
	kyverno test tests/

scan:
	trivy config --skip-files tests/resources.yaml --severity HIGH,CRITICAL --exit-code 1 .

build:
	docker build -t ghcr.io/smadadad/demo-api:1.0.0 app/

lab-up:
	bash scripts/kind-up.sh

lab-down:
	kind delete cluster --name hardening-lab
