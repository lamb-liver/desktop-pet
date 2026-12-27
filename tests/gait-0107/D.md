# D 線｜固定路徑與播放時鐘

從本目錄執行 `python -B replay_test.py`。輸入來自 C 線的 `measure_all()`，H 線可呼叫 `simulate(profile, width, left, hz, power, mode, jitter=None)`。每個顯示刷新點都保留 `t`、最後一次完成更新的 `updated` 和 `tick`、視窗左緣 `x`、方向 `left`、階段 `phase`、片段 `clip`、影格 `frame` 及著地區間 `stance`。時間單位為秒，座標為未取整的 pt，影格從 0 起算。

## 對照順序

| 模式 | 影格選取 | 視窗位置 |
|---|---|---|
| mac_current | 兩角色正常模式均容許提早 3 ms 換格 | 連續位移 |
| A_unaligned | 不容許提前換格 | 連續位移 |
| A_aligned | 兩包按各自宣告的 FPS，容許提早 3 ms 換格 | 連續位移 |
| B | 同 A_aligned | 在所選影格時間取樣位置，換格才移動 |
| C | 同 A_aligned | 由每次著地第一幀起算，按同一隻鞋的水平變化量反向平移，非著地區間沿用 B |
| win_locked | 參照共用核心 15 FPS 接地時鐘 | 使用原本各包在各方向的步距、煞車表和各自速度，另列參考 |

先比較 A_unaligned 與 A_aligned，只變更影格時鐘。再將 A_aligned 與 B、C 比較，只變更位移策略。除 win_locked 之外，巡航速度皆為 50.6 × 顯示寬度 ÷ 144 pt/s。校正 C 時，位置限制於上一幀和下一次著地起點之間，維持單向移動與整段距離。**C 的訓練列 foot 漂移可接近零，評估時應看未參與校正的鄰列 check，另核對頭部跳動和影格停留。** 鄰列來自同一張影格，仍須用實機錄影補驗。

## 時間軸和限制

- 兩包的測試從 x = 800 pt 出發。起步 1.6 秒，走兩個完整循環 2.4 秒，收步 1.2 秒。折返段先保留末格 0.22 秒，再反向起步 1.6 秒，顯示反向 walk 第 0 格後停止。沒有在切段時插入額外更新。相位邊界取下一個實際可見取樣，折返停留含刻意等待時間。
- 這是固定端點的停穩折返。未模擬中途臨時要求反向、轉身混合、視窗邊界煞車或各作業系統的執行緒排程。對位移、速度和轉向曲線的參照見 `macos/src/CompanionGrab.swift`、`CompanionSimulation.swift`、`CompanionSchedule.swift` 及 `shared/contact_clock.hpp`、`gait_profiles.hpp`。Win 參照值的校準資料取自 C 線 profiles.json，實際 Windows 控制器另行驗證。
- 更新時鐘固定正常 30 Hz、省電 8 Hz。顯示時鐘可用 60、120、144 Hz。各自從零相位開始，刷新時使用最後完成的更新。JITTER 是重複的 8 次理論排程時間偏移（毫秒依序為 0、−2、+1、−1、0、+12、0、0），用來隔離提早換格及延遲效應。可換成以秒為單位的序列或 `tick -> offset` 函數。首筆固定在 t=0，後續必須嚴格遞增。
- 未量測螢幕真正的 VSync、App Nap、喚醒延遲、視窗像素取整或縮放，模擬結果不等同於實際可見流暢度。
