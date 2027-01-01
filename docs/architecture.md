# 桌寵架構與技術選型

**目的**　讓角色在工作與遊戲之間陪伴玩家。碰她時能辨認回應，離開時不占用操作焦點。單一實例一次顯示一位角色，不登入也能互動、切換角色與使用手動提醒。

## 為什麼這樣做

| 選擇 | 理由與代價 |
|---|---|
| 離線預渲染透明 PNG，執行時播放影格與遮罩 | 讓常駐程式不必載入模型和骨架，三平台能播同一份動作。執行時只能選格、調整時序與銜接，無法直接求出新姿勢。大幅姿勢差不宜長時間混合，否則靴子和髮絲會出雙影。 |
| 使用角色包資料描述角色 | 命中、步幅和落座由局部座標、遮罩與錨點決定。角色名、畫布中心和體型標籤都不能代替量測。v1.0.0 選填 `bodyScale` 保存本體頭頂、腳底與站高，陰影、抓放與移動以本體大小為準，畫布則獨立保留翼展及裝飾。背景驗證成功才切換，失敗保留目前角色與台詞。 |
| macOS 用 Swift／AppKit，Windows 與 Linux 共用 C++ 規則 | 各平台保留透明視窗、焦點、系統選單及憑證庫的原生行為。Swift 與 C++ 保留各自狀態機，因此雙擊、手勢和台詞要用同一組案例驗證兩套實作；身高校準使用三平台共用的 C header。 |
| 本機偏好與憑證分開 | 讓帳號連動維持選用，保留既有識別碼及偏好鍵。持久憑證交給系統密鑰庫，回退不得復原已解除的連動。 |

[角色行為](character-notes.md) · [角色包格式](character-pack.md) · [渲染規格](render-spec.md) · [驗收](acceptance.md) · [更新規劃](roadmap.md)

## 分層

| 層 | 職責 | 不該碰的東西 |
| --- | --- | --- |
| 純規則 | 時段、連點、抓放選句、冷卻、最近三句、氣泡位置 | 視窗、偏好檔、系統時鐘以外的 OS API |
| 資源與持久 | 影格包、`character.json`、`dialogue.txt`、`pet.*` 偏好 | 繪製與事件迴圈 |
| 表現 | 影格、氣泡、懸停列、選單文案 | 遊戲偵測與熱鍵註冊 |
| 平台殼 | AppKit / GTK+X11 / Win32 事件、托盤、密鑰、HTTP | 改寫陪伴規則 |

時鐘與亂數仍由既有測試縫注入：macOS 走 `PetRuntime`，Linux／Windows 走 `Host` 與 `Companion.fakeClock`。

## 模組分工

### 共用 C++（Linux／Windows）

| 檔案 | 職責 |
| --- | --- |
| `shared/rules.hpp` | 台詞、連點與時段規則 |
| `shared/visibility.hpp`、`shared/product.hpp` | 穿透來源、自主活動暫停原因、狀態摘要和選單順序 |
| `shared/pack_path.hpp` | UTF-8 檔案路徑與包內相對路徑檢查 |
| `shared/dialogue_file.hpp` | 自訂台詞檔 |
| `shared/pack.cpp`、`draw.cpp` | 影格包與軟體繪製 |
| `shared/body_scale.h` | 驗證本體校準、依相對大小與 DPI 計算視窗尺寸，無校準時保留舊規格 |
| `shared/companion.hpp` | `Host` 與 `Companion` 狀態 |
| `shared/companion_pack.cpp` | 套用角色、重設動作、更新偏好與宿主通知 |
| `shared/pack_loader.hpp`、`shared/companion_pack_loader.cpp` | 背景驗證、保留最新選擇、套用前複查路徑及角色 ID |
| `shared/companion_prefs.cpp` | 偏好讀寫 |
| `shared/companion.cpp` | 進入狀態、啟動、查詢 |
| `shared/contact_clock.hpp`、`shared/gait_profiles.hpp` | 純步態時間／位移、依角色規格一次選擇校準曲線 |
| `shared/clip_cache.hpp` | 影格快取淘汰；姿勢以唯讀 shared handle 持有影格 |
| `shared/companion_motion.cpp` | 走路、窗沿、下落、跳躍的狀態切換及定位 |
| `shared/desktop_layout.hpp` | 依視窗快照計算窗沿、遮擋、跨螢幕抓點與下落位置 |
| `shared/companion_input.cpp` | 點擊、抓取、放下 |
| `shared/companion_life.cpp` | 台詞、早安、提醒 |
| `shared/companion_tick.cpp` | 主迴圈與狀態推進 |
| `shared/companion_activity.cpp` | 遊戲避讓 |
| `shared/companion_render.cpp` | 建立命中與繪製共用的角色姿勢 |
| `shared/sprite_pose.hpp`、`shared/panel_frame.hpp` | 角色混合及變形、陰影與提示合成、Windows 重繪判定 |
| `shared/companion_hoyolab.cpp` | HoYoLAB 連動與世代驗證 |
| `shared/note_requests.hpp` | 主執行緒持有回呼、目前帳號刷新與新帳號驗證各有獨立結果槽 |
| `shared/companion_shell.cpp` | 選單命令 |
| `shared/companion_recovery.cpp` | 自測、恢復、快捷鍵狀態 |

