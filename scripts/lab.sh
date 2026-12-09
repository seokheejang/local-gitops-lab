#!/usr/bin/env bash
# 로컬 실습 환경을 올리고 내리는 스크립트. Makefile 이 부른다.
#   lab.sh tools | cluster | argocd | apps | up | status | env | context | down
#
# 저장소 폴더 밖은 건드리지 않는다: 도구는 .bin/, kubeconfig 는 .kube/config 에 둔다.
# 예외는 make context 하나다. 부를 때만 기본 kubeconfig(~/.kube/config)에 실습 클러스터 항목을 더한다.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BIN="$ROOT/.bin"
export KUBECONFIG="$ROOT/.kube/config"
MAIN_KUBECONFIG="$HOME/.kube/config" # make context 를 부를 때만 쓰는 기본 kubeconfig

# versions.env 를 읽되, 이미 환경변수로 준 값은 덮어쓰지 않는다.
while IFS='=' read -r key value; do
  [[ "$key" =~ ^[A-Z_]+$ ]] || continue
  [ -n "${!key:-}" ] || export "$key=$value"
done < "$ROOT/versions.env"

ARGOCD_NODEPORT=30100 # 실습용 범위(NODEPORT_FIRST~LAST) 밖의 고정 번호
ARGOCD_USER=argocd    # Argo CD 화면의 로그인 계정. 기본 계정 admin 은 끈다 (cmd_argocd)

log() { printf '\n==> %s\n' "$*"; }
die() { printf '오류: %s\n' "$*" >&2; exit 1; }

# --- 도구 -------------------------------------------------------------------
# PATH 의 kind/kubectl 버전이 versions.env 와 같으면 그것을 쓰고(mise 등),
# 아니면 .bin/ 에 내려받아 쓴다. 이미 깔린 도구는 바꾸지 않는다.

platform() {
  local os arch
  os="$(uname -s | tr '[:upper:]' '[:lower:]')"
  case "$(uname -m)" in
    arm64 | aarch64) arch=arm64 ;;
    x86_64) arch=amd64 ;;
    *) die "지원하지 않는 CPU: $(uname -m)" ;;
  esac
  echo "$os/$arch"
}

download() { # download <url> <sha256 이 든 url> <저장할 경로>
  local url="$1" sum_url="$2" dest="$3" want got
  mkdir -p "$BIN"
  curl -fsSL -o "$dest.tmp" "$url" || die "내려받기 실패: $url"
  want="$(curl -fsSL "$sum_url" | awk '{print $1}')"
  got="$(shasum -a 256 "$dest.tmp" | awk '{print $1}')"
  [ "$want" = "$got" ] || { rm -f "$dest.tmp"; die "체크섬이 다르다: $url"; }
  chmod +x "$dest.tmp" && mv "$dest.tmp" "$dest"
}

kind_ok() { "$1" version 2>/dev/null | grep -q "kind ${KIND_VERSION} "; }
kubectl_ok() { "$1" version --client 2>/dev/null | grep -q "Client Version: ${KUBERNETES_VERSION}\$"; }

ensure_tools() {
  local os_arch os arch
  os_arch="$(platform)"; os="${os_arch%/*}"; arch="${os_arch#*/}"
  command -v docker >/dev/null || die "docker 가 없다. Docker Desktop 을 먼저 설치한다"
  docker info >/dev/null 2>&1 || die "docker 가 응답하지 않는다. Docker Desktop 을 켠다"

  if command -v kind >/dev/null && kind_ok kind; then
    KIND="$(command -v kind)"
  else
    KIND="$BIN/kind"
    kind_ok "$KIND" || {
      log "kind ${KIND_VERSION} 내려받기 → .bin/kind"
      download "https://kind.sigs.k8s.io/dl/${KIND_VERSION}/kind-${os}-${arch}" \
        "https://kind.sigs.k8s.io/dl/${KIND_VERSION}/kind-${os}-${arch}.sha256sum" "$KIND"
    }
  fi
  if command -v kubectl >/dev/null && kubectl_ok kubectl; then
    KUBECTL="$(command -v kubectl)"
  else
    KUBECTL="$BIN/kubectl"
    kubectl_ok "$KUBECTL" || {
      log "kubectl ${KUBERNETES_VERSION} 내려받기 → .bin/kubectl"
      download "https://dl.k8s.io/release/${KUBERNETES_VERSION}/bin/${os}/${arch}/kubectl" \
        "https://dl.k8s.io/release/${KUBERNETES_VERSION}/bin/${os}/${arch}/kubectl.sha256" "$KUBECTL"
    }
  fi
}

