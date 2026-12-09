# local-gitops-lab

내 PC 에 Kubernetes 클러스터와 Argo CD 를 한 번에 띄우고, 저장소의 파일을 고쳐서 배포하는 흐름(GitOps)을 연습하는 환경입니다. 전부 로컬에서 돌고, 지우면 흔적이 남지 않습니다.

- 클러스터: [kind](https://kind.sigs.k8s.io/) (control-plane 1대 + worker 2대), CNI 는 Calico, LoadBalancer 는 MetalLB
- 배포: Argo CD. `variables/` 아래의 파일 하나가 앱 하나가 됩니다

## 준비물

- macOS 또는 Linux
- [Docker Desktop](https://www.docker.com/products/docker-desktop/) — 켜 두어야 합니다. 메모리는 6GB 이상을 권합니다(클러스터와 Argo CD 가 3GB 가까이 씁니다)
- `git`, `make`, `curl`
- `kubectl` — 터미널에서 클러스터를 볼 때 씁니다(macOS 는 `brew install kubectl`). 없어도 `make up` 은 됩니다
- [GitHub CLI](https://cli.github.com/)(`gh`) — 내 저장소를 받고 올릴 때 씁니다. 저장소가 비공개라면 `make up` 이 Argo CD 에 넣을 읽기 토큰도 여기서 가져옵니다. `gh auth login` 으로 로그인해 둡니다

`make` 가 설치에 쓰는 `kind` 와 `kubectl` 은 따로 깔지 않아도 됩니다. 맞는 버전이 PC 에 없으면 이 폴더의 `.bin/` 에 내려받아 씁니다. [mise](https://mise.jdx.dev/) 를 쓴다면 `mise install` 로 맞춰도 됩니다.

## 시작하기

실습에서는 파일을 고쳐서 올려야 하므로, 이 저장소를 **템플릿으로 삼아 내 계정에 저장소를 새로 만들고** 그 저장소를 받습니다.

1. 이 저장소의 GitHub 화면에서 **Use this template** → **Create a new repository** 를 누릅니다.
2. Owner 를 내 계정으로 두고 이름을 정합니다. Public · Private 둘 다 됩니다. Private 이면 `make up` 이 Argo CD 에 읽기 토큰을 넣습니다([비공개 저장소일 때](#비공개-저장소일-때)).
3. 만든 저장소를 받아 올립니다.

```bash
gh repo clone <내 계정>/<저장소 이름>
cd <저장소 이름>
make up
```

이미지를 받느라 몇 분 걸립니다. 끝나면 접속 주소가 출력됩니다.

| 무엇 | 주소 |
|---|---|
| Argo CD 화면 | http://127.0.0.1:8080 (`argocd` / `argocd`) |
| 연습용 앱 | http://127.0.0.1:30080 (Argo CD 에서 sync 한 뒤에 열립니다) |

`make up` 은 받아 둔 저장소의 주소(`origin`)를 읽어 Argo CD 에 연결합니다. 내 저장소를 만들지 않고 이 저장소를 그대로 받았다면 화면은 볼 수 있지만 파일을 고쳐 올릴 수는 없습니다.

Argo CD 화면에 `web-hello-01` 이 `OutOfSync` 로 보이면 준비가 끝난 것입니다. [실습 1](docs/01-cluster.md)부터 따라 합니다.

## 명령

| 명령 | 하는 일 |
|---|---|
| `make up` | 전부 올립니다. 여러 번 실행해도 됩니다 |
| `make status` | 지금 상태와 접속 주소를 보여 줍니다 |
| `make down` | 전부 지웁니다 |
| `make cluster` | 클러스터와 Calico 까지만 올립니다 |
| `make argocd` | Argo CD 를 설치하거나 버전을 바꿉니다 |
| `make apps` | 이 저장소를 Argo CD 에 연결합니다. 비공개 저장소면 읽기 토큰도 넣습니다 |
| `make context` | `~/.kube/config` 에 실습 클러스터의 context 를 더하고 그것으로 옮깁니다 |

### kubectl 쓰기

`make up` 은 PC 의 `~/.kube/config` 를 건드리지 않고 이 폴더의 `.kube/config` 만 씁니다. 터미널에서 `kubectl` 로 실습 클러스터를 보려면 `make context` 를 한 번 실행합니다. `~/.kube/config` 에 context `kind-gitops-lab` 을 더하고 그것으로 옮깁니다. 파일이 없으면 새로 만듭니다.

```bash
make context
kubectl get nodes
```

context 는 `kubectl` 이 어느 클러스터에 명령을 보낼지 정하는 이름입니다. 클러스터를 여럿 쓰게 되면 context 를 옮겨 가며 씁니다.

```bash
kubectl config get-contexts                   # context 목록. * 가 지금 쓰는 것이다
kubectl config use-context kind-gitops-lab    # 실습 클러스터로 옮긴다
kubectl config current-context                # 지금 어느 클러스터를 보고 있는지 확인한다
```

- 다른 context 를 쓰고 있었다면 `make context` 가 원래 context 로 돌아가는 명령을 함께 출력합니다.
- `make down` 을 하면 이 항목도 함께 지워집니다. 다른 context 는 그대로 남습니다. 그때 현재 context 가 실습 클러스터였다면 비워지므로 `kubectl config use-context` 로 쓸 것을 다시 고릅니다.
- `kubectl` 은 클러스터와 minor 버전이 하나까지 차이 나는 것만 지원합니다. `kubectl version` 으로 Client 와 Server 의 버전을 확인하고, 차이가 크면 아래 방법을 씁니다.

#### `~/.kube/config` 를 건드리지 않고 쓰기

이 폴더의 `.kube/config` 와 버전이 맞는 `kubectl` 을 그 터미널에서만 쓰게 합니다. `kubectl` 을 깔지 않았어도 됩니다.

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
- **Argo CD 에 앱이 보이지 않는다**: `make status` 가 Argo CD 가 남긴 오류를 보여 줍니다. 비공개 저장소라면 `gh auth status` 로 이 저장소를 읽을 수 있는 계정에 로그인했는지 봅니다([비공개 저장소일 때](#비공개-저장소일-때)). 새로 만든 파일은 이름에 `-` 가 있어야 하고, 반영까지 3분쯤 걸립니다.
- **PC 나 Docker 를 다시 켠 뒤 화면이 열리지 않는다**: 클러스터는 지워지지 않고 스스로 다시 올라옵니다. 1 ~ 2분 기다린 뒤 `make status` 로 확인합니다. 그동안 파드가 `Unknown` 으로 보일 수 있습니다.
- **처음부터 다시 하고 싶다**: `make down && make up`.

## 비공개 저장소일 때

Argo CD 는 기본으로 자격증명 없이 저장소를 읽습니다. 저장소가 비공개라면 `make up`(안에서 부르는 `make apps`)이 읽기 토큰을 찾아 클러스터에 넣습니다. 토큰은 아래 순서로 찾고, 이 저장소를 실제로 읽을 수 있는 토큰을 씁니다.

1. `GITOPS_TOKEN` 환경변수: `gh` 없이 토큰을 직접 줄 때 씁니다(`GITOPS_TOKEN=<토큰> make up`). 이 값을 주면 이것만 씁니다
2. `gh` 에 로그인한 계정 가운데 저장소 주인과 같은 계정: 내 계정에 만든 저장소라면 내 계정입니다
3. `gh` 의 활성 계정

- 어느 계정의 토큰을 썼는지만 출력합니다. 토큰 값은 화면 · 명령줄 인자 · 파일에 남기지 않고, 클러스터 안의 Secret `argocd/lab-repo` 에만 넣습니다.
- 읽을 토큰을 찾지 못하면 멈춥니다. `gh auth login` 으로 이 저장소를 읽을 수 있는 계정에 로그인하고 `gh auth status` 로 확인한 뒤 `make apps` 를 다시 실행합니다.
- `gh` 의 토큰은 그 계정이 접근할 수 있는 저장소 전부에 쓸 수 있는 넓은 토큰입니다. 토큰을 넣은 클러스터는 다른 사람과 함께 쓰지 않습니다.

## 템플릿이 바뀌었을 때

템플릿으로 만든 저장소는 원본과 이어져 있지 않아서, 원본의 변경이 저절로 들어오지 않습니다. 실습 기간에 원본이 바뀌는 일은 드물고, 바뀌면 어느 파일을 가져올지 함께 안내합니다. 안내받은 파일만 가져옵니다.

```bash
git remote add template <이 저장소를 만들 때 쓴 템플릿 주소>   # 처음 한 번만
git fetch template
git checkout template/main -- <바뀐 파일> <바뀐 파일>
git commit -m "chore: take updated files from the template"
git push
```

가져온 파일은 원본의 내용으로 바뀝니다. 그 파일을 내가 고쳐 두었다면 내 변경은 사라지므로, 필요하면 다시 고칩니다.

## 올리지 않는 것

내 저장소가 공개라면 올린 내용은 누구나 볼 수 있습니다. 비공개여도 올린 내용은 지워도 기록에 남습니다.

- 회사나 다른 프로젝트의 파일(설정, 차트, 주소, 이름)을 복사해 넣지 않습니다.
- 비밀값(키, 토큰, 비밀번호)과 인증서 파일은 커밋하지 않습니다. `.gitignore` 가 `*.pem` · `*.crt` · `*.key` · `.env` 를 막지만, 이름이 다르면 막지 못합니다.
- 화면과 포트는 내 PC(`127.0.0.1`)에서만 열립니다. 설정을 바꿔 바깥에 열지 않습니다.
