# `http_interceptor` 能否移除：評估與結論

對應 issue #29（父 issue #8）。只做評估，不改程式；實際移除另開 issue。

調查基準：`origin/main` `f7842c9a`，`http_interceptor` 2.0.0。

## 結論

**可以移除，而且建議移除。** 理由有兩個：

1. **用到的功能很少。** 攔截邏輯全部在 `lib/services/http/m_client.dart`，只有兩個攔截器和一個重試策略，約 100 行。其他 28 個 `lib/` 檔案和 3 個測試 import 它只是為了 `InterceptedClient` 這個型別名稱，以及它順便重新匯出的 `package:http`。
2. **`InterceptedClient` 本身有幾個已經重現的錯誤**（見下面〈`InterceptedClient` 現有的問題〉），而且都卡在 MClient 的路徑上：Cloudflare 重試在 `send()` 會直接拋 `TypeError`、二進位請求內容會拋 `FormatException`、`StreamedRequest` 會卡住。這些錯誤在套件內部，在套件外面修不了，自己寫一個 `BaseClient` 反而比較簡單。

工作量大約一個 PR：新增一個約 150 行的 client 類別，加上約 30 個檔案機械式地換掉 import／型別，再補測試。

## 目前 `http_interceptor` 做了哪些事

`MClient.init()`（`m_client.dart` 約第 109–159 行）回傳：

```dart
InterceptedClient.build(
  client: httpClient(...),                 // 共用的 rhttp client，或 IOClient
  retryPolicy: ResolveCloudFlareChallenge(showCloudFlareError),
  interceptors: [
    MCookieManager(reqcopyWith, useDefaultUserAgent: ...),
    LoggerInterceptor(showCloudFlareError),
  ],
);
```

| 元件 | 時機 | 做的事 |
| --- | --- | --- |
| `MCookieManager.interceptRequest` | 每次送出前（包含每次重試） | 依網域附上已存的 Cookie（請求沒帶 `Cookie` 才附）；有 Cookie 或 `useDefaultUserAgent` 時補上設定的 User-Agent（請求沒帶才補）；套用 `reqcopyWith` 的 `followRedirects`、`maxRedirects`、`contentLength`、`persistentConnection` |
| `MCookieManager.interceptResponse` | — | 什麼都不做 |
| `LoggerInterceptor.interceptRequest` | 每次送出前 | debug 或開啟記錄時，印出請求並寫進 log（log 檔的敏感標頭會遮蔽） |
| `LoggerInterceptor.interceptResponse` | 只對最後的回應（重試完才跑） | `showCloudFlareError` 為真時記錄狀態碼；回應是 Cloudflare 挑戰頁（`cf-mitigated: challenge`）就跳 Cloudflare 提示，有 `CloudflareAlertScope` 時先暫存，worker isolate 則經 `cloudflareAlertForwarder` 轉給主 isolate |
| `ResolveCloudFlareChallenge`（`RetryPolicy`） | 每次拿到回應後、回應攔截器之前 | `showCloudFlareError` 為真且是挑戰頁時，先試 FlareSolverr／Byparr 代理，否則（非 Linux）請本機 `/resolve_cf` 用 WebView 解；解開就回 `true` 讓請求重送，最多 2 次。重送時會重新跑請求攔截器，所以會帶上剛存的 `cf_clearance` Cookie |

其他沒用到的功能：`InterceptedClient` 的 `requestTimeout`／`onRequestTimeout`、`get(params:)` 之類額外參數、`String.toUri()`、`Uri.addParameters()`、`InterceptedHttp`、`HttpInterceptorException`、`shouldAttemptRetryOnException`。全專案搜尋都沒有呼叫。

### 其他檔案怎麼用它