k() { "$KUBECTL" "$@"; }

# 배포물이 다 뜰 때까지 기다린다. 안 뜨면 멈춘 파드를 보여 주고 끝낸다.
wait_rollout() { # wait_rollout <namespace> <종류/이름 ...>
  local ns="$1" r; shift
  for r in "$@"; do
    k -n "$ns" rollout status "$r" --timeout=300s >/dev/null 2>&1 && continue
    echo "아직 준비되지 않았다: $ns $r"
    k -n "$ns" get pods --no-headers 2>/dev/null | awk '$3 != "Running" && $3 != "Completed" {print "  " $1, $3}'
    die "파드가 ImagePullBackOff 나 ErrImagePull 이면 이미지를 받지 못한 것이다. 네트워크(프록시·인증서)를 확인한 뒤 같은 명령을 다시 실행한다"
  done
}

# --- 클러스터 -----------------------------------------------------------------

cluster_exists() { "$KIND" get clusters 2>/dev/null | grep -qx "$CLUSTER_NAME"; }

cmd_cluster() {
  ensure_tools
  if cluster_exists; then
    log "클러스터 ${CLUSTER_NAME} 가 이미 있다"
    mkdir -p "$(dirname "$KUBECONFIG")"
    "$KIND" export kubeconfig --name "$CLUSTER_NAME" --kubeconfig "$KUBECONFIG" >/dev/null
  else
    log "클러스터 ${CLUSTER_NAME} 만들기 (control-plane 1 + worker 2)"
    mkdir -p "$ROOT/.work" "$(dirname "$KUBECONFIG")"
    {
      cat <<EOF
kind: Cluster
apiVersion: kind.x-k8s.io/v1alpha4
networking:
  disableDefaultCNI: true # CNI 는 아래에서 Calico 를 직접 넣는다
nodes:
  - role: control-plane
    extraPortMappings:
      - {containerPort: ${ARGOCD_NODEPORT}, hostPort: ${ARGOCD_UI_PORT}, listenAddress: "127.0.0.1"}
EOF
      for port in $(seq "$NODEPORT_FIRST" "$NODEPORT_LAST"); do
        echo "      - {containerPort: ${port}, hostPort: ${port}, listenAddress: \"127.0.0.1\"}"
      done
      printf '  - role: worker\n  - role: worker\n'
    } > "$ROOT/.work/kind.yaml"
    "$KIND" create cluster --name "$CLUSTER_NAME" --kubeconfig "$KUBECONFIG" \
      --config "$ROOT/.work/kind.yaml" --image "$KIND_NODE_IMAGE"
  fi

  log "Calico ${CALICO_VERSION}"
  k apply -f "https://raw.githubusercontent.com/projectcalico/calico/${CALICO_VERSION}/manifests/calico.yaml" >/dev/null
  wait_rollout kube-system ds/calico-node deploy/calico-kube-controllers
  k wait --for=condition=Ready nodes --all --timeout=180s >/dev/null || die "노드가 Ready 가 되지 않았다"
  k get nodes
}

# --- MetalLB · Argo CD --------------------------------------------------------

cmd_metallb() {
  log "MetalLB ${METALLB_VERSION}"
  k apply -f "https://raw.githubusercontent.com/metallb/metallb/${METALLB_VERSION}/config/manifests/metallb-native.yaml" >/dev/null
  wait_rollout metallb-system deploy/controller ds/speaker

  # LoadBalancer 에 나눠 줄 주소는 kind 가 쓰는 docker 네트워크 안에서 잡는다.
  local subnet prefix
  subnet="$(docker network inspect kind -f '{{range .IPAM.Config}}{{.Subnet}} {{end}}' | tr ' ' '\n' | grep -E '^[0-9]+\.[0-9]+\.0\.0/16$' | head -1 || true)"
  if [ -z "$subnet" ]; then
    echo "kind 네트워크가 /16 대역이 아니라 주소 풀을 만들지 않았다. LoadBalancer 는 <pending> 으로 남는다"
    return 0
  fi
  prefix="${subnet%.0.0/16}"
  # 설치 직후에는 MetalLB 의 검증 webhook 이 아직 응답하지 않을 수 있어 몇 번 다시 시도한다.
  local try
  for try in 1 2 3 4 5 6; do
    k apply -f - >/dev/null 2>&1 <<EOF && break
apiVersion: metallb.io/v1beta1
kind: IPAddressPool
metadata: {name: lab, namespace: metallb-system}
spec:
  addresses: ["${prefix}.255.200-${prefix}.255.250"]
---
apiVersion: metallb.io/v1beta1
kind: L2Advertisement
metadata: {name: lab, namespace: metallb-system}
EOF
    [ "$try" -lt 6 ] || die "MetalLB 주소 풀을 만들지 못했다"
    sleep 5
  done
  echo "LoadBalancer 주소 풀: ${prefix}.255.200-${prefix}.255.250"
}

