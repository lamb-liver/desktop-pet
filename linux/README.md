# 桌寵 1.0.1 · Linux

C++17、GTK 3、Cairo、Xlib（EWMH）。版本字串 `1.0.1`。與 macOS 共用 `macos/pack` 與 `macos/Extras`。

程式啟動時執行 `gdk_set_allowed_backends("x11")`，只走 X11。Wayland 工作階段必須提供 XWayland；沒有 XWayland 時無法啟動。原生 Wayland 的窗沿、全螢幕與全域快捷鍵不在支援範圍。

系統匣使用 `GtkStatusIcon`。部分桌面環境預設不顯示這類圖示，此時請用角色右鍵或再次執行程式叫出選單與恢復控制。透明視窗需要合成器提供 RGBA visual。

產物未簽章。

## 執行與安裝

上方版本號對應本分支原始碼。由[發行頁](https://github.com/lamb-liver/desktop-pet/releases)下載同版 `desktop-pet-linux-1.0.1.tar.gz` 和 `SHA256SUMS.txt`。若 v1.0.1 尚未公開，請使用 Latest 與該版指南。在下載目錄執行：

```sh
grep 'desktop-pet-linux-1.0.1.tar.gz$' SHA256SUMS.txt | sha256sum -c - && \
  tar -xzf desktop-pet-linux-1.0.1.tar.gz && \
  cd desktop-pet-linux-1.0.1
```

看到 `OK` 才解壓。保留完整目錄中的 `pack`、`Extras`、`fonts`、執行檔與授權說明。從原始碼建置時則在 `linux/` 目錄執行。兩種方式都可以先確認：

```sh
./desktop-pet --version
./desktop-pet
```

也可指定：

```sh
./desktop-pet --pack /path/to/pack --extras /path/to/Extras
```

環境變數 `DEREQINA_PACK` 可覆寫影格包路徑。

如果圖形介面無法啟動，先檢查：

```sh
echo "$DISPLAY"
ldd ./desktop-pet | grep 'not found'
./desktop-pet --self-test --pack ./pack --extras ./Extras
```

在完整發行目錄中執行上述自測時，不需要 X11 桌面；它只檢查程式與內建影格包，不代表 GUI 通過。空的 `DISPLAY` 或「無法開啟 X11 顯示」 代表沒有可用的 X11 顯示，需回到實際的 X11／XWayland 圖形工作階段。若 `ldd` 顯示缺少函式庫，按發行版安裝對應的執行期套件，不需要安裝整套編譯工具。

安裝到使用者目錄（不需 root；兩種方式擇一）：

```sh
./install.sh             # 一般安裝
./install.sh --autostart # 安裝並加入開機啟動
```

安裝位置：

- 程式與影格包：`~/.local/opt/dereqina-pet/`
- 桌面項目：`~/.local/share/applications/dereqina-pet.desktop`
- 圖示：`~/.local/share/icons/hicolor/256x256/apps/dereqina-pet.png`
- `--autostart` 時另寫入 `~/.config/autostart/dereqina-pet.desktop`

`./install.sh` 重新安裝時保留使用者設定、自訂台詞及外部角色包；已存在的自動啟動項目也會保留。若不再需要開機啟動，移除桌寵自己的自動啟動項目（見下方完整移除）。安裝腳本同時將 `README.md` 與 `NOTICE.txt` 複製到程式目錄。

**使用者家目錄含空白時：** 新版安裝腳本會正確為捷徑的執行路徑加引號；舊版 v0.11.0 的捷徑可重新執行新版安裝腳本修復。可先直接執行 `"$HOME/.local/opt/dereqina-pet/desktop-pet"`。若想修復捷徑，請把該 Desktop Entry（使用自動啟動者亦同）的 `Exec=` 改為雙引號包住實際完整絕對路徑，例如 `Exec="/home/Example User/.local/opt/dereqina-pet/desktop-pet"`，不要用字面上的 `~` 或 `$HOME`。

偏好寫入 `~/.config/dereqina-pet/settings.json`。若設定了 `XDG_CONFIG_HOME`，則改為 `$XDG_CONFIG_HOME/dereqina-pet/settings.json`。

## 建置

Debian／Ubuntu：

```sh
sudo apt install g++ pkg-config libgtk-3-dev libx11-dev zlib1g-dev libcurl4-openssl-dev libsecret-1-dev
cd linux
./build.sh
```

`./build.sh` 會產出 `./desktop-pet`，並執行 `tests/host_tests` 與：

```sh
./desktop-pet --self-test --pack ../macos/pack --extras ../macos/Extras
```

建置後可在倉庫根目錄執行 `sh linux/package.sh "$(python3 .github/scripts/release_bundle.py check-version)"`，將執行檔、安裝腳本、圖示、說明、授權和共用資源封裝成 tar.gz。

執行期需要 GTK 3、libX11、zlib、libcurl、libsecret。

X11 冒煙測試（需先建置，並安裝 `xvfb`、`xfwm4`、`x11-utils`、`python3-pil`）：

```sh
gcc -O2 -o tests/xprobe tests/xprobe.c -lX11
gcc -O2 -o tests/fakewin tests/fakewin.c -lX11
bash tests/smoke_x11.sh
```

## 開發版行為

- 安靜陪伴仍可點擊。手動或計時穿透會暫停自主動作並隱藏懸停列，可從系統匣選單恢復互動。
- 省電模式下撫摸的停留時間依實際經過時間計算。連點同一區域時，第三下觸發一次連點回應。
- 手動電量接受全形數字。只有伺服器確認回滿才會發出滿電通知，手動估算提醒仍可使用。
- 重新載入台詞失敗會保留目前台詞。角色包內的檔案使用相對路徑，右行起步與收步片段不能循環。缺少 `character.json` 的舊版角色包仍可使用，已提供的檔案須為有效 JSON，大小上限為 20,000 位元組。

## 操作

在「設定 → 提醒」可新增、暫停、恢復或刪除單筆提醒。手動電量、喝水與休息能同時倒數。每 45 分鐘喝水或每 60 分鐘休息的循環提醒在喚醒、且恢復可顯示時各補一次，再從恢復時間計算下次提醒。遊戲／全螢幕避讓、副螢幕休息或手動收起期間，到期提醒會延後；過期的單次喝水或休息提醒可能略過。同種類且同週期的循環提醒不會重複建立，暫停後可看到剩餘時間。

- 點系統匣圖示、在角色身上按右鍵，或把游標停在下半身約 0.8 秒，從腳邊工具列開啟選單。
- 設定視窗分頁為一般、外觀、角色與台詞、行為、桌面、提醒、支援。外觀顯示角色大小與預設尺寸，提醒頁即時顯示目前提醒並可取消。
- 拖到窗沿可坐下；內建德蕾琪娜的貝雷帽、臉、頭、衣袖、靴子或身體有不同反應；雙擊伸懶腰。菲歐妮和蕾米埃爾的點擊區依角色包資料，包括臉、頭、鞋子與蕾米埃爾翅膀等。同區 3 秒內連點三次起，才可能輕輕應一聲。
- 可選 25／45 分鐘提醒、手動輸入目前電量、遊戲與全螢幕避讓、電池省電。
- 全域快捷鍵預設未指定。可在「設定 → 一般」設定或按「清除快捷鍵」。註冊失敗的快捷鍵不會出現在選單上。

HoYoLAB 連動入口在「設定 → 提醒」與「提醒與電量」選單。需填 UID、伺服器（含歐服 `prod_gf_eu`）、`ltuid_v2` 與 `ltoken_v2`。核心陪伴、窗沿、提醒與手動電量估算不需帳號。

## 恢復控制

同一使用者執行階段只會有一個行程。若 Unix socket 無法使用，同一 X11 工作階段會改用 X11 訊息喚起既有程式；無法通知時會顯示錯誤。再次執行 `desktop-pet` 會通知既有行程，並跳出「桌寵 · 恢復控制」：

- 顯示角色
- 恢復互動
- 前往桌面設定
- 結束
- 關閉

## 影格包

德蕾琪娜內建；菲歐妮與蕾米埃爾請下載同版 `phoenix-fantasy-1.0.1.zip`、`remielle-shadow-pool-1.0.1.zip`。角色大小 108～216（標準 144）表示相對縮放設定；本體校準不受翅膀或透明留白影響。

在「設定 → 角色與台詞」按「匯入角色包 ZIP…」，或把同版 ZIP 拖進設定視窗。驗證成功會直接切換。同 ID 更新需確認，舊包會保留在角色包目錄下的隱藏備份。也可沿用資料夾安裝。

開發版會逐項檢查角色包 ZIP 的 CRC。壓縮檔上限為 128 MiB，最多 8,192 筆，解壓後單檔最多 32 MiB，合計最多 256 MiB。

開發中版本在切換成功時清除上一個角色的落地縮放、拖曳和步態狀態。匯入失敗或取消更新會保留原角色。迎風與放手片段的設定見[角色包格式](../docs/character-pack.md#拖曳與放手開發中)。

「設定 → 角色與台詞」可直接選擇含 manifest.json 的角色包資料夾，或切回德蕾琪娜；有效的外部包也會記住路徑。自備包須符合 `dereqina-3d-pack-v1` 與必要片段。載入失敗時保留目前角色。

只有與內建包 manifest 完全相同時，才會再載入 `Extras`。

## 隱私與本機資料

| 資料 | 存放 | 外傳 |
| --- | --- | --- |
| 游標位置 | 記憶體 | 否 |
| 前景視窗、幾何、`WM_CLASS`、行程路徑與命令列 | 記憶體，用於避讓與窗沿 | 否 |
| 視窗標題（`_NET_WM_NAME`／`WM_NAME`） | 記憶體，用於辨識部分遊戲 | 否 |
| 偏好、互動次數、提醒 | `settings.json` | 否 |
| 可選 HoYoLAB 憑證 | Secret Service，schema `local.dereqina3d.hoyolab`，標籤 `Dereqina HoYoLAB` | 僅在設定檔已標示連動且密鑰庫有憑證時，請求 HoYoLAB 便箋 API |

沒有遙測、分析，也不會上傳截圖或視窗標題。

## 疑難排解

**看不到角色**  
再執行一次 `desktop-pet`，選「顯示角色」。若仍在遊戲、全螢幕避讓或副螢幕休息，手動顯示不會強制繞過避讓，請先結束該視窗；也可以從恢復控制直接前往桌面設定。若系統匣圖示被桌面環境隱藏，仍可用再次執行叫出恢復控制。

**無法點選**  
再執行一次，選「恢復互動」。穿透生效時角色與工具列都不會攔截滑鼠。

**外部影格包載入失敗**  
對話框提供「回到內建素材」。也可在「設定 → 角色與台詞」切回內建德蕾琪娜。

**Wayland 下無法啟動或無法坐窗沿**  
確認工作階段有 XWayland，且 `echo $DISPLAY` 有值。本版不支援純 Wayland。

## 解除連動與完整移除

先在「設定 → 提醒」或「提醒與電量」選「解除 HoYoLAB 連動」，確認沒有錯誤提示。若密鑰庫或設定檔仍有舊資料：

1. 結束 `desktop-pet`。
2. 在「密碼與金鑰」或發行版的密鑰庫工具中，刪除桌寵專用的 `Dereqina HoYoLAB` 項目（schema `local.dereqina3d.hoyolab`）。v0.10.5 起使用合併憑證 `credentials.v1`，舊版可能另有 `ltuid_v2`、`ltoken_v2`。請核對服務名稱與標籤後再刪除，不要清除其他程式的同名帳號項目。

3. 若曾用 `--autostart`，刪除自動啟動項目。
4. 如需完整移除程式、設定與桌面項目，先備份要保留的自訂台詞、外部角色包及偏好，再執行：

```sh
rm -rf "$HOME/.local/opt/dereqina-pet"
rm -f "$HOME/.local/share/applications/dereqina-pet.desktop"
rm -f "$HOME/.config/autostart/dereqina-pet.desktop"
rm -f "$HOME/.local/share/icons/hicolor/256x256/apps/dereqina-pet.png"
rm -rf "${XDG_CONFIG_HOME:-$HOME/.config}/dereqina-pet"
# 以下會刪除外部角色包與其他使用者資料，需保留時先備份。
rm -rf "${XDG_DATA_HOME:-$HOME/.local/share}/dereqina-pet"
```

若下載檔與解壓目錄仍保留，可自行刪除；重新安裝時不必保留舊的程式資料夾。

## 授權

本專案為免費非官方同人作品。原作、模型、影格和第三方元件的權利歸各自權利人。有權授權的原創程式碼採 [MIT](../LICENSE)，美術、角色、模型、預渲染影格與其他素材明確排除。權利人不同意即下架相關內容。詳見[權利聲明及下架聯絡方式](../README.md#rights)與[授權排除及第三方聲明](../macos/NOTICE.txt)。
