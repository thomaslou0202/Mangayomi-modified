# 看圖實作盤點：photo_view／extended_image／自製 subsampling

> **更新（#60）**：`photo_view` 已移除。三個預覽對話框改用 `ZoomableImage`（`InteractiveViewer`），雙頁模式改用 `InteractiveViewer` 加 `SpreadZoomController`（`lib/modules/manga/reader/utils/spread_zoom_controller.dart`）。下面 photo_view 的段落是當時的現況。
>
> 來源：issue #27（父 issue #7）。依 `b8e011ca`（2026-12-08 的 `main`）盤點，只整理現況與可收斂的方向，**沒有改任何程式**。實際移除套件與實機確認屬於 #7 的 manual 部分。

## 一句話結論

- **自製 subsampling（SSIV）是漫畫閱讀器的主體**，唯一做大圖分塊，不可取代。
- **photo_view** 只剩兩種用途：三個「點開看單張圖」的預覽對話框，以及雙頁模式的縮放平移。前者可直接換成 Flutter 內建 `InteractiveViewer`；後者要另外寫，需實機測。
- **extended_image** 的 widget 層幾乎沒用到（只當有錯誤畫面的 `Image`）；真正依賴的是 `extended_image_library` 的私有 API（`src/` 下的檔案）——自製的網路圖片 provider 掛在它的型別上。網路、磁碟快取、重試其實全是自己寫的，套件只提供型別外殼。

## 依賴

| 套件 | 宣告 | 版本（`pubspec.lock`） | 引入方式 |
| --- | --- | --- | --- |
| `photo_view` | `pubspec.yaml` 直接依賴 `^0.15.0` | 0.15.0 | 公開 API |
| `extended_image` | ~~`pubspec.yaml` 直接依賴 `^10.1.0`~~ 已移除（#58） | — | `cached_network.dart` 改用 Flutter `Image`＋自寫的 `BytesResizeImage`（`lib/utils/bytes_resize_image.dart`） |
| `extended_image_library` | ~~直接依賴 `^5.0.1`~~ 已移除（#59） | — | provider 改成直接繼承 `ImageProvider<CustomExtendedNetworkImageProvider>`；`keyToMd5` 與快取檔名算法移到 `lib/utils/image_cache_key.dart` |
| 自製 SSIV | `lib/modules/manga/reader/subsampling_scale_image_view/`（約 3,400 行）+ `lib/ffi/image_decoder.cpp` | — | — |

## 各自在哪些檔案

### photo_view

| 檔案 | 用到的東西 | 用途 |
| --- | --- | --- |
| `lib/modules/manga/detail/widgets/manga_cover_viewer.dart` | `PhotoViewGallery.builder`（`itemCount: 1`）、`PhotoViewComputedScale` | 詳細頁點封面看大圖 |
| `lib/modules/manga/detail/widgets/chapter_list_tile_widget.dart` | 同上（`itemCount: 1`，`maxScale: 2.0`） | 章節縮圖點開預覽 |
| `lib/modules/manga/detail/widgets/watch_order_screen.dart` | 同上（`itemCount: 1`） | 觀看順序頁封面預覽 |
| `lib/modules/manga/reader/widgets/double_page_view.dart` | `PhotoView.customChild`、`PhotoViewController`、`PhotoViewScaleStateController`、`PhotoViewGestureDetectorScope` | 雙頁（跨頁）模式：把兩張 `ImageViewVertical` 包成一個可縮放平移的區塊，含雙擊縮放動畫 |
| `lib/modules/manga/reader/widgets/reader_page_content.dart` | `PhotoViewController`（callback 型別） | 把雙頁的 controller 回報給閱讀器 |
| `lib/modules/manga/reader/mixins/reader_zoom_control.dart` | `Map<int, PhotoViewController> doublePageControllers` | 鍵盤／按鈕縮放時操作雙頁 controller |
| `lib/modules/manga/reader/utils/double_page_zoom_pan.dart` | `PhotoViewController` | 雙頁放大後的平移動畫與翻頁判斷 |

三個預覽都是 `PhotoViewGallery` 只放一張圖，沒用到 gallery 的換頁功能。

### extended_image／extended_image_library

