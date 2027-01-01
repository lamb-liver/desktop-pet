<div align="center">

<img src="docs/images/wave-3.png" width="104" alt="德蕾琪娜向你揮手">

# 桌寵

**《絕區零》免費同人桌寵 · 德蕾琪娜 / 菲歐妮 / 蕾米埃爾 · macOS / Windows / Linux**

[![最新正式版](https://img.shields.io/github/v/release/lamb-liver/desktop-pet?label=Release&color=41644a)](https://github.com/lamb-liver/desktop-pet/releases/latest)
[![累計下載次數](https://img.shields.io/github/downloads/lamb-liver/desktop-pet/total?label=Downloads)](https://github.com/lamb-liver/desktop-pet/releases)

**[下載桌寵](https://github.com/lamb-liver/desktop-pet/releases/latest)**

</div>

讓《絕區零》的角色在桌面陪你：走動、摸頭、坐窗沿、休息，也可以提醒你遊戲電量回滿、喝水及休息。基本功能無需登入或連線。

<a id="install"></a>
## 下載與安裝

[v1.1.0 發行檔案](https://github.com/lamb-liver/desktop-pet/releases/tag/v1.1.0)。在 Assets 下載對應平台，完整解壓；不要把 Code → Download ZIP 當安裝程式。

| 平台 | v1.1.0 檔案 | 如何啟動 |
| --- | --- | --- |
| macOS 13+（Apple Silicon） | `DesktopPet-macOS-arm64-1.1.0.zip` | 把 `桌寵.app` 移到「應用程式」後開啟 |
| Windows 10 1703+／11（x64） | `DesktopPet-windows-1.1.0.zip` | 保留完整資料夾，雙擊 `DesktopPet.exe` |
| Linux（x86_64、X11 或 XWayland） | `desktop-pet-linux-1.1.0.tar.gz` | 在解壓目錄執行 `./desktop-pet`，或用 `./install.sh` 加入選單 |

<a id="macos"></a>

macOS 目前未經 Apple 公證，Windows 未簽章，可能顯示安全提示。請先比對發行頁的 `SHA256SUMS.txt`、確認下載來源；若系統警告有害或檔案損毀，請停止執行，不要關閉安全保護。

遇到問題或想升級、解除安裝，可看各平台的完整操作指南：
[macOS](https://github.com/lamb-liver/desktop-pet/blob/v1.1.0/macos/README.md) · [Windows](https://github.com/lamb-liver/desktop-pet/blob/v1.1.0/windows/README.md) · [Linux](https://github.com/lamb-liver/desktop-pet/blob/v1.1.0/linux/README.md)。

<a id="updates"></a>
[本版更新](.github/releases/v1.1.0.md) · [發行紀錄](https://github.com/lamb-liver/desktop-pet/releases)

回退：結束桌寵，重裝 [v1.0.1](https://github.com/lamb-liver/desktop-pet/releases/tag/v1.0.1) 對應平台發行檔，並改用 [remielle-shadow-pool-1.0.1.zip](https://github.com/lamb-liver/desktop-pet/releases/tag/v1.0.1)。v1.0.1 無法載入 1.1.0 角色包。

## 第一次見面

- 輕點角色的臉、頭或鞋子，看看她的反應；雙擊可伸懶腰。
- 把她拖到窗沿，等導引線出現再放手。
- 右鍵開啟選單，調整尺寸、陪伴方式、提醒；需要時可穿透或收起。
- 點不到或看不到角色，再執行一次桌寵選「恢復互動」或「顯示角色」。正在遊戲或全螢幕避讓時，等適合的時機才回來。

<a id="pack"></a>
## 更換角色

德蕾琪娜（小挽晝）為內建角色。想換菲歐妮或蕾米埃爾，請到同版發行頁下載 `phoenix-fantasy-1.1.0.zip` 或 `remielle-shadow-pool-1.1.0.zip`。開啟設定，把 ZIP 拖進設定視窗，或按「匯入角色包 ZIP…」。成功後自動切換，同 ID 更新會先確認並保留備份。若拖入內容區沒有反應，可使用匯入按鈕。

[自備角色包格式](https://github.com/lamb-liver/desktop-pet/blob/v1.1.0/docs/character-pack.md)

<a id="dialogue"></a>
## 自訂台詞

右鍵選「對話台詞 → 開啟台詞檔…」，修改純文字後儲存，再選「重新載入台詞」。

```text
face|*|嗯？怎麼了？
general|night|夜深了，早點休息吧。
#pat|day|陪我坐一會兒吧。
```

每行一個事件、時段、台詞。需要事件名稱、格式或檔案位置，可看[角色包與台詞說明](https://github.com/lamb-liver/desktop-pet/blob/v1.1.0/docs/character-pack.md)。

<a id="privacy"></a>
## 電量提醒與隱私

喝水、休息及手動電量提醒不需要帳號。HoYoLAB 連動是選用功能，請只在桌寵內設定並隨時可解除，不要輸入遊戲密碼。

連動時透過 HTTPS 將必要 UID、伺服器及兩個 Cookie 欄位送到 HoYoLAB；憑證儲存在系統密鑰庫，不放在一般偏好檔。沒有遙測或上傳桌面截圖的功能。請勿在截圖、Issues 或私訊貼出 Cookie、Token、UID。

[更完整的隱私資料與解除連動說明](docs/privacy.md)（各平台詳細操作見上方正式版指南）。

<a id="help"></a>
<a id="看不到角色點不到影格包失敗"></a>
## 有問題？

- 開啟失敗：確認下載的整個壓縮包已解壓，並閱讀平台指南。
- 角色無法切換：下載同版角色 ZIP；載入失敗會保留目前角色。
- 回報問題：[GitHub Issues](https://github.com/lamb-liver/desktop-pet/issues)。請附版本、平台、可重現步驟，勿附私人資料。

自行建置與開發：[macOS](macos/README.md) · [Windows](windows/README.md) · [Linux](linux/README.md) · [更新規劃](docs/roadmap.md) · [版本與回退](docs/release.md)。

<a id="rights"></a>
## 授權

本專案是免費、非商業、非官方的《絕區零》同人創作。角色與原作權利歸 miHoYo／HoYoverse，模型編輯署名杏子酱Kyouko。僅提供預渲染的角色影格與遮罩，不提供原始模型、貼圖或動作檔。

[MIT](LICENSE) 僅適用於有權授權的原創程式碼；美術素材不在其範圍內。[完整權利與第三方聲明](docs/rights.md)。權利人可透過 [GitHub Issues](https://github.com/lamb-liver/desktop-pet/issues) 聯絡下架。