cmd_argocd() {
  ensure_tools
  log "Argo CD ${ARGOCD_VERSION}"
  k get namespace argocd >/dev/null 2>&1 || k create namespace argocd >/dev/null
  k apply -n argocd --server-side --force-conflicts \
    -f "https://raw.githubusercontent.com/argoproj/argo-cd/${ARGOCD_VERSION}/manifests/install.yaml" >/dev/null

  # 화면을 HTTP 로, 고정 NodePort 로 연다. PC 에서는 127.0.0.1:${ARGOCD_UI_PORT} 로 이어진다.
  k -n argocd patch configmap argocd-cmd-params-cm --type merge -p '{"data":{"server.insecure":"true"}}' >/dev/null
  k -n argocd patch service argocd-server --type merge \
    -p "{\"spec\":{\"type\":\"NodePort\",\"ports\":[{\"name\":\"http\",\"port\":80,\"targetPort\":8080,\"nodePort\":${ARGOCD_NODEPORT}},{\"name\":\"https\",\"port\":443,\"targetPort\":8080}]}}" >/dev/null

  # 로그인 계정. 기본 계정 admin 대신 관리자 권한을 준 로컬 계정 ${ARGOCD_USER} 를 만들고 admin 은 끈다.
  # 비밀번호의 bcrypt 해시를 만들 도구(htpasswd)가 없으면 계정을 만들지 않고 admin 과 초기 비밀번호를 그대로 둔다.
  if command -v htpasswd >/dev/null; then
    local hash
    # shellcheck disable=SC2016  # sed 식의 $ 는 글자 그대로다
    hash="$(htpasswd -nbBC 10 "" "$ARGOCD_PASSWORD" | tr -d ':\n' | sed 's/^\$2y/$2a/')"
    k -n argocd patch secret argocd-secret --type merge \
      -p "{\"stringData\":{\"accounts.${ARGOCD_USER}.password\":\"${hash}\",\"accounts.${ARGOCD_USER}.passwordMtime\":\"$(date -u +%FT%TZ)\"}}" >/dev/null
    k -n argocd patch configmap argocd-rbac-cm --type merge -p "{\"data\":{\"policy.csv\":\"g, ${ARGOCD_USER}, role:admin\"}}" >/dev/null
    # admin 은 위의 계정이 준비된 뒤에 마지막으로 끈다
    k -n argocd patch configmap argocd-cm --type merge \
      -p "{\"data\":{\"accounts.${ARGOCD_USER}\":\"login\",\"admin.enabled\":\"false\"}}" >/dev/null
  else
    echo "htpasswd 가 없어 계정 ${ARGOCD_USER} 를 만들지 않았다. 화면에는 admin 과 아래 명령이 출력하는 초기 비밀번호로 들어간다:"
    echo "  kubectl -n argocd get secret argocd-initial-admin-secret -o jsonpath='{.data.password}' | base64 -d"
  fi

  k -n argocd rollout restart deploy/argocd-server >/dev/null
  # shellcheck disable=SC2046
  wait_rollout argocd $(k -n argocd get deploy,sts -o name)
}

# --- 앱 연결 ------------------------------------------------------------------

# 지금 받아 둔 저장소의 origin 을 Argo CD 가 읽을 HTTPS 주소로 바꾼다.
# 다른 저장소를 연결하려면 GITOPS_REPO_URL 을 준다.
repo_url() {
  if [ -n "${GITOPS_REPO_URL:-}" ]; then echo "$GITOPS_REPO_URL"; return; fi
  local url
  url="$(git -C "$ROOT" remote get-url origin 2>/dev/null)" || die "origin 이 없다. GITOPS_REPO_URL 을 준다"
  case "$url" in
    https://*) echo "$url" ;;
    git@*:*) echo "https://github.com/${url#*:}" ;; # git@<호스트 또는 SSH 별칭>:<계정>/<저장소>.git
    *) die "origin 주소를 해석하지 못했다: $url (GITOPS_REPO_URL 을 준다)" ;;
  esac
}

