# 실습 4. 버전 올리고 내리기

## 앱의 버전

연습용 앱은 `/version` 에 자기 버전을 보여 줍니다.

```bash
curl -s http://127.0.0.1:30080/version
```

1. `variables/web/common.yaml` 의 `image` 태그를 `6.16.0` 에서 `6.17.0` 으로 바꿔서 올립니다.
2. Argo CD 에서 **REFRESH** → **DIFF** → **SYNC** 를 합니다. `common.yaml` 은 묶음 전체가 쓰는 값이라, `web` 의 앱이 모두 `OutOfSync` 가 됩니다.
3. 새 파드가 뜬 뒤에 옛 파드가 내려가는 것을 봅니다.

   ```bash
   kubectl -n web get pods -w
   ```

4. 버전이 바뀐 것을 확인합니다.

### 한 앱만 먼저 올리기

묶음 전체가 아니라 앱 하나만 바꾸려면 그 앱의 파일에 `image` 를 적습니다. 앱 파일의 값이 `common.yaml` 을 이깁니다.

### 되돌리기

저장소의 값을 원래대로 돌려서 올리고 sync 합니다(`git revert` 를 써도 됩니다). Argo CD 화면의 **HISTORY AND ROLLBACK** 으로도 되돌릴 수 있지만, 그러면 저장소와 클러스터가 달라진 채로 남습니다.

## Argo CD 의 버전

Argo CD 자체의 버전도 바꿔 볼 수 있습니다.

```bash
ARGOCD_VERSION=v3.6.3 make argocd   # 올리기
make argocd                         # versions.env 에 적힌 버전으로 되돌리기
```

버전을 여러 단계 건너뛸 때는 그 사이의 변경 사항을 Argo CD 문서에서 먼저 읽습니다. 내리는 것은 공식 절차가 없습니다. 연습 환경에서만 해 봅니다.

## Kubernetes 의 버전

`versions.env` 의 `KUBERNETES_VERSION` 과 `KIND_NODE_IMAGE` 를 함께 바꾼 뒤 `make down && make up` 으로 클러스터를 새로 만듭니다.