- **型別名稱 `InterceptedClient`**：`MClient.init()` 的回傳型別，`lib/eval/javascript/{http,utils}.dart`、`lib/eval/lnreader/http.dart`、`lib/eval/mihon/service.dart`、`lib/services/{extension_store_service,fetch_sources_list}.dart`、`lib/services/anime_extractors/` 底下 15 個檔案。
- **d4rt bridge**：`lib/eval/dart/bridge/http.dart` 用 `nativeType: InterceptedClient` 把 MClient 包成擴充程式看到的 `Client`。
- **只是拿來代替 `package:http`**：`lib/providers/browse_state_provider.dart`、`lib/services/torrent_server.dart`、`lib/services/trackers/{myanimelist,simkl,kitsu,trakt_tv}.dart` 等，用的是 `Response`、`Request`、`Client` 這些 `package:http` 的型別（`http_interceptor` 會 `export 'package:http/http.dart'`）。
- **測試**：`test/eval/mihon/detail_url_test.dart`、`test/modules/extension_store_anime_repo_test.dart`、`test/modules/fetch_sources_direct_install_test.dart` 用 `InterceptedClient.build(interceptors: [], client: MockClient(...))`，只是為了湊出那個型別。

## `InterceptedClient` 現有的問題

用 `MockClient` 寫拋棄式測試在 2.0.0 上重現（測試沒有提交）：

| # | 現象 | 原因 | 會碰到的路徑 |
| --- | --- | --- | --- |
| 1 | **`send()` 遇到 Cloudflare 重試會拋 `TypeError: 'Response' is not a subtype of 'StreamedResponse'`** | 重試時呼叫 `_attemptRequest(request)` 沒有傳 `isStream: true`，拿到 `Response`，`send()` 卻把結果轉型成 `StreamedResponse` | 用 `MClient.init().send()` 的地方：JS 擴充的 JSON POST（`lib/eval/javascript/http.dart`）、LNReader（`lib/eval/lnreader/http.dart`）、Aidoku（`lib/eval/aidoku/service.dart`）、圖片載入（`custom_extended_image_provider.dart`）、Dart 擴充的 `Client.send`。也就是說，這些路徑上的 Cloudflare 自動解完之後，請求反而直接失敗 |
| 2 | **二進位請求內容拋 `FormatException: Invalid UTF-8 byte`** | 每次送出前 `_interceptRequest` 會 `request.copyWith()`，而 `Request.copyWith` 先讀 `this.body`，也就是用 UTF-8 解碼 `bodyBytes` | Aidoku 的 `request.bodyBytes = req.body`（Wasm 來源可能送 protobuf、壓縮資料）；JS／Dart 擴充 `post(body: List<int>)` |
| 3 | **每個 GET 都被加上 `content-type: text/plain; charset=utf-8`** | 同一個 `copyWith` 對空內容也設定了 `body = ''`，`package:http` 因此補上 content-type | 所有經 MClient 的請求。多數伺服器不在意，但嚴格的 API 或 WAF 可能拒絕 |
| 4 | **`StreamedRequest` 永遠卡住** | `StreamedRequest.copyWith()` 沒給 `stream` 時，複本的 sink 永遠不會收到資料或關閉 | Dart 擴充經 bridge `send(StreamedRequest)`；目前 App 內沒有，但擴充可以這樣寫 |
| 5 | **同一個 client 的併發請求共用重試次數** | `_retryCount` 是 client 的欄位，不是每個請求各自一份；請求拋例外時也不會歸零 | `lib/eval/javascript/http.dart` 依 `reqcopyWith` 快取 client，同一來源的併發請求同時遇到挑戰時，後面的請求不會重試 |

另外，`MultipartRequest` 重試時會沿用已經讀完的 `MultipartFile`，第二次送出會出錯。被重試的那個 `StreamedResponse` 也沒有讀完或取消，連線不會被釋放。

## 建議做法

在 `lib/services/http/` 新增一個公開類別（暫名 `MHttpClient extends http.BaseClient`），由 `MClient.init()` 回傳，取代 `InterceptedClient`：