| 檔案 | 用到的東西 | 用途 |
| --- | --- | --- |
| `lib/services/http/custom_extended_image_provider.dart` | ~~`ExtendedImageProvider` mixin、`ExtendedNetworkImageProvider` 介面、`platform.dart`（`keyToMd5`）~~ #59 起不再依賴 | `CustomExtendedNetworkImageProvider`：全 App 網路圖片的 provider。實作都是自己的：`MClient` 下載（含 Cloudflare、標頭）、磁碟快取（依資料夾 `cacheimagecover`／`cacheimagemanga`、`cacheMaxAge`）、500 MB LRU 清理、同一網址併發去重、重試退避、失敗冷卻、data URI、iOS AVIF 備援 |
| `lib/modules/widgets/custom_extended_image_provider.dart` | 只是 re-export 上面那個檔 | 讓 `lib/modules` 的舊 import 路徑繼續可用 |
| `lib/utils/cached_network.dart` | `ExtendedImage`（`mode: ExtendedImageMode.none`）、`ExtendedResizeImage`（依 `maxBytes` 降採樣）、`ExtendedNetworkImageProvider` | `coverProvider()`（12 個檔案用，縮圖封面）、`cachedNetworkImage()`（5 個檔案）、`cachedCompressedNetworkImage()`（2 個檔案） |
| `lib/modules/browse/sources/widgets/source_list_tile.dart` | 經 `cachedNetworkImage(useCustomNetworkImage: false)` 用到原版 `ExtendedNetworkImageProvider` | 來源圖示；全 App 唯一不走 `MClient` 的網路圖片 |
| `lib/utils/extensions/others.dart` | `CustomExtendedNetworkImageProvider` | `UChapDataPreload.getImageProvider()`：閱讀器網路頁面的 provider（`cacheimagemanga`，快取 7 天） |
| `lib/modules/manga/reader/mixins/reader_prefetch_mixin.dart` | `CustomExtendedNetworkImageProvider.getNetworkImageData()` | 預先把後面的頁面下載進磁碟快取 |
| `lib/modules/manga/detail/widgets/manga_info_header.dart`、`watch_order_screen.dart`、`chapter_list_tile_widget.dart`、`lib/modules/novel/widgets/novel_html_content.dart`、`lib/modules/anime/widgets/search_subtitles.dart` | `CustomExtendedNetworkImageProvider` | 詳細頁大封面、預覽、小說內文插圖、字幕搜尋的海報 |

`ExtendedImage` 的手勢／編輯模式（`ExtendedImageMode.gesture`、`editor`）沒有任何地方用。

### 自製 subsampling（`lib/modules/manga/reader/subsampling_scale_image_view/`）

| 檔案 | 用途 |
| --- | --- |
| `src/subsampling_scale_image_view.dart`（+ `part` `subsampling_pan.dart`） | `SubsamplingScaleImageView` 與 controller：單頁模式的縮放、平移、雙擊／QuickScale、最小縮放類型（fitWidth、smartFit…）、旋轉、裁白邊、翻頁手勢轉交（`page_pan_forwarding.dart`、`row_pan.dart`） |
| `src/tiling_engine.dart` | 依縮放倍率切 tile、決定 sampleSize、只解碼可見 tile、釋放看不到的 tile |
| `src/ffi_image_decoder.dart` | 經 `lib/ffi/image_decoder.cpp` 在 isolate 解碼「圖檔的某個區域」與讀尺寸，可取消、可裁白邊 |
| `src/subsampling_image_painter.dart`、`coordinate_transformer.dart` | 畫底圖與 tile、螢幕／原圖座標換算 |
| `src/subsampling_image_resolver.dart` | 找圖檔在磁碟上的路徑（快取資料夾、下載檔）；找不到就經 `ImageStream` 拿到位元組再寫成暫存檔 |
| `src/min_subsampling_image_view.dart` | `MinSubsamplingImage`：**不分塊**的精簡版。用 FFI 一次解碼整張（`sampleSize = 1`），支援裁白邊、長圖切片（`srcRect`）、旋轉；本身不處理縮放 |
| `src/subsampling_types.dart` | `LoadState`、`SubsamplingImageState`：照抄 extended_image 的介面，但已是獨立型別，不依賴套件 |

使用者：

- `image_view_paged.dart`：單頁（左右翻頁）模式，非動圖用 `SubsamplingScaleImageView`；GIF 改用 Flutter `Image`。
- `image_view_vertical.dart`：連續（垂直／webtoon）模式與雙頁模式的每一張圖都用 `MinSubsamplingImage`。
- `reader_view.dart`、`reader_page_content.dart`、`reader_zoom_control.dart`、`reader_input_and_mode_mixin.dart`、`double_page_view.dart`：建立或操作 controller。

另外，**webtoon 模式的縮放是第四套**：`image_view_webtoon.dart` 用自訂的 `WebtoonScaleGestureRecognizer` 加 `Matrix4` 縮放整個列表，三個套件都沒參與。

## 用途對照表

✅ 主要負責　◐ 有用到但很少　— 沒用到