# 저장소를 git 으로 읽을 수 있는지 HTTP 응답 코드로 본다 (200 = 읽힘, 401 = 자격증명이 필요하거나 틀림).
# 토큰은 curl 설정으로 stdin 에 넘겨 명령줄 인자에 드러나지 않게 한다.
repo_http_code() { # repo_http_code <url> [토큰]
  { [ -z "${2:-}" ] || printf 'user = "token:%s"\n' "$2"; } |
    curl -sK - -o /dev/null -w '%{http_code}' "$1/info/refs?service=git-upload-pack" || true
}

b64() { printf %s "$1" | base64 | tr -d '\n'; }

# 비공개 저장소를 읽을 토큰을 고른다: GITOPS_TOKEN → gh 에 로그인한 저장소 주인 계정 → gh 의 활성 계정.
# 실제로 저장소를 읽히는 토큰을 TOKEN 에, 그 출처를 TOKEN_FROM 에 담는다. 토큰 값은 출력하지 않는다.
# 찾지 못했는데 이미 넣어 둔 자격증명이 있으면 1 을 돌려주고, 그것도 없으면 멈춘다.
find_token() { # find_token <url>
  local url="$1" host owner who t tried="" why
  if [ -n "${GITOPS_TOKEN:-}" ]; then
    [ "$(repo_http_code "$url" "$GITOPS_TOKEN")" = 200 ] ||
      die "GITOPS_TOKEN 으로 저장소를 읽지 못했다. 토큰의 계정이 이 저장소를 읽을 수 있는지 본다"
    TOKEN="$GITOPS_TOKEN" TOKEN_FROM="GITOPS_TOKEN"
    return 0
  fi
  if command -v gh >/dev/null; then
    host="${url#*://}"; owner="${host#*/}"; host="${host%%/*}"; owner="${owner%%/*}"
    # 내 계정에 만든 저장소라면 주인이 내 계정이다. 주인이 조직이면 gh 에 그런 계정이 없으므로 활성 계정으로 넘어간다.
    for who in "$owner" ""; do
      t="$(gh auth token -h "$host" ${who:+-u "$who"} 2>/dev/null)" || continue
      [ -n "$t" ] || continue
      who="${who:-$(gh config get -h "$host" user 2>/dev/null || true)}"
      if [ "$(repo_http_code "$url" "$t")" = 200 ]; then
        TOKEN="$t" TOKEN_FROM="gh 계정 ${who:-(활성 계정)}"
        return 0
      fi
      tried="$tried ${who:-(활성 계정)}"
    done
    why="gh 의 계정으로 읽지 못했다 (시도한 계정:${tried:- 없음. 로그인한 계정이 없다})"
  else
    why="gh 가 없다"
  fi
  if k -n argocd get secret lab-repo >/dev/null 2>&1; then
    echo "새 토큰을 찾지 못해 이미 넣어 둔 자격증명(Secret argocd/lab-repo)을 그대로 쓴다. $why"
    return 1
  fi
  die "비공개 저장소를 읽을 토큰을 찾지 못했다. $why
  gh auth login    # 이 저장소를 읽을 수 있는 GitHub 계정으로 로그인한다
  gh auth status   # 로그인한 계정과 활성 계정을 확인한다
그다음 make apps 를 다시 실행한다. gh 없이 쓰려면 읽기 토큰을 직접 준다: GITOPS_TOKEN=<토큰> make apps"
}

cmd_apps() {
  ensure_tools
  local url code
  url="$(repo_url)"
  log "저장소 연결: $url"
  code="$(repo_http_code "$url")"
  case "$code" in
    200) ;; # 공개 저장소다. 자격증명 없이 읽는다
    000) echo "이 PC 에서 저장소 주소에 닿지 못해, 자격증명이 필요한지 확인하지 않았다" ;;
    *)
      if find_token "$url"; then
        # Argo CD 가 이 저장소를 읽을 때 쓰는 자격증명이다. 토큰이 명령줄 인자나 화면에 드러나지 않도록 stdin 으로 넘기고,
        # 값이 annotation 에 평문으로 남지 않도록 server-side apply 로 넣는다. GitHub 는 토큰 인증에서 사용자 이름을 보지 않는다.
        printf 'apiVersion: v1\nkind: Secret\nmetadata:\n  name: lab-repo\n  namespace: argocd\n  labels:\n    argocd.argoproj.io/secret-type: repository\ndata:\n  type: %s\n  url: %s\n  username: %s\n  password: %s\n' \
          "$(b64 git)" "$(b64 "$url")" "$(b64 token)" "$(b64 "$TOKEN")" | k apply --server-side -f - >/dev/null
        echo "비공개 저장소라 ${TOKEN_FROM} 의 토큰을 Secret argocd/lab-repo 에 넣었다"
      fi
      ;;
  esac
  sed "s|__REPO_URL__|${url}|g" "$ROOT/bootstrap/applicationset.yaml" | k apply -f - >/dev/null
  echo "variables/<앱 묶음>/*-*.yaml 파일 하나가 Argo CD 앱 하나가 된다. sync 는 화면에서 직접 누른다"
}

