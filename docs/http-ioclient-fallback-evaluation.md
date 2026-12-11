# `IOClient` 路徑還需不需要：評估與結論

對應 issue #8 的第三項「評估 `IOClient` 後備路徑是否還需要」。只做評估，不改程式。

調查基準：`claude/sharp-dijkstra-dftfw3`（PR #62，`http_interceptor` 已移除）。

## 結論

**現在不能移除，而且它不只是後備路徑。** 36 處呼叫主動指定 `useDartHttpClient: true`，擴充程式也能自己指定。真正該處理的是兩條路徑的行為不一致，見〈兩條路徑的差異〉：

1. **rhttp 路徑預設不驗證 TLS 憑證**（`verifyCertificates` 預設 `false`），`IOClient` 路徑會驗證。把現在走 `IOClient` 的追蹤服務、同步、更新檢查改成 rhttp，等於降低它們的安全性。
2. **DoH／自訂 DNS 只對 rhttp 有效**。走 `IOClient` 的請求（包括擴充來源清單、追蹤服務、更新檢查）都不理會使用者的 DoH 設定。

建議依序開 3 個 issue（見〈建議〉）：先評估讓 rhttp 驗證憑證，再讓 `IOClient` 也套用 DoH，最後才逐一把內部呼叫端搬到 rhttp。`useDartHttpClient` 這個選項要保留給擴充程式和圖片重試用。

## `IOClient` 在哪裡被用到

`MClient.httpClient()`（`lib/services/http/m_client.dart`）在下面兩種情況回傳共用的 `MClient.defaultClient`（`IOClient(HttpClient())`）：

- `reqcopyWith["useDartHttpClient"] == true`；
- 建立 rhttp client 拋例外（例如 Rust 函式庫沒有初始化），這才是真正的後備。

兩者都還是包在 `MHttpClient` 裡，所以 Cookie、User-Agent、記錄、Cloudflare 重試的行為相同。差別只在底層連線。

### 主動指定 `useDartHttpClient: true` 的地方

| 類別 | 檔案 |
| --- | --- |
| 追蹤服務（帶 OAuth token） | `lib/services/trackers/{myanimelist,anilist,kitsu,simkl,trakt_tv}.dart` |
| 自架同步 | `lib/services/sync_server.dart`、`lib/modules/more/settings/sync/providers/sync_connection_status_provider.dart` |
| App 更新檢查（GitHub API） | `lib/modules/more/about/providers/check_for_update.dart` |
| 擴充來源清單與套件庫 | `lib/services/fetch_sources_list.dart`（3 處）、`lib/providers/browse_state_provider.dart`、`lib/main.dart`（`_checkValidUrls`） |
| 第三方中繼資料 | `lib/services/aniskip.dart`、`lib/services/fetch_subtitles.dart`（3 處）、`lib/services/fetch_watch_order.dart` |
| 本機種子伺服器 | `lib/services/torrent_server.dart`（`localhost`） |
| 動畫影片解析器 | `lib/services/anime_extractors/` 底下 16 個檔案 |
| 圖片載入的重試 | `lib/services/http/custom_extended_image_provider.dart`：先用 rhttp，**狀態碼不是 200 才改用 `IOClient` 重試一次** |

### 擴充程式也能指定

`reqcopyWith` 是擴充程式傳進來的：JS 擴充的 `http_*` 訊息（`lib/eval/javascript/http.dart`）、Dart 擴充的 `Client(source, json)`（`lib/eval/dart/bridge/http.dart`）。擴充庫在另一個倉庫，這次沒有盤點哪些擴充用到它，移除這個選項前要先查過。

### 與這個選項無關、一定是 Dart client 的地方

- `MClient.plain()`／`plainGet`／`plainPost`／`plainHead`：本機 loopback bridge、第三方 API、GitHub 下載，刻意不帶 Cookie 和 UA，用 `http.Client()`（也就是 `IOClient`）。
- `lib/services/http/doh/doh_resolver.dart`：DoH 查詢本身用 `HttpClient`，避免「要解析 DoH 伺服器又要先經過 DoH」的循環。
- `MHttpClient` 解 Cloudflare 挑戰時呼叫本機 `/resolve_cf` 的 `http.post`。

