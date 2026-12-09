#!/usr/bin/env bash
# 로컬 실습 환경을 올리고 내리는 스크립트. Makefile 이 부른다.
#   lab.sh tools | cluster | argocd | apps | up | status | env | down
#
# 저장소 폴더 밖은 건드리지 않는다: 도구는 .bin/, kubeconfig 는 .kube/config 에 둔다.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BIN="$ROOT/.bin"
export KUBECONFIG="$ROOT/.kube/config"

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

cmd_apps() {
  ensure_tools
  local url
  url="$(repo_url)"
  log "저장소 연결: $url"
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
  cat <<EOF

Argo CD 화면   http://127.0.0.1:${ARGOCD_UI_PORT}   (${ARGOCD_USER} / ${ARGOCD_PASSWORD})
실습용 포트    127.0.0.1:${NODEPORT_FIRST} ~ ${NODEPORT_LAST}  (NodePort 와 같은 번호)
kubectl 쓰기   eval "\$(make -s env)"   # 이 터미널에서만 실습 클러스터를 보게 된다
EOF
}

cmd_env() {
  ensure_tools >/dev/null
  echo "export KUBECONFIG=\"$KUBECONFIG\""
  echo "export PATH=\"$(dirname "$KUBECTL"):\$PATH\""
}

cmd_down() {
  ensure_tools
  "$KIND" delete cluster --name "$CLUSTER_NAME" --kubeconfig "$KUBECONFIG"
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
  down) cmd_down ;;
  *) die "사용법: lab.sh tools|cluster|argocd|apps|up|status|env|down" ;;
esac
