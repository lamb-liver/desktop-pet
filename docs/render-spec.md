# 渲染規格

動作補渲的優先順序、關鍵幀、參考動畫與真人動捕見[動作銜接與補渲製作單](motion-transitions.md)。

這份只記規格，不含模型檔。日常編譯不需要原模型。下列 0.5.16 的鏡頭和比例為內建德蕾琪娜的歷史來源規格，不是所有角色的限制。

原渲染工程及模型由維護者在本機獨立保管。不要提交來源工程、第三方 MMD 模型壓縮檔、骨架、動作檔或貼圖；本倉庫與發行包只保留渲染成品及必要角色資訊。

輸出工具套件名 `dereqina-pose-export` 0.5.16。相依：three 0.167.1、esbuild 0.25.12、fflate 0.8.2。`bake.sh` 先跑 `node src/build.mjs`，再跑 `node inspect.mjs <in> export <out>`。

## 渲染器

- three.js `WebGLRenderer`：`alpha: true`、`preserveDrawingBuffer: true`、`antialias: true`
- 材質貼圖：`emissive *= 0.06`

## 鏡頭

`OrthographicCamera`，near 為 `.001`。

`fit()`：

- `mid` 是模型包圍盒中心，`model.position -= mid`
- `frame = max(extent.y/0.935, extent.x*13/12/0.91, extent.z*13/12/0.91)`
- left/right = `∓frame*6/13`，top/bottom = `±frame/2`，比例 12:13
- `camera.position.z = 2*frame`，`far = 5*frame`

匯出使用 zoom（scale）100%、pan 0。模型依各動作的 yaw 角度旋轉。

## 燈光

- `HemisphereLight(0xf7f9ff, 0xefe2df, 1.05)`
- 主光 `DirectionalLight` `0xfffaf6`，強度 1.58，位置 `(-4, 8, 7)`
- 輪廓光 `DirectionalLight` `0xe8f0ff`，強度 0.85，位置 `(5, 3, -4)`

## 比例

`rigScale` 是左右兩側 `(足.worldY − 足首.worldY)/8` 的平均。結果落在 `(0.15, 6)` 才採用，否則用 1。

## v1.0.0 本體比例與跨角色輸出

每個角色維持自身清單原生畫布及同一動作系列的鏡頭／遮罩規格；不把寬翼強制壓入 12:13。選填 `character.json/bodyScale` 記錄站立本體頭頂、腳底和身高。站姿第 0 格與遮罩需吻合腳底錨點，其他動作仍共享同一縮放倍率；不得各自縮小姿勢。一般大小 144 的三角色校準目標約為 145、161.57、172.96 pt，原圖畫布可因翅膀／服飾較寬。

蕾米埃爾 v1.0.0 候選局部皮膚厚度在渲染專案內調整：手掌／指節約 +8%、前臂 +6%、上臂 +4%，腕肩與飾品附近平滑漸縮，骨長／關節錨點／原模型檔不變。為避免片段間比例跳變，需以一致參數渲染全套；檢查手髮、手腿、手與飾品接觸，保留坐姿及走路足底。僅輸出影格與必要資料。

將素材輸出為 PNG、raw deflate 遮罩與 manifest；檢查透明邊界、足底、窗沿座位、坐起頭髮手臂、風／懸吊各組和循環首尾。修改任何影格或遮罩後重跑整包驗證；若釋放校準來源變動，必須重新產生相應校準並保留完整性核對。

## 影格包（德蕾琪娜歷史規格）

- schema `dereqina-3d-pack-v1`
- fps 15，canonicalPt 144，sizesPt `[108, 144, 216]`
- 影格 288×312，也就是 144 pt 的 2 倍，比例 12:13
- 遮罩 144×156，alpha 以 raw deflate、level 6 壓縮
- alphaThreshold 24
- 第 i 格取樣在 `t = i/15`。`wind` 用 `i%24`
- 取樣器內部 30 fps，物理步進 60 Hz，子步在 `(f−0.5)/fps` 與 `f/fps`

## 錨點

- `footYFrac = max(0.005, (156−1−idle maxY)/156)`
- 座位：`y = bbox.min.y+(4.82+offset*0.16)*rigScale`，`z = −4.13*rigScale`，尺寸 `8.5×0.42×5.1 * rigScale`
- `seatYFrac` 由座面頂 `bbox.min.y+(4.82+0.21)*rigScale` 算出：`ndcY=(seatTopWorld−cam.y)/cam.top`，再 `clamp((ndcY+1)/2, 0.08, 0.65)`
- `sitXFrac` 預設 0.48

德蕾琪娜內建清單是 `footYFrac` 0.0321、`seatYFrac` 0.3158、`sitXFrac` 0.48。

## 0.5.16 核心動作

| id | vmd | yaw | loop | seated |
| --- | --- | --- | --- | --- |
| idle | idle | 0 | 是 | 否 |
| start | start | −90 | 否 | 否 |
| walk | walk | −90 | 是 | 否 |
| stop | stop | −90 | 否 | 否 |
| stretch | stretch | 0 | 否 | 否 |
| tuck | tuck | 15 | 否 | 否 |
| look | look | 0 | 否 | 否 |
| greeting | greeting | 0 | 否 | 否 |
| drowsy | drowsy | 0 | 是 | 否 |
| sit | sit | 35 | 否 | 是 |
| perch | perch | 35 | 是 | 是 |
| rise | rise | 35 | 否 | 是 |

上述為德蕾琪娜的原始核心動作；實際載入以當前有效 manifest 為準。v1.0.0 將曾被覆寫的四段生效影格歸入唯一來源。

## 0.5.16 之後才出現在倉庫裡的動作

這些在 `macos/Extras/manifest.json`。原始渲染設定這次沒有從擁有者工具重新核對，標成來源設定未知，先以清單為準：

| id | 清單裡的 yaw | loop | seated |
| --- | --- | --- | --- |
| gaze | 0 | 否 | 否 |
| wriggle | 0 | 是 | 否 |
| nuzzle | 0 | 否 | 否 |
| rightstart | 90 | 否 | 否 |
| rightwalk | 90 | 是 | 否 |
| rightstop | 90 | 否 | 否 |
| settle | 35 | 否 | 是 |
| flight | 35 | 否 | 是 |
| breath | 0 | 否 | 否 |
| swing | 35 | 是 | 是 |
| seatpat | 35 | 否 | 是 |
| boot | 0 | 否 | 否 |
| wind | 0 | 否 | 否 |
| leftboot | 0 | 否 | 否 |
| tilt | 0 | 否 | 否 |
| seattilt | 35 | 否 | 是 |
| twirl | 0 | 否 | 否 |

歷史上 `Extras` 有 `start`、`stop`、`stretch`、`greeting` 來覆寫核心包。v1.0.0 已把四段原先實際生效的位元組歸入 `macos/pack`，不再各存一份。重繪先跑 `tools/character-export/audit_effective_pack.py` 確認有效來源。