- 只實作 `send(BaseRequest)`。`get`／`post`／`read`／`readBytes` 等由 `BaseClient` 提供，全部走 `send`，所以不會再有串流和非串流兩條路（直接解掉問題 1）。
- **送出前**：把 `MCookieManager.interceptRequest` 與 `LoggerInterceptor.interceptRequest` 的邏輯改成普通函式，直接作用在要送的請求上。`applyStoredRequestHeaders`、`applyDefaultUserAgent`、`redactHeaders` 都已經是獨立函式，可以直接重用。
- **重試**：
  - 重試次數用區域變數（解掉問題 5），上限仍是 2。
  - 要重送就要重建請求：`Request` 用 `bodyBytes` 原樣複製，不經 `body` 字串（解掉問題 2、3），並複製 `method`、`url`、標頭、`followRedirects`、`maxRedirects`、`persistentConnection`、`encoding`。每次重建後重新附 Cookie，才會帶上新的 `cf_clearance`。
  - `StreamedRequest`／`MultipartRequest` 無法重播：第一次直接送原本的請求（解掉問題 4），遇到挑戰時只跳提示、不重試（或先把內容緩衝成 bytes，二選一，實作時決定）。
  - 決定重試前，先 `drain` 或取消前一個回應的 stream。
- **拿到最後的回應**：記錄狀態碼，判斷是否要跳 Cloudflare 提示（原 `LoggerInterceptor.interceptResponse`），`CloudflareAlertScope` 與 `cloudflareAlertForwarder` 的行為不變。
- `ResolveCloudFlareChallenge.shouldAttemptRetryOnResponse` 改成普通的私有函式。`isCloudflare`、`solveWithCfProxy` 不用改。
- `close()` 轉給內部 client。內部是 `_SharedClient`，本來就不會真的關閉。
- 型別：
  - 所有 `InterceptedClient` 改成新類別（或 `http.Client`）。
  - 只為了 `package:http` 型別而 import `http_interceptor` 的檔案，改 import `package:http/http.dart`。
  - 3 個測試改成直接傳 `MockClient`，或用新類別包一層。
  - 最後從 `pubspec.yaml` 移除 `http_interceptor`，並更新 `pubspec.lock`。

## 風險與注意事項

- **d4rt bridge 依 `runtimeType` 精確比對。** d4rt 0.2.6 的 `environment.dart` 用 `nativeObject.runtimeType` 查 `_bridgedClassesLookupByType`，所以 `lib/eval/dart/bridge/http.dart` 的 `nativeType` 必須改成新類別本身，而且類別不能是私有的（`_` 開頭）。否則 Dart 擴充建立 `Client()` 時會出現「Cannot bridge native object」。要補一個測試，經 d4rt 建立 `Client` 並呼叫 `get`。
- **行為改變：GET 不再帶 `content-type: text/plain`。** 理論上不會有來源依賴這個錯誤的標頭，但上線後要留意有沒有來源因此改變回應。
- **攔截順序要保留。** Cookie／UA 先套用，再記錄請求；回應的記錄與 Cloudflare 提示只對最後一次回應做（目前重試中途的挑戰回應不會記錄也不會跳提示）。
- **`showCloudFlareError: false` 要同時關掉重試、回應記錄與提示**，這是目前的行為：背景檢查、圖片載入、下載都靠它避免跳視窗。
- **worker isolate**：新類別不能讀主 isolate 才有的東西。目前攔截器只讀 `settingsRepository.currentOrNull` 與 `cloudflareAlertForwarder`，照搬即可。
- **和 #28（PR #50）的關係**：PR #50 也改 `m_client.dart`（新增 `MClient.plain*`，和攔截器無關），但會讓更多呼叫端經過 `MClient`。實作建議等 #50 合併後再從 `main` 開，避免衝突。
- **需要實機確認**：擴充來源的瀏覽／搜尋、Cloudflare 自動解（WebView 與 FlareSolverr 兩種）、DoH、Aidoku 來源、JS 擴充的 JSON POST。容器裡只能跑單元測試。

## 驗證方式建議（給實作 issue）

用 `MockClient` 寫單元測試，涵蓋：

- 附加 Cookie／UA，且不覆寫請求原本的 `Cookie`／`User-Agent`；
- `reqcopyWith` 的四個選項；
- 挑戰頁 → 重試 → 成功，`get` 和 `send` 都測；
- 重試上限 2 次；
- 併發請求各自計算重試次數；
- 二進位 `bodyBytes` 原樣送出；
- GET 不帶多餘的 `content-type`；
- `StreamedRequest` 不會卡住；
- `showCloudFlareError: false` 不重試；
- `CloudflareAlertScope` 只在最後一次回應暫存提示。
