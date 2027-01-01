# 角色包

從 0.11.0 起可在設定選取或拖入一個 ZIP。使用單一最上層角色目錄，含 `character.json`、明確且非保留的 ID、`manifest.json` 和完整素材。目錄外可放 `README.txt` 與 `NOTICE.txt`。發行版取自說明中的「適用於桌寵 v版本號」，未標示時顯示未知，明示不同版本時拒絕。

支援標準 ZIP32 的儲存與 Deflate，最多 8192 項，壓縮檔 256 MiB、單檔 32 MiB、總解壓量 512 MiB。路徑只用英數、點、底線、連字號與目錄分隔符號，不接受隱藏檔、連結、加密或分卷。檔案可用 png、deflate、json、txt。匯入前會驗證資料，確認同 ID 更新後舊包保存在 `packs/.backup-*`。自訂台詞仍依 ID 獨立保存。非標準 ZIP 可沿用手動資料夾流程。

v1.0.0 內建德蕾琪娜，另配布菲歐妮（`phoenix-fantasy`）與蕾米埃爾（`remielle-shadow-pool`）兩個 ZIP。單視窗一次只載入一個角色包。把資料夾放進角色包目錄後，從選單「角色包」切換即可。

先看[同版發行說明](https://github.com/lamb-liver/desktop-pet/releases)。程式與角色包應配套使用。若已有同 ID 舊包，退出程式後先將舊資料夾完整備份至掃描目錄外，避免混用不同版本的影格和遮罩。

## 放置路徑

| 平台 | 目錄 |
| --- | --- |
| macOS | `~/Library/Application Support/Dereqina3D/packs/` |
| Linux | `~/.local/share/dereqina-pet/packs/`（可用 `XDG_DATA_HOME`） |
| Windows | `%APPDATA%\DereqinaPet\packs\` |

選單「角色包 → 打開角色包資料夾」會打開上述目錄。每個子資料夾是一個角色包。

內建角色是德蕾琪娜，不必放進這個目錄。

## 資料夾結構

```
packs/my-character/
  manifest.json
  character.json      （可選）
  dialogue.json       （可選）
  frames/<clip>/000.png
  masks/<clip>.deflate
  Extras/             （可選，額外交互動畫）
```

手動載入資料夾時可缺少角色 metadata；ZIP 匯入則必須提供 `character.json` 與明確 ID。

必要動作：`idle`、`walk`、`start`、`stop`、`sit`、`perch`、`rise`、`greeting`、`tuck`、`drowsy`、`look`、`stretch`。

右行動作 `rightstart`、`rightwalk`、`rightstop` 齊全才使用原生右行。少任何一段就整組鏡像左行，與有無 `wriggle` 或 `nuzzle` 無關。其他互動動作如 `wind`、`swing`、`nuzzle`、`seatpat`、`gaze`／`breath` 依實際提供的片段啟用，不因為某個角色 ID 或一段動作存在就假設其他片段也存在。

外部角色只會讀自己的 `Extras/manifest.json`；不會因為清單相同而借用內建素材。同名時舊外部包仍以 base 為準，但會顯示未使用的 Extras 片段；正式發行包禁止重複 ID 或未引用檔案。內建 `pack` 和同批隨附 `Extras` 各有唯一片段來源，只有明確配對的舊版內建清單可沿用原先覆寫。

`release-pose.json` 校準與實際生效影格及遮罩綁定；失效會安全退回原放手動畫並提示，而非使用舊數值。Extras 中的重複座標欄位必須與主包一致。`file` 是歷史渲染來源標記，實際播放使用 `frameFiles` 與 `maskFile`；`physicsMode`、`sizesPt` 保留給舊包識別，不覆寫全域大小選擇。

## manifest.json

沿用 `dereqina-3d-pack-v1`。

- `frameWidth`、`frameHeight`：正整數，範圍 1–2048。不再要求 12:13。
- `maskWidth`、`maskHeight`：正整數，且不可大於對應影格邊長。
- 每個 clip 的 `width`／`height`／`maskWidth`／`maskHeight` 必須與清單一致。
- PNG 尺寸必須等於該 clip 的寬高。
- 遮罩是無 zlib 檔頭的 deflate，長度必須是 `frames × maskWidth × maskHeight`，且每格不可全透明。
- `fps` 1–120。`footYFrac`、`sitXFrac` 在 0–1，`seatYFrac` 在 0–0.88。

德蕾琪娜內建包仍是 288×312。蕾米埃爾配布包是 768×648，需桌寵 v1.1.0。縮放與角色本體校準使用下方的獨立 `character.json`，不需改動畫清單。

### 拖曳與放手（開發中）

- `wind` 和 `wriggle` 可分別提供。只有 `wind` 時，風停後回到包內的 `idle`。只有 `nuzzle` 不會啟用懸吊動作。
- 可在 `manifest.json` 的 `wind` 片段內設定 `windGroups`。填 `1` 時整段循環，填 `10` 時依原有八種水平反應與兩種垂直反應分成十組等長影格。每組按片段自己的 `fps` 播放。省略時，既有 240 格沿用十組，其他長度預設單組。十組模式的總格數必須能被 10 整除。
- 從懸吊或迎風放手坐下時，`settle` 依自己的格數和 `fps` 覆蓋 `sit` 開頭，最晚在離開坐下狀態時結束。高處放手的 `flight` 仍與落地時間同步。
- 選用的 `release-pose.json` 第 1 版只適用於 15 fps、`wriggle` 24 格、`wind` 十組共 240 格、`settle` 9 格且素材摘要相符的組合。其他組合可選用第 2 版：wriggle / wind 陣列依實際片段格數（最多各 600 格，缺少該片段時給空陣列），settle 必須非循環且至少 200ms。摘要照 wriggle、wind、settle 的順序計算，略過不存在的 held 片段。無有效校準則直接播放原片段。

## character.json

缺檔或壞檔時，使用德蕾琪娜預設點擊區。

舊格式繼續有效：

```json
{
  "id": "dereqina",
  "label": "德蕾琪娜",
  "hitZones": {
    "standHeadY": 0.765,
    "seatHeadY": 0.57,
    "standBeretY": 0.80,
    "seatBeretY": 0.63,
    "standShoeY": 0.28,
    "seatShoeY": 0.30,
    "shoulderY": 0.42,
    "shoulderX": 0.089
  }
}
```

新格式可寫顯示資訊與點擊區。`name` 缺省時用 `label`，兩者都沒有時顯示資料夾名稱。

- 新包建議用 1 至 64 個小寫英文字母、數字、底線或連字號作為 `id`。顯示名稱和資料夾可用中文，例如 `packs/方塊貓/character.json` 可填 `"id": "squarecat"`。
- 既有大寫英文字母會保留。選單把 `Cat` 和 `cat` 視為衝突，避免在不分大小寫的磁碟共用台詞。兩包都會標明衝突的資料夾，排除衝突再開選單即可。
- `dereqina` 保留給內建角色。未提供 ID 的舊包，以及上例只有舊式 `hitZones`、沿用 `dereqina` 的外部包，以完整資料夾名稱識別。若名稱不符合 ID 規則，請在 `character.json` 明確指定有效 ID。程式不會刪字湊成新 ID，也不會搬移舊資料。

```json
{
  "id": "my-character",
  "name": "我的角色",
  "version": "1.0",
  "zones": [
    {
      "name": "head",
      "standMinY": 0.76,
      "standMaxY": 1.0,
      "seatMinY": 0.57,
      "seatMaxY": 1.0,
      "action": "headPat",
      "dialogue": "head"
    }
  ]
}
```

座標是相對角色視窗的比例，原點在左下。橫向範圍用 `minX`、`maxX`，預設為 0 到 1。自 0.10.6 起，坐姿可另設 `seatMinX`、`seatMaxX`，省略的欄位沿用原橫向範圍。重疊區域依陣列順序取第一個命中項。`action` 用 `headPat` 或 `click`。`dialogue` 是台詞鍵，對應 `dialogue.json` 或使用者台詞檔的事件名。

### 本體身高（選填 `bodyScale`）

v1.0.0 新角色在 `character.json` 加入下列欄位即可使用本體身高縮放，不需要修改程式或重畫翅膀：

```json
"bodyScale": { "heightCm": 167, "crownX": 383, "crownY": 129, "soleX": 356, "soleY": 624 }
```

- `heightCm` 為本體站高（20–350 cm）；`crownX/Y`、`soleX/Y` 為 `idle` 第 0 格原圖左上原點的像素座標，頭頂不含裝飾或翅膀，腳底與清單的 `footYFrac` 一致。需有對應非透明遮罩；頭到鞋底垂直距離至少為原圖高度 15%，鞋底與 `footYFrac` 的換算誤差不得超過 2 px；標準大小校準後的畫布寬高都應介於 16～512 邏輯 pt。
- 一般大小 144 時，以 140 cm 對應約 145 pt 本體站高，按身高比例及使用者大小設定縮放；畫布寬高從相同倍率計算，翅膀、尾巴及透明留白不再決定本體高度。DPI 僅改實體像素；動畫全程沿用同一倍率。
- 未配置 `bodyScale` 的既有角色包保持原本的畫布寬度縮放。配置不合法則拒絕載入，保留原角色；不是悄悄縮放錯誤。
- 實際畫布必須在匯入容量及像素預算內；原版、Extras 及釋放姿勢校準的資料完整性檢查均保留。若為了留白而重新輸出影格，須同時調整 manifest 錨點、點擊區及遮罩，而不是僅改畫布尺寸。

### 走路校準（選填 `walkSourceSpeedPxPerSecond`）

已量測接地步態的新角色可在 `character.json` 的頂層宣告原圖水平方向步速（px/s），例如 `"walkSourceSpeedPxPerSecond": 269.8669`。必須是有限正數，且不大於 `4 × frameWidth`。蕾米埃爾 768×648 包需桌寵 v1.1.0；v1.0.1 會拒絕超過 3 億像素的角色包。播放時按實際視窗寬與來源畫布寬換算位移，避免寬翼、留白或大小設定造成步態滑移。未設定沿用原走路規則，不能用角色 ID 代替量測。
- 新角色若提供有效 `bodyScale` 或量測步速，走路位移跟隨實際來源影格時鐘；起步、收步的距離依各自時長計算，不能假設一律 15 FPS。既有精確素材接觸曲線仍優先使用，其他現代角色以通用同步路徑播放；未校準舊角色包沿用歷史規則。

## dialogue.json

已啟用且有效的自訂台詞優先，否則使用該包的預設台詞。外部角色包沒有可用台詞時保持安靜。德蕾琪娜的內建台詞只供內建角色使用。

例如把上例的 `name` 和 `dialogue` 都改成 `hat`，保留 `action` 為 `headPat`，就能用摸頭反應搭配 `hat|*|帽子專用句`。無預設台詞時，第一次開啟的空白範本會以註解列出 `general` 與該包的區域事件。

可用下面任一寫法：

```json
{
  "head": ["你好"],
  "general": ["我在這裡"]
}
```

```json
{
  "lines": [
    {"event": "head", "period": "*", "text": "你好"}
  ]
}
```

`period` 可為 `*`、`morning`、`day`、`evening`、`night`。單句最長 96 位元組。為了三平台與自訂文字檔可往返，事件及台詞不得含分隔符 `|`、控制字元或換行（含 Unicode 分行字元）；不合法的預設句會略過。

v1.0.0 支援選填 `_delivery` 規則（`version: 1`）：`chance` 為各事件 0–100 的發言機率，`specialPercent` 控制符合時段及冷卻的特殊句，`oncePerPhase` 讓同一次抓取的掙動及長抓各只嘗試一次。句子在物件寫法中可用 `special: true` 標記。未配置時沿用舊規則；自訂文字檔優先，不附帶預設的發言抽選設定。功能提醒仍按其獨立事件處理。既有角色不指定時沿用原規則，請以所安裝版本的標籤為準。

## 自訂台詞

每行依序為 `事件|時段|台詞`（UTF-8），行首 `#` 為註解。台詞每句最多 96 位元組、整份檔案 64 KiB；不能含半形直線、控制字元或換行。

- 部位與動作：`beret`、`face`（點臉）、`head`、`shoulder`、`coat`、`leftShoe`、`rightShoe`、`shoe`、`wing`（蕾米埃爾翼部）、`pat`、`lift`、`struggle`、`hold`、`drop`、`perch`、`repeat`。
- 問候與提醒：`morning`、`return`、`rest`、`water`、`zzzBattery`、`full`。一般備用句 `general`，左右靴共用 `shoe`。角色實際事件以同版內建或包內資訊為準。
- 時段：`*` 不限、`morning` 06:00–10:59、`day` 11:00–17:59、`evening` 18:00–22:59、`night` 23:00–05:59。

內建角色台詞檔沿用原路徑：macOS `~/Library/Application Support/Dereqina3D/dialogue.txt`、Windows `%APPDATA%\DereqinaPet\dialogue.txt`、Linux `~/.config/dereqina-pet/dialogue.txt`（可用 XDG_CONFIG_HOME）。


第一次開啟自訂台詞時，若角色包未提供預設台詞，範本會依序列出 `general` 和各區域事件。保留所有註解即可保持安靜。開啟已有的檔案不會覆寫內容。

有效的自訂檔會整份取代角色預設。若檔案停用、遺失或格式錯誤，會使用該角色包的預設台詞。格式錯誤時可在角色包選單查看原因，例如「dialogue.txt 第 3 行 · 無效時段」。修正後選「重新載入台詞」。若看到 `dialogue.json` 警告，請檢查包內預設檔並重新選包。

## 偏好

- 目前角色包記在 `pet.activePackId`，預設 `dereqina`。
- 德蕾琪娜繼續使用既有 `pet.*` 鍵、`dialogue.txt` 與 `pet.contacts.v1`。
- 其他角色的自訂台詞在設定目錄的 `characters/<id>/dialogue.txt`，偏好鍵為 `pet.pack.<id>.dialogue.builtin`。

## 驗證

開啟選單只讀 `manifest.json`（上限 2,000,000 位元組）與 `character.json`（上限 20,000 位元組），不讀 PNG 或解壓遮罩。列在選單中的包仍可能缺少必要動作或影格。

選包後會顯示「正在檢查」，目前角色繼續播放。連續選取或切回內建時，只有最後一次選擇能生效。驗證成功才更新勾選、偏好與台詞。失敗時仍使用原角色，可重開角色包選單查看缺少的片段或損毀的相對路徑，例如 `frames/walk/000.png`。補齊檔案後再選一次即可。

啟動時若上次使用的角色包發生下列問題，會退回內建德蕾琪娜，桌寵仍可操作：

- 選用的資料夾被刪除
- 缺少必要動作（例如 `idle`）
- `manifest.json` 或影格／遮罩損壞
- 尺寸為 0 或超過 2048

### 選配接觸步態與放手過渡（v1.0.0）

- `character.json.gaitContact` 可存放 `version: 1`、`speed`（素材像素／秒）、左右各自的 `stride`（9 個 15 fps 累計接觸距離）及 `stop`（11 個累計距離），以及六段起步、步行、收步動畫有效 PNG 與遮罩依序串接的 SHA-256 `sourceDigest`。不依角色 ID 選取；沒有相符校準時走一般步速，舊版已量測素材保留相容路徑。明確 `walkSourceSpeedPxPerSecond` 優先。
- `manifest.json.flightBridges` 是選配陣列，每個來源（`wind` 或 `wriggle`）宣告 `prefixFrames`（1–12，須小於 flight 長度）、有序 `banks`（`flight-bridge-*` 片段名稱）和 `sourceDigest`。各銀行依來源相位連續儲存 prefix 格；總相位須等於來源幀數，畫布、遮罩及 FPS 必須符合 flight。摘要依序串接來源、flight 及各銀行的所有 PNG 與 deflate 遮罩。程式只在放手時讀入當下相位，原 flight 其餘素材保持原樣，不依賴角色名稱。無有效資料或開啟減少動態效果時使用原本過渡。
- 任何素材或步態數據更新後應重新校準並驗證摘要，不能修改摘要掩蓋未重新量測的內容。
