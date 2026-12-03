# 실습 2. Service 로 접속하기

파드는 지워지고 다시 뜰 때마다 주소가 바뀝니다. Service 는 그 앞에 서서 바뀌지 않는 주소를 줍니다. 종류에 따라 어디에서 접속할 수 있는지가 달라집니다.

```bash
kubectl -n web get svc,endpoints
```

## NodePort — 지금 설정

`hello-01` 은 `NodePort` 이고 번호는 `30080` 입니다. 이 환경은 `30080 ~ 30089` 를 PC 의 같은 번호로 이어 두었으므로 브라우저에서 바로 열립니다.

- http://127.0.0.1:30080

## port-forward — Service 종류와 상관없이

```bash
kubectl -n web port-forward svc/hello-01 9898:9898
# 다른 터미널이나 브라우저에서 http://127.0.0.1:9898
```

명령이 떠 있는 동안에만 열립니다. 잠깐 확인할 때 씁니다.

## LoadBalancer — 주소를 따로 받는다

`variables/web/hello-01.yaml` 에 아래를 더해서 올리고 sync 하면 Service 가 `LoadBalancer` 로 바뀝니다(방법은 [실습 3](03-gitops.md)).

```yaml
service_type: LoadBalancer
```

```bash
kubectl -n web get svc hello-01
```

`EXTERNAL-IP` 에 주소가 하나 붙습니다. MetalLB 가 나눠 준 것입니다. 이 주소는 클러스터가 쓰는 Docker 네트워크 안의 주소라서 **PC 의 브라우저에서는 열리지 않습니다.** 클러스터 안에서는 열립니다.

```bash
kubectl run curl --rm -it --restart=Never --image=curlimages/curl -- curl -s http://<EXTERNAL-IP>:9898/version
```

MetalLB 가 없는 클러스터에서는 `EXTERNAL-IP` 가 계속 `<pending>` 으로 남습니다. 고장이 아니라 주소를 줄 것이 없는 상태입니다.

다음: [실습 3. 파일을 고쳐서 배포하기](03-gitops.md)
