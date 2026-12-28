<div align="center">

<img src="docs/images/characters-v1.png" width="720" alt="挽晝、菲歐妮、蕾米埃爾站姿等比例預覽">

# 桌寵

**《絕區零》免費同人桌寵 · 德蕾琪娜 / 菲歐妮 / 蕾米埃爾 · macOS / Windows / Linux**

[![最新正式版](https://img.shields.io/github/v/release/lamb-liver/desktop-pet?label=Release&color=41644a)](https://github.com/lamb-liver/desktop-pet/releases/latest)
[![累計下載次數](https://img.shields.io/github/downloads/lamb-liver/desktop-pet/total?label=Downloads)](https://github.com/lamb-liver/desktop-pet/releases)

**[下載桌寵](https://github.com/lamb-liver/desktop-pet/releases/latest)**

</div>

讓《絕區零》的角色在桌面陪你走動、摸頭、坐窗沿、休息，也可以提醒你遊戲電量回滿、喝水及休息。基本功能無需登入或連線。

<a id="install"></a>
## 下載與安裝

本文件對應 v1.0.0。請從[發行頁](https://github.com/lamb-liver/desktop-pet/releases)下載同版 Assets；若 v1.0.0 尚未公開，以 Latest 的版本及該版本說明為準。不要把 Code → Download ZIP 當成安裝程式。

| 平台 | v1.0.0 檔案 | 如何啟動 |
| --- | --- | --- |
| macOS 13+（Apple Silicon） | `DesktopPet-macOS-arm64-1.0.0.zip` | 把 `桌寵.app` 移到「應用程式」後開啟 |
| Windows 10 1703+／11（x64） | `DesktopPet-windows-1.0.0.zip` | 完整解壓，雙擊 `DesktopPet.exe` |
| Linux（x86_64、X11 或 XWayland） | `desktop-pet-linux-1.0.0.tar.gz` | 執行 `./desktop-pet`，或用 `./install.sh` 加入選單 |

<a id="macos"></a>

macOS 目前未經 Apple 公證，Windows 未簽章，可能顯示安全提示。請先比對同版 `SHA256SUMS.txt` 並確認來源；若系統警告有害或檔案損毀，停止執行，不要關閉安全保護。

安裝、疑難排解、升級與移除：[macOS](macos/README.md) · [Windows](windows/README.md) · [Linux](linux/README.md)

<a id="updates"></a>
[更新紀錄](CHANGELOG.md) · [發行紀錄](https://github.com/lamb-liver/desktop-pet/releases)

## 第一次見面

- 輕點角色的臉、頭或鞋子，看看她的反應；雙擊伸懶腰。
- 把她拖到窗沿，等導引線出現再放手。
- 右鍵開啟選單，調整角色大小、陪伴方式與提醒；需要時可穿透或收起。
- 點不到或看不到角色，再執行一次桌寵選「恢復互動」或「顯示角色」。遊戲或全螢幕避讓期間會等適合時機再回來。

<a id="pack"></a>
## 三位角色

| 角色 | v1.0.0 取得方式 |
| --- | --- |
| 德蕾琪娜・挽晝 | 內建，無需另外下載 |
| 菲歐妮・空想症候群 | `phoenix-fantasy-1.0.0.zip` |
| 蕾米埃爾・影池獨舞 | `remielle-shadow-pool-1.0.0.zip` |

開啟設定，把同版角色 ZIP 拖進視窗，或按「匯入角色包 ZIP…」。驗證成功後自動切換，同 ID 更新需確認並保留備份。角色大小依本體身高比例縮放；蕾米埃爾的翅膀不會把身體壓小。一次只顯示一位角色。

[自備角色包格式](docs/character-pack.md)

<a id="dialogue"></a>
## 自訂台詞

右鍵選「對話台詞 → 開啟台詞檔…」，修改純文字後儲存，再選「重新載入台詞」。

```text
face|*|嗯？怎麼了？
general|night|夜深了，早點休息吧。
```

每行依序為事件、時段、台詞。[角色包與台詞說明](docs/character-pack.md)

<a id="privacy"></a>
## 電量提醒與隱私

喝水、休息及手動電量提醒不需要帳號。HoYoLAB 連動是選用功能，只在桌寵內設定並可解除，不要輸入遊戲密碼。

連動時透過 HTTPS 將必要 UID、伺服器及兩個 Cookie 欄位送到 HoYoLAB；永久憑證儲存在系統密鑰庫，不放在一般偏好檔。沒有遙測或自動上傳桌面截圖的功能。請勿在截圖、Issues 或私訊貼出 Cookie、Token、UID。[完整隱私與解除連動說明](docs/privacy.md)

<a id="help"></a>
<a id="看不到角色點不到影格包失敗"></a>
## 有問題？

- 開啟失敗：確認整個壓縮包已解壓，並閱讀平台指南。
- 角色無法切換：下載同版 ZIP；載入失敗會保留目前角色。
- 回報問題：[GitHub Issues](https://github.com/lamb-liver/desktop-pet/issues)。請附版本、平台、重現步驟，勿附私人資料。

自行建置：[macOS](macos/README.md) · [Windows](windows/README.md) · [Linux](linux/README.md) · [發行與回退](docs/release.md) · [更新規劃](docs/roadmap.md)。

<a id="rights"></a>
## 授權

本專案是免費、非商業、非官方的《絕區零》同人創作。角色與原作權利歸 miHoYo／HoYoverse，模型編輯署名杏子酱Kyouko。角色包僅提供預渲染影格、遮罩及必要資訊，不提供原模型、貼圖、骨架或動作檔。

[MIT](LICENSE) 僅適用於有權授權的原創程式碼；美術素材不在其範圍內。[完整權利與第三方聲明](docs/rights.md)。權利人可透過 [GitHub Issues](https://github.com/lamb-liver/desktop-pet/issues) 聯絡下架。
