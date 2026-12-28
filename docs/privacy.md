# 隱私、連動與安全

桌寵是本機陪伴工具。基本功能（動作、窗沿、個人化、喝水與休息、手動電量估算）不需要帳號。HoYoLAB 同步完全選用，並非官方工具，可能受服務條款與帳號風險影響。請不要輸入遊戲密碼。

## 使用的資料

- 游標、按鍵、前景程式、視窗幾何：用於命中、窗沿及避讓，僅在本機使用。Windows／Linux X11 另讀取視窗標題以辨識遊戲；Mac 不讀標題。沒有遙測、遠端分析或自動上傳截圖。
- 偏好、角色、台詞、位置與提醒：存在本機偏好或資料夾。
- UID、伺服器及電量快照：永久連動時存本機偏好；macOS「僅本次連動」留在記憶體。
- 選擇連動時，以 HTTPS 向 `sg-act-public-api.hoyolab.com` 驗證或同步，必要資料為角色 UID、伺服器及 Cookie 欄位 `ltuid_v2`、`ltoken_v2`。不輸入密碼。
- 永久連動憑證使用 macOS 鑰匙圈、Windows 認證管理員、Linux Secret Service；不把 Cookie 寫入一般偏好檔。解除連動應清除憑證和快照。若系統密鑰庫無法刪除，程式會提示重試，不能宣稱已清除。

macOS 可在「設定 → 桌面 → 純桌面陪伴模式」停止前景 App、行程路徑和其他視窗偵測；這可能讓角色出現在遊戲或共享畫面中。它與「完全離線」分開設定。macOS 不要求螢幕錄製權限。

## 操作與疑難排解

請以已安裝版本的指南為準：[macOS v0.11.0](https://github.com/lamb-liver/desktop-pet/blob/v0.11.0/macos/README.md) · [Windows v0.11.0](https://github.com/lamb-liver/desktop-pet/blob/v0.11.0/windows/README.md) · [Linux v0.11.0](https://github.com/lamb-liver/desktop-pet/blob/v0.11.0/linux/README.md)。

macOS 連動失效時，可到「設定 → 提醒」選「重試或重新驗證…」。只有在桌寵內填入所需欄位；不要在 Issues、截圖或私訊貼出 UID、Cookie、Token、密碼或個人資料。

如果發現疑似資安或隱私問題，請先停止連動、保留不含私人資料的重現步驟，透過 [GitHub Issues](https://github.com/lamb-liver/desktop-pet/issues) 回報一般問題。敏感資訊不應公開；可先描述問題類型及版本，不附上憑證或可識別資料。
