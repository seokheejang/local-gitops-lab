.PHONY: up cluster argocd apps status env context down tools

up: ## 한 번에 전부 올린다 (클러스터 → Calico → MetalLB → Argo CD → 앱 연결)
	@scripts/lab.sh up

cluster: ## 클러스터와 Calico 까지만 올린다
	@scripts/lab.sh cluster

argocd: ## Argo CD 를 설치하거나 버전을 바꾼다 (ARGOCD_VERSION=v3.6.3 make argocd)
	@scripts/lab.sh argocd

apps: ## 이 저장소를 Argo CD 에 연결한다
	@scripts/lab.sh apps

status: ## 지금 상태와 접속 주소
	@scripts/lab.sh status

env: ## 이 터미널에서 kubectl 을 쓰기 위한 설정 (eval "$$(make -s env)")
	@scripts/lab.sh env

context: ## ~/.kube/config 에 실습 클러스터의 context 를 더하고 그것으로 옮긴다 (make down 이 함께 지운다)
	@scripts/lab.sh context

tools: ## kind 와 kubectl 을 준비만 한다
	@scripts/lab.sh tools

down: ## 전부 지운다
	@scripts/lab.sh down
