# local-gitops-lab

내 PC 에 Kubernetes 클러스터와 Argo CD 를 한 번에 띄우고, 저장소의 파일을 고쳐서 배포하는 흐름(GitOps)을 연습하는 환경입니다. 전부 로컬에서 돌고, 지우면 흔적이 남지 않습니다.

- 클러스터: [kind](https://kind.sigs.k8s.io/) (control-plane 1대 + worker 2대), CNI 는 Calico, LoadBalancer 는 MetalLB
- 배포: Argo CD. `variables/` 아래의 파일 하나가 앱 하나가 됩니다

## 준비물

- macOS 또는 Linux
- [Docker Desktop](https://www.docker.com/products/docker-desktop/) — 켜 두어야 합니다. 메모리는 6GB 이상을 권합니다(클러스터와 Argo CD 가 3GB 가까이 씁니다)
- `git`, `make`, `curl`

`kind` 와 `kubectl` 은 따로 깔지 않아도 됩니다. 맞는 버전이 PC 에 없으면 `make` 가 이 폴더의 `.bin/` 에 내려받아 씁니다. [mise](https://mise.jdx.dev/) 를 쓴다면 `mise install` 로 맞춰도 됩니다.

## 시작하기

실습에서는 파일을 고쳐서 올려야 하므로, 먼저 이 저장소를 **fork** 한 뒤 자기 fork 를 받습니다.

```bash
git clone https://github.com/<내 계정>/local-gitops-lab.git
cd local-gitops-lab
make up
```

이미지를 받느라 몇 분 걸립니다. 끝나면 접속 주소가 출력됩니다.

| 무엇 | 주소 |
|---|---|
| Argo CD 화면 | http://127.0.0.1:8080 (`argocd` / `argocd`) |
| 연습용 앱 | http://127.0.0.1:30080 (Argo CD 에서 sync 한 뒤에 열립니다) |

`make up` 은 받아 둔 저장소의 주소(`origin`)를 읽어 Argo CD 에 연결합니다. fork 가 아니라 이 저장소를 그대로 받았다면 화면은 볼 수 있지만 파일을 고쳐 올릴 수는 없습니다.

Argo CD 화면에 `web-hello-01` 이 `OutOfSync` 로 보이면 준비가 끝난 것입니다. [실습 1](docs/01-cluster.md)부터 따라 합니다.

## 명령

| 명령 | 하는 일 |
|---|---|
| `make up` | 전부 올립니다. 여러 번 실행해도 됩니다 |
| `make status` | 지금 상태와 접속 주소를 보여 줍니다 |
| `make down` | 전부 지웁니다 |
| `make cluster` | 클러스터와 Calico 까지만 올립니다 |
| `make argocd` | Argo CD 를 설치하거나 버전을 바꿉니다 |
| `make apps` | 이 저장소를 Argo CD 에 연결합니다 |

### kubectl 쓰기

이 환경은 PC 의 `~/.kube/config` 를 건드리지 않고, 이 폴더의 `.kube/config` 만 씁니다. 터미널에서 직접 `kubectl` 을 쓰려면 먼저 이렇게 합니다.

```bash
eval "$(make -s env)"
kubectl get nodes
```

이 설정은 그 터미널에서만 유효합니다. 다른 클러스터를 쓰던 설정은 그대로 남습니다.

## 실습

1. [클러스터 둘러보기](docs/01-cluster.md)
2. [Service 로 접속하기](docs/02-service.md)
3. [파일을 고쳐서 배포하기](docs/03-gitops.md)
4. [버전 올리고 내리기](docs/04-version.md)

## 구성

```
versions.env              설치할 버전과 포트 설정
scripts/lab.sh            make 가 부르는 설치 스크립트
bootstrap/                variables/ 의 파일을 앱으로 만드는 규칙 (ApplicationSet)
charts/app/               연습용 앱의 Helm 차트
variables/<앱 묶음>/
  common.yaml             묶음이 함께 쓰는 값
  <이름>-<번호>.yaml       파일 하나 = 앱 하나
docs/                     실습
```

## 자주 막히는 곳

- **포트가 이미 쓰이고 있다**: `versions.env` 의 `ARGOCD_UI_PORT` 나 `NODEPORT_FIRST` · `NODEPORT_LAST` 를 바꾼 뒤 `make down && make up` 을 합니다. 포트는 클러스터를 만들 때 정해집니다.
- **파드가 `ImagePullBackOff` 에서 멈춘다**: 이미지를 받지 못한 것입니다. 네트워크를 확인하고 `make up` 을 다시 실행합니다.
- **Argo CD 에 앱이 보이지 않는다**: 저장소가 공개인지 봅니다(자격증명 없이 읽습니다). 새로 만든 파일은 이름에 `-` 가 있어야 하고, 반영까지 3분쯤 걸립니다.
- **PC 나 Docker 를 다시 켠 뒤 화면이 열리지 않는다**: 클러스터는 지워지지 않고 스스로 다시 올라옵니다. 1 ~ 2분 기다린 뒤 `make status` 로 확인합니다. 그동안 파드가 `Unknown` 으로 보일 수 있습니다.
- **처음부터 다시 하고 싶다**: `make down && make up`.

## 공개 저장소로 연습할 때

fork 한 저장소는 공개입니다. 올린 내용은 누구나 볼 수 있고, 지워도 기록에 남습니다.

- 회사나 다른 프로젝트의 파일(설정, 차트, 주소, 이름)을 복사해 넣지 않습니다.
- 비밀값(키, 토큰, 비밀번호)은 파일로 만들지 않습니다.
- 화면과 포트는 내 PC(`127.0.0.1`)에서만 열립니다. 설정을 바꿔 바깥에 열지 않습니다.
