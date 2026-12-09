# 실습 1. 클러스터 둘러보기

`make up` 으로 올린 클러스터가 어떻게 생겼는지 봅니다. 먼저 `make context` 를 실행해 `kubectl` 이 실습 클러스터를 보게 합니다. `~/.kube/config` 를 건드리지 않으려면 대신 `eval "$(make -s env)"` 를 씁니다([README 의 kubectl 쓰기](../README.md#kubectl-쓰기)).

지우거나 바꾸는 명령을 치기 전에는 `kubectl config current-context` 가 `kind-gitops-lab` 인지 먼저 확인하는 습관을 들입니다. 다른 클러스터를 보고 있는 터미널이라면 그 클러스터가 바뀝니다.

## 노드

```bash
kubectl get nodes -o wide
```

노드가 셋 보입니다. `control-plane` 하나가 클러스터를 관리하고, `worker` 둘에 앱이 뜹니다. 이 노드들은 실제 서버가 아니라 Docker 컨테이너입니다(`docker ps` 로 보입니다).

## 처음부터 떠 있는 것

```bash
kubectl get pods -A
```

네임스페이스별로 무엇이 떠 있는지 봅니다.

| 네임스페이스 | 무엇 |
|---|---|
| `kube-system` | 클러스터 자체(API 서버, 스케줄러, etcd)와 네트워크(Calico) |
| `metallb-system` | `LoadBalancer` Service 에 주소를 나눠 주는 MetalLB |
| `argocd` | Argo CD |
| `local-path-storage` | 디스크(PVC)를 요청하면 노드에 폴더를 만들어 붙여 주는 기본 스토리지 |

## 해 보기

1. Argo CD 화면(http://127.0.0.1:8080)에서 `web-hello-01` 을 열고 **SYNC** 를 누릅니다.
2. 파드가 뜨는 것을 지켜봅니다.

   ```bash
   kubectl -n web get pods -w
   ```

3. 파드를 자세히 봅니다. 어느 노드에 떴는지, 어떤 이미지인지, 이벤트에 무엇이 찍혔는지 찾아봅니다.

   ```bash
   kubectl -n web describe pod -l app=hello-01
   kubectl -n web logs -l app=hello-01
   ```

4. 파드를 지워 봅니다. 곧 새 파드가 뜹니다. 왜 그런지 `kubectl -n web get deploy,rs,pod` 로 생각해 봅니다.

   ```bash
   kubectl config current-context   # kind-gitops-lab 인지 확인한다
   kubectl -n web delete pod -l app=hello-01
   ```

다음: [실습 2. Service 로 접속하기](02-service.md)
