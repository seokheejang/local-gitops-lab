# 실습 3. 파일을 고쳐서 배포하기

이 환경에서는 `kubectl` 로 직접 고치지 않습니다. **저장소의 파일을 고쳐서 올리고, Argo CD 가 그 차이를 클러스터에 반영합니다.** 무엇이 떠 있어야 하는지가 저장소에 남는다는 것이 핵심입니다.

값은 세 곳에서 오고, 아래로 갈수록 우선합니다.

| 파일 | 역할 |
|---|---|
| `charts/app/values.yaml` | 차트의 기본값 |
| `variables/web/common.yaml` | `web` 묶음이 함께 쓰는 값 |
| `variables/web/hello-01.yaml` | 앱 하나의 값 |

## 해 보기 1 — 문구 바꾸기

1. `variables/web/hello-01.yaml` 의 `PODINFO_UI_MESSAGE` 와 `PODINFO_UI_COLOR` 를 바꿉니다.
2. 올립니다.

   ```bash
   git add variables/web/hello-01.yaml
   git commit -m "web: change hello-01 message"
   git push
   ```

3. Argo CD 화면에서 `web-hello-01` 을 열고 **REFRESH** 를 누릅니다. `OutOfSync` 가 됩니다. 올렸다고 바로 반영되지 않습니다.
4. **DIFF** 로 무엇이 바뀌는지 확인한 뒤 **SYNC** 를 누릅니다.
5. http://127.0.0.1:30080 을 새로 고쳐 바뀐 것을 봅니다.

## 해 보기 2 — 앱 하나 더 만들기

`variables/web/` 에 파일을 하나 더 만들면 앱이 하나 더 생깁니다. 파일 이름에 `-` 가 있어야 합니다.

```yaml
# variables/web/hello-02.yaml
node_port: 30081
env:
  PODINFO_UI_MESSAGE: "두 번째 앱"
  PODINFO_UI_COLOR: "#7c3434"
```

올리고 3분쯤 기다리면 Argo CD 에 `web-hello-02` 가 나타납니다. sync 하면 http://127.0.0.1:30081 로 열립니다. 이미지와 자원은 적지 않았는데도 뜨는 이유를 `common.yaml` 에서 찾아봅니다.

## 해 보기 3 — 직접 고치면 어떻게 되나

```bash
kubectl config current-context   # kind-gitops-lab 인지 확인한다
kubectl -n web scale deploy hello-01 --replicas=3
```

Argo CD 화면에서 `web-hello-01` 이 `OutOfSync` 로 바뀝니다. 저장소에는 1개라고 적혀 있는데 클러스터에는 3개가 떠 있기 때문입니다. **SYNC** 를 누르면 다시 1개가 됩니다. 저장소에 없는 변경은 다음 sync 에서 사라집니다.

## 해 보기 4 — 지우기

`variables/web/hello-02.yaml` 을 지워서 올리면 앱 `web-hello-02` 가 사라지고 떠 있던 파드도 함께 지워집니다.

다음: [실습 4. 버전 올리고 내리기](04-version.md)