這些不會因為移除 `useDartHttpClient` 而消失。所以即使內部全部搬到 rhttp，`package:http` 的 `IOClient` 仍然會留在專案裡。

## 兩條路徑的差異

| 項目 | rhttp（預設） | `IOClient`（`useDartHttpClient`） |
| --- | --- | --- |
| TLS 憑證驗證 | **關閉**：`_defaultSettings` 的 `verifyCertificates` 預設 `false`，Rust 端因此呼叫 `danger_accept_invalid_certs(true)`（`rust/src/api/rhttp/client.rs`） | 開啟，用系統的根憑證 |
| 根憑證 | 內建 webpki roots（不讀系統或使用者安裝的憑證） | 系統憑證庫 |
| DoH／自訂 DNS | 有（`dnsSettings`） | 有（#64 起：`MClient.dartClient()` 依 DNS 設定改用 `createDnsHttpClient()`；走代理時仍由代理解析目標主機） |
| HTTP/2、brotli | 有 | 只有 HTTP/1.1、gzip |
| 代理 | `reqcopyWith["noProxy"]` 可關閉；預設依 reqwest 的行為 | `HttpClient.findProxyFromEnvironment`（讀 `http_proxy` 等環境變數）；`noProxy` 被忽略 |
| 逾時 | `reqcopyWith["timeout"]`、`connectTimeout` | 被忽略，沒有逾時 |
| TLS 指紋 | Rust rustls | Dart BoringSSL；部分 CDN／WAF 只放行其中一種，圖片重試靠的就是這點 |
| 執行緒 | worker 和下載 isolate 都要先 `RustLib.init()`（已經有做） | 不需要 |

`verifyCertificates: false` 是上游從 2024 年改用 rhttp 起的預設（`b10c3f3a`），推測是為了相容憑證有問題的來源，但沒有留下說明。

## 為什麼不能直接移除

1. **擴充程式的相容性**：擴充可以傳 `useDartHttpClient`，直接拿掉會讓這些擴充改走 rhttp，TLS 指紋、DNS、驗證行為都會跟著變。
2. **圖片重試**：rhttp 拿到非 200 時改用 `IOClient`，是在處理只認某一種 TLS 指紋的伺服器。拿掉後這類圖片會直接失敗。
3. **安全性**：追蹤服務、同步伺服器、GitHub API 都會帶 token，目前靠 `IOClient` 驗證憑證。rhttp 預設不驗證，搬過去會讓 token 暴露在中間人攻擊下。
4. **rhttp 建立失敗時的後備**：雖然少見，但沒有它請求會直接失敗。

## 建議

依序開 3 個 issue：

1. **rhttp 預設驗證憑證**（安全性，優先；已於 #63 完成，下載與字幕搜尋寫死的 `false` 也一併移除）：把 `_defaultSettings` 的 `verifyCertificates` 預設改成 `true`，擴充可以用 `reqcopyWith["verifyCertificates"] = false` 自己關掉。要先評估：哪些來源的憑證有問題、內建 webpki roots 會不會讓使用者自己安裝的憑證（公司代理、自架服務）失效。需要實機確認來源瀏覽、圖片、下載。
2. **`IOClient` 也套用 DoH**（已於 #64 完成，見 `lib/services/http/dns_http_client.dart`）：給 `defaultClient` 的 `HttpClient` 設 `connectionFactory`，先用 `DoHResolver` 解析，再對 IP 開 socket。HTTPS 要自己用 `SecureSocket.secure(socket, host: 原主機名稱)` 升級，SNI 和憑證檢查才會對（直連時 `HttpClient` 會把 `connectionFactory` 回傳的 socket 直接當成已加密的連線）。這樣不搬呼叫端，DoH 就能涵蓋擴充來源清單、追蹤服務與更新檢查。
3. **內部呼叫端逐一搬到 rhttp**（第 1 項完成後才做）：先搬追蹤服務、同步、更新檢查這類不在意 TLS 指紋的；動畫影片解析器和圖片重試維持 `IOClient`，除非實測確認 rhttp 也能用。

`useDartHttpClient` 選項和 `defaultClient` 保留。#8 的完成條件「移除 `http_interceptor`」由 PR #62 處理；`IOClient` 的部分以這份文件作為「為什麼要留」的說明。