### macOS Swift

| 檔案 | 職責 |
| --- | --- |
| `macos/src/Rules.swift`、`DayClock.swift`、`DialogueParser.swift`、`DialogueStore.swift`、`LinePicker.swift`、`BubbleLayout.swift` | 連點與抓取事件、時段、台詞欄位驗證與分層、抽選冷卻及氣泡定位 |
| `macos/src/VisibilityRules.swift`、`StatusPresentation.swift`、`HoverBar.swift` | 共用穿透來源與暫停原因、狀態文案及懸停階段 |
| `macos/src/TransitionRules.swift`、`LandingRules.swift`、`InteractionRules.swift`、`TimingRules.swift`、`ReminderRules.swift`、`EnergyRules.swift` | 動作轉場、落地、指令優先權、時間上限、提醒與電量規則 |
| `macos/src/pet-main.swift` | `Companion3D` 儲存狀態、AppKit delegate 與恢復入口 |
| `macos/src/CompanionStartup.swift`、`CompanionPreferences.swift` | 啟動旗標、載入／就緒／終止生命週期、主執行緒通知與既有偏好 |
| `macos/src/CompanionPack.swift` | 角色選擇、背景驗證結果、主執行緒安裝套用與過期任務隔離 |
| `macos/src/CompanionSimulation.swift` | tick 編排、輸入與播放、執行行為意圖 |
| `macos/src/CompanionSimulationCore.swift` | 輸入快照、邏輯／素材 ClipID、狀態與移動資料、純轉場計畫、動畫取樣與呈現 |
| `macos/src/DesktopMotion.swift` | 位移、風向反應、落地／跳躍與社交值型別 |
| `macos/src/CompanionGrab.swift` | 抓放、摸頭、步態 |
| `macos/src/CompanionChrome.swift` | 懸停列、氣泡、狀態列圖示 |
| `macos/src/CompanionReminders.swift` | 本機提醒 |
| `macos/src/CompanionEnergyLink.swift` | HoYoLAB 排程 |
| `macos/src/CompanionCommands.swift` | 選單命令、計時器、寬度 |
| `macos/src/CompanionActivity.swift` | 前景規則與避讓套用 |
| `macos/src/DesktopMonitor.swift`、`DisplayRouting.swift` | 掃描代際、App 分類快取、螢幕幾何與保護決策 |
| `macos/src/PetPack.swift`、`PackLoader.swift`、`CharacterProfile.swift`、`PackReader.swift` | 查詢入口、載入流程、角色清單與載入共用的資料解析、受限讀檔與影格驗證 |
| `macos/src/ExtrasOverlay.swift`、`ClipLibrary.swift`、`Calibrations.swift`、`ClipCache.swift` | 合併有效片段、核對來源摘要、驗證放開姿勢／飛行／步態與快取已解碼片段 |
| `macos/src/FrameStore.swift`、`FrameCache.swift`、`BlendCache.swift`、`FrameImageCache.swift`、`FrameDecoder.swift`、`AlphaTrim.swift`、`FrameFilter.swift` | 獨立影格／淡化端點／篩選像素預算，完整鍵值與像素格式 |
| `macos/src/MotionMath.swift`、`Locomotion.swift`、`PoseEffects.swift`、`SpriteTransform.swift`、`Behavior.swift`、`Attention.swift` | 純動作數學、位移、擺動交接、繪製與命中變換、自發行為規則與注意力；與 C++ 共用動作測試向量 |
| `macos/src/PetIcons.swift` | 向量圖示 |
| `macos/src/PetChromePanel.swift`、`PetHoverBarView.swift`、`PetHintView.swift`、`WidthControl.swift` | 視窗、工具列、提示膠囊與尺寸控制；狀態下傳、事件上送 |
| `macos/src/LocalReminder.swift`、`ReminderStore.swift`、`ReminderPresenter.swift`、`ManualEnergyInput.swift` | 提醒資料、舊版鏡像與不可讀備份、呈現和手動輸入 |
| `macos/src/EnergySession.swift`、`HoYoLAB.swift`、`HoYoLABLinkForm.swift` | 帳號與同步協調、獨立憑證／快取／通知／文案、可注入請求、單次 modal |
| `macos/src/Pet3DView.swift`、`OverlayRenderer.swift` | 角色 RenderState、畫面批次更新、獨立陰影／表情／導引線繪製 |
| `macos/src/Pet3DViewInput.swift` | 滑鼠、鍵盤、輔助使用 |