| 功能 | photo_view | extended_image（widget） | extended_image_library | 自製 SSIV／MinSubsampling | 可否取代 |
| --- | --- | --- | --- | --- | --- |
| 單頁閱讀縮放／平移／雙擊 | — | — | — | ✅ SSIV | 不可，核心 |
| 雙頁模式縮放／平移／雙擊 | ✅ | — | — | — | **可**：改用 `InteractiveViewer` + `TransformationController`，或把雙頁也交給 SSIV 的手勢；要重寫 `double_page_zoom_pan.dart` 的平移翻頁邏輯，需實機測 |
| 預覽對話框縮放（3 處） | ✅ | — | — | — | **可，最容易**：Flutter 內建 `InteractiveViewer` 就夠（只有一張圖、`maxScale` 2 倍） |
| webtoon 縮放 | — | — | — | — | 自寫 `Matrix4`，不在本次範圍 |
| 手勢協調（與翻頁 PageView 搶手勢） | ✅ `PhotoViewGestureDetectorScope`（雙頁） | — | — | ✅ `page_pan_forwarding` | 雙頁換掉 photo_view 時要一起處理 |
| 網路下載 | — | — | ◐ 只提供介面 | — | 下載本來就是 `MClient`，**可**改成自己的 `ImageProvider<自訂 key>`，去掉私有 API |
| 磁碟快取（含 LRU、過期） | — | — | ◐ 只提供 `keyToMd5` | ◐ resolver 讀同一個資料夾 | 同上，邏輯已是自己的 |
| 記憶體快取 | — | ◐ `clearMemoryCacheWhenDispose` | ◐ `imageCacheName` | — | Flutter `imageCache` 本來就在做，**可** |
| 縮圖降採樣 | — | ✅ `ExtendedResizeImage`（依 bytes） | — | — | **可，但要寫**：Flutter `ResizeImage` 只吃寬高，要依顯示尺寸算 `cacheWidth`，或自寫一個依 bytes 的包裝 |
| 載入中／失敗畫面 | — | ✅ `loadStateChanged`、`handleLoadingProgress` | — | ✅ 自己的 `LoadState` | **可**：Flutter `Image` 的 `loadingBuilder`／`errorBuilder` |
| 大圖分塊（tile） | — | — | — | ✅ `tiling_engine` + FFI | 不可，只有這套有 |
| 原生解碼、裁白邊、長圖切片 | — | — | — | ✅ | 不可 |
| 動圖（GIF） | — | — | — | — | 用 Flutter `Image` |

## 建議的收斂順序（給 #7 參考）

1. **預覽對話框改 `InteractiveViewer`**（3 個檔案，邏輯簡單）。
2. **`cached_network.dart` 改用 Flutter `Image`** 加 `errorBuilder`；`ExtendedResizeImage` 換成依尺寸的 `ResizeImage` 或自寫包裝；來源圖示改走 `CustomExtendedNetworkImageProvider`（順便讓它也吃 DoH／Cookie 設定）。做完 `extended_image` 就可以從 `pubspec.yaml` 拿掉。
3. **`CustomExtendedNetworkImageProvider` 脫離 `extended_image_library`**：改成繼承 `ImageProvider<自己的 key>`，自己放 `keyToMd5`。這步之後 `extended_image_library` 也不再需要，順便消掉私有 API 的升級風險。要注意 `==`／`hashCode` 與 `obtainKey` 的行為不能變，否則 `imageCache` 會失效或重複解碼。（#59 已完成）
4. **雙頁模式換掉 photo_view**：工作量最大、最需要實機測（觸控、滑鼠滾輪、鍵盤縮放、放大後平移到邊緣翻頁）。做完 `photo_view` 才能移除。

## 盤點時順便發現（未修改）

- **快取檔名的算法有三份，而且不完全一致**：provider 寫檔用 `keyToMd5(normalizeCacheUrl(url))`（網址先 `trim()`，本機 `127.0.0.1:<port>/image/...` 會去掉 port），但 `others.dart` 的 `_getCachedImageFile()` 和 `subsampling_image_resolver.dart` 的 `findCachedImageFile()` 都直接 md5 原始網址。一般網址結果相同；但走本機 loopback 圖片伺服器（`http://127.0.0.1:<port>/image/...`）時，兩邊都找不到剛下載的快取檔：SSIV 會退回「把解碼後的圖重新編碼成 PNG 暫存檔」的慢路徑，`getImageBytes` 會多等 3 秒再失敗。`_getCachedImageFile()` 另外沒有 `trim()`，網址前後有空白時也會對不上（resolver 拿的是 provider 已 trim 的網址，不受影響）。收斂第 3 步時可以一起統一成同一個函式。（#59 已處理：三處都改用 `imageCacheFileName()`。）
- `keyToMd5` 同時存在於 `extended_image_library/src/platform.dart` 和 `lib/utils/extensions/others.dart`，`subsampling_image_resolver.dart` 另有一份 `md5HashString`，三者實作相同。（#59 已合併成 `lib/utils/image_cache_key.dart` 的一份。）