# --- 그 밖 --------------------------------------------------------------------

cmd_status() {
  ensure_tools
  cluster_exists || die "클러스터가 없다. make up 을 먼저 실행한다"
  k get nodes
  echo
  k -n argocd get applications.argoproj.io 2>/dev/null || true
  local appset_error
  appset_error="$(k -n argocd get applicationset lab -o jsonpath='{range .status.conditions[?(@.type=="ErrorOccurred")]}{.status} {.message}{end}' 2>/dev/null || true)"
  if [ "${appset_error%% *}" = True ]; then
    printf '\n앱을 만들지 못하고 있다: %s\n비공개 저장소라면 gh auth status 로 이 저장소를 읽을 수 있는 계정에 로그인했는지 본 뒤 make apps 를 다시 실행한다\n' "${appset_error#True }"
  fi
  cat <<EOF

Argo CD 화면   http://127.0.0.1:${ARGOCD_UI_PORT}   (${ARGOCD_USER} / ${ARGOCD_PASSWORD})
실습용 포트    127.0.0.1:${NODEPORT_FIRST} ~ ${NODEPORT_LAST}  (NodePort 와 같은 번호)
kubectl 쓰기   make context            # ~/.kube/config 에 context kind-${CLUSTER_NAME} 을 더하고 그것으로 옮긴다
또는           eval "\$(make -s env)"   # ~/.kube/config 를 건드리지 않고 이 터미널에서만, 버전이 맞는 kubectl 로 쓴다
EOF
}

cmd_env() {
  ensure_tools >/dev/null
  echo "export KUBECONFIG=\"$KUBECONFIG\""
  echo "export PATH=\"$(dirname "$KUBECTL"):\$PATH\""
}

# 기본 kubeconfig 에 context kind-<클러스터 이름> 을 더한다. kind 는 현재 context 도 이것으로 바꾼다.
cmd_context() {
  ensure_tools
  cluster_exists || die "클러스터가 없다. make up 을 먼저 실행한다"
  local prev
  prev="$(k --kubeconfig "$MAIN_KUBECONFIG" config current-context 2>/dev/null || true)"
  "$KIND" export kubeconfig --name "$CLUSTER_NAME" --kubeconfig "$MAIN_KUBECONFIG"
  if [ -n "$prev" ] && [ "$prev" != "kind-${CLUSTER_NAME}" ]; then
    echo "원래 context 로 돌아가기: kubectl config use-context $prev"
  fi
  echo "make down 을 하면 이 항목도 함께 지워진다"
}

cmd_down() {
  ensure_tools
  # make context 로 기본 kubeconfig 에 더한 항목도 지운다. kind 는 그 항목이 있을 때만 파일을 고치고
  # 다른 context 와 현재 context 는 그대로 둔다(현재 context 가 실습 클러스터였으면 비운다).
  # 파일이 없을 때 넘기면 kind 가 ~/.kube 를 만들기 때문에 저장소의 kubeconfig 를 넘긴다.
  local kubeconfig="$KUBECONFIG"
  [ -f "$MAIN_KUBECONFIG" ] && kubeconfig="$MAIN_KUBECONFIG"
  "$KIND" delete cluster --name "$CLUSTER_NAME" --kubeconfig "$kubeconfig"
  rm -rf "$ROOT/.work" "$ROOT/.kube"
}

case "${1:-}" in
  tools) ensure_tools; echo "kind: $KIND"; echo "kubectl: $KUBECTL" ;;
  cluster) cmd_cluster ;;
  argocd) cmd_argocd ;;
  apps) cmd_apps ;;
  up) cmd_cluster; cmd_metallb; cmd_argocd; cmd_apps; cmd_status ;;
  status) cmd_status ;;
  env) cmd_env ;;
  context) cmd_context ;;
  down) cmd_down ;;
  *) die "사용법: lab.sh tools|cluster|argocd|apps|up|status|env|context|down" ;;
esac