### 平台殼

| 檔案 | 職責 |
| --- | --- |
| `linux/src/linux_app.hpp` | `LinuxApp`／`LinuxHost` |
| `linux/src/linux_chrome.cpp` | 繪製與指標事件 |
| `linux/src/linux_menu.cpp` | 系統匣選單 |
| `linux/src/linux_settings.cpp` | 設定視窗 |
| `linux/src/linux_hoyolab.cpp` | 連動表單 |
| `linux/src/linux_note.cpp` | Secret Service 與受限時、可取消的 libcurl 請求 |
| `linux/src/linux_hotkey.cpp` | 熱鍵與第二實例恢復 |
| `linux/src/main.cpp` | 啟動與主迴圈 |
| `windows/src/main_win.cpp`、`win_launch.hpp` | 參數、路徑、單一實例與 COM 生命週期 |
| `windows/src/win_app.hpp`、`win_app.cpp` | WinApp 和 WinHost、初始化、訊息迴圈與關閉 |
| `windows/src/win_sensing.cpp`、`win_secrets.cpp` | 桌面偵測、設定路徑與認證管理員 |
| `windows/src/win_render.cpp`、`win_surface.hpp`、`win_chrome.cpp` | GDI 資源、分層視窗、懸停列與系統匣同步 |
| `windows/src/win_note.cpp`、`win_http.cpp` | HoYoLAB 請求、受限時與可取消的 WinHTTP 傳輸 |
| `windows/src/win_dialogs_common.cpp`、`win_settings.cpp`、`win_hoyolab_ui.cpp` | 共用對話框、設定與連動表單 |
| `windows/src/win_menu.cpp`、`win_menu_packs.hpp` | 選單建構、指令分派與可攜角色包去重 |
| `windows/src/win_input.cpp`、`win_hotkeys.cpp` | 視窗程序、計時器、快捷鍵擷取與註冊 |

## 重構要求

1. 先修可重現的錯誤，補上回歸測試，再整理程式。優先檢查鎖、空片段、時間取樣和跨平台行為。
2. 優先拆分超過 150 行且混合多個職責的函式。若拆開後看不出事件順序，就保留直接呼叫。主迴圈要看得出取樣、重繪與狀態推進的順序。
3. 只把一起重置的資料放在同一個結構，並同步更新呼叫端。取消點擊先停掉計時器，切換角色清除舊姿勢與手勢，解除連動保留用來辨識逾期回覆的序號。獨立設定維持原有儲存方式。
4. 同一項跨平台行為以 macOS 規則為準，用 `shared/tests/motion_vectors.json` 讓 Swift 和 C++ 驗證相同輸入與預期結果。桌面座標、視窗事件和憑證儲存仍由各平台處理。
5. 不為分檔或欄位整齊增加轉發屬性、協定、事件匯流排或觀察者。效能改善需有量測依據。

## 改動時要維持的契約

純規則可獨立測試。視窗層負責作業系統事件，繪製層只呈現狀態。新角色的能力依 manifest 有無片段及角色 metadata 決定，不新增角色專屬選單分支或共用動作的名稱特判。保留既有 `pet.*`、`dialogue.txt`、`character.json`、`manifest.json`、`--self-test` 和 `--version`。若格式變更，在[發行指南](release.md)記錄舊版讀取、遷移與回退方式。
