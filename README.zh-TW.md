# JoyPointer（P0-C）

[English](README.md) · 繁體中文

把右側 Joy-Con 2 變成 Mac 的滑鼠、空中指標與簡報控制器。目前完成到 **P0-C**：P0-A 已在實機上驗證 macOS 能同時讀到光學、IMU、按鍵；P0-C 加上簡報模式的「一鍵校正兼啟動」空中指標與換頁，程式完成、模擬測試通過，**尚待實機手感測試**。

基底是 [myles-dean/joymouse](https://github.com/myles-dean/joymouse)（MIT），它的藍牙協定程式碼改寫自 [WaveBird](https://github.com/murphyjt/wavebird)（MIT），授權見 [LICENSE](LICENSE) 與 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)。IMU 的偏移位置與初始化參考 [joy2-rs](https://github.com/2vincentLin/joy2-rs)（MIT）與 [JoyCon2Mac](https://github.com/OZORDI/JoyCon2Mac)（MIT）的研究；沒有複製它們的程式碼，也**沒有**採用 JoyCon2Mac 需要關閉 SIP 的 DriverKit 架構。

## 建置與執行

需要 Xcode Command Line Tools（Swift 5.9 以上）、macOS 14 以上。不需要 Xcode 專案、不需要關閉 SIP、不需要 root。

```bash
./build.sh
```

```bash
open build/JoyPointer.app
```

```bash
Tests/run.sh
```

第一次開啟時：

1. 允許 **藍牙**。
2. 到「系統設定 → 隱私權與安全性 → 輔助使用」加入 JoyPointer（移動游標與點擊需要；只做 P0-A 診斷可以先不開）。
3. ad-hoc 簽名每次重新建置都會讓輔助使用權限失效，需要移除後重新加入；用 `SIGN_IDENTITY="你的簽名"` 建置可以避免。
4. JoyMouse 和 JoyPointer 不能同時連同一支 Joy-Con，測試前請先關掉 JoyMouse 或其他使用 Joy-Con 的程式。

## 關閉連線（把 Joy-Con 留給 Switch 2）

選單 **Turn Connections Off**：停止掃描、中斷目前連線，之後連「reconnect to this Mac」的喚醒廣播也一律忽略，設定會保留到下次開啟 App。配對資料不會刪除，點 **Turn Connections On** 後按 Joy-Con 任一鍵就會重連，不必重新 Sync。實測（2026-12-01）Joy-Con 被 Mac 忽略後不會自動連回 Switch 2，要把 Joy-Con 裝回主機重新配對。

## 簡報模式（P0-C）

按 **C** 在兩種模式間切換（Joy-Con 會震一下）。進入簡報模式時游標會先隱藏，直到按 R 或 Y 開始追蹤。簡報模式時，選單列圖示的游標旁會多一個實心圓點，選單最上方也會顯示目前模式。切換時會放開所有虛擬按鍵、停止追蹤、清除累積位移。

| 按鍵 | 桌面滑鼠模式 | 簡報模式 |
|---|---|---|
| R | 左鍵 | 第一次按：游標跳到螢幕中央並開始追蹤；再按一次：停止追蹤並**隱藏系統游標**，直到下次開始或按 C 離開 |
| X（按住） | Mission Control | 畫筆：追蹤中按住 X，沿著指標在螢幕上畫紅線；放開結束一筆。實作見 [Sources/InkOverlay.swift](Sources/InkOverlay.swift) |
| Y | 空白鍵 | 待機時：和 R 一樣開始追蹤；追蹤中：以當下姿態重新校正回中央（不會停止追蹤） |
| 按下搖桿（蘑菇頭） | 中鍵 | 清除所有畫筆痕跡 |
| ZR | 右鍵 | 按住顯示紅點（直徑 22.5 px）、放開消失，只在追蹤中顯示。顯示時會暫時隱藏系統游標（游標永遠畫在所有視窗之上，紅點蓋不過它）；隱藏用的是未公開的 WindowServer 屬性 `SetsCursorInBackground`，執行時才查找，系統更新後若失效，紅點仍會顯示、只是游標不會隱藏。實作見 [Sources/LaserOverlay.swift](Sources/LaserOverlay.swift)（不攔截滑鼠、顯示在所有桌面空間）。已在 PowerPoint 全螢幕播放中實測可用（2026-12-01），Keynote 尚未實測 |
| A | Enter | 下一頁（→） |
| B | Esc | 上一頁（←） |
| C | 切換模式 | 停止追蹤、恢復系統游標、清除畫筆痕跡，回到桌面模式 |
| 光學、搖桿 | 移動、捲動 | 停用 |

**第一次使用前，先學習指向方向**：選單 → Presentation → **Learn Pointing Direction…**，3 秒內把 Joy-Con 平常指向螢幕的那一端**直直朝天花板**，保持不動。開始收資料時震一下，完成時再震一下，log 會顯示學到的向量。之後每次啟動都會沿用。

**使用方式**：按 C 進入簡報模式 → 用 Joy-Con 指向螢幕中央 → 按 R（或 Y）→ 游標跳到中央並跟著手移動 → 偏掉時按 Y 重新校正 → 需要圈重點時按住 X 畫、按蘑菇頭清除 → 暫時不需要指標時再按 R，游標會停住並隱藏 → 要再指時按 R 重新從中央開始 → 按 C 結束並回到桌面模式。

> 和原始規格的差異（2026-11-30 實測後依使用者要求修改）：規格原本是「R 開始／R 停止，X 為選用的重新校正」。實際使用後改成 X 負責「開始兼重新校正」，停止交給 C，簡報模式下 R 不做任何事。同日稍後把「開始兼重新校正」移到 Y、加上按住 ZR 顯示紅點；2026-12-01 再恢復 R 的開始／停止，停止時隱藏系統游標，X 與 Y 都可開始或重新校正；同日再把 X 改成按住畫筆、按下搖桿清除，開始／校正只留 Y。

演算法（[Sources/PointerEngine.swift](Sources/PointerEngine.swift)）：

- 用四元數積分陀螺儀（扣掉 bias），dt 取自 Joy-Con 的微秒時間戳；跳號或超過 100 ms 的空檔不積分。
- yaw/pitch 都是繞真正的鉛直和水平軸計算，所以握把歪一點也不會讓左右變斜。pitch 以按 Y 當下的角度為零點。
- 按 Y 的當下以重力方向定義「上」。
- `x = 中心 + k·yaw`、`y = 中心 − k·pitch`，k 由「從中心轉幾度到螢幕邊緣」決定（預設 ±20°，選單可改 10/15/20/30°），超出範圍時游標停在螢幕邊緣。
- Bias：只要 Joy-Con 靜止 1 秒（各軸變化 ≤ 16 counts 且加速度 ≈ 1 g）就自動更新；桌面模式和簡報待機時都會學，追蹤中不更新。
- 輸出經過可調的平滑（Off / Light / Strong）和 0.3 px 死區。
- 簡報螢幕：按 C 進入簡報模式時，游標會自動移到簡報螢幕；預設是外接螢幕（有接時），沒接則用內建螢幕。選單 Presentation → Presentation Screen 可改成「游標所在螢幕」或指定某個螢幕。按 C 離開時游標自動回到內建螢幕中央，已經在內建螢幕（或闔上螢幕）則不動。2026-12-01 已接外接螢幕實測過（當時需手動移游標）；自動移入、移出是之後才加的，尚未實機測試。

- 閒置斷線：簡報模式中，Joy-Con 轉動超過約 1.5 °/s（扣掉 bias）就算「有在用」，拿在手上講解時不會被 5 分鐘閒置計時器斷線；平放桌上不算。

暫不包含（P0-D）：追蹤中用加速度計修正 pitch、更完整的漂移補償、靈敏度曲線。

## P0-A 做了什麼

| 檔案 | 內容 |
|---|---|
| [Sources/Decoder.swift](Sources/Decoder.swift) | 純解析：按鍵、搖桿、光學、電量，以及新增的計數器（0x00）、motion 時間戳（0x2A）、加速度（0x30）、陀螺儀（0x36）。保留原始 count，不先假設單位 |
| [Sources/Protocol.swift](Sources/Protocol.swift) | 功能遮罩預設由 `0x13` 改為 `0x17`（多開 IMU 位元 0x04），可在選單切換 |
| [Sources/MotionDiagnostics.swift](Sources/MotionDiagnostics.swift) | 時間戳單位估算、平均與標準差、陀螺儀積分、封包健康度 |
| [Sources/Diagnostics.swift](Sources/Diagnostics.swift) | 把上面串到 App，結果寫進 log |
| [Sources/DebugRecorder.swift](Sources/DebugRecorder.swift) | 每個封包寫成 CSV（含原始 hex） |
| [Tools/analyze_capture.py](Tools/analyze_capture.py) | 離線分析 CSV（只用 Python 標準函式庫） |
| [Tests/main.swift](Tests/main.swift) | 用合成資料測解析器與演算法 |

App 原本的光學滑鼠和按鍵功能維持 JoyMouse 的行為。

選單列多了 **Debug (P0-A)** 子選單：

- 第一行顯示 IMU 狀態（absent / all zero / live）與封包率。
- **Feature Mask**：`0x13`、`0x17`（預設）、`0x37`、`0x3F`、`0xFF`。點選後立即對已連線的 Joy-Con 重送，下次連線也會套用。
- **Record Raw Reports (CSV)**：存到 `~/Library/Logs/JoyPointer/captures/`。
- **Rest Test 10 s / 60 s**：量測陀螺儀 bias、雜訊、加速度大小，並換算兩種候選比例尺下的漂移角度。
- **Start / Stop Rotation Test**：積分陀螺儀，用來決定比例尺。

所有結果都寫在 **Show Log**（`~/Library/Logs/JoyPointer.log`），每 5 秒也會記一行封包摘要。

## 實機測試步驟（需要你本人操作）

請依序做，把 log 中對應的行貼回來即可。

1. **連線**：選單 → Sync Joy-Con 2…，按住 Joy-Con 側邊的同步鍵。log 應出現 `feature mask 0x17` 和 `ready`。
2. **IMU 是否有資料**：看 log 的 `IMU state → …`。
   - `live`：成功。
   - `all zero`：遮罩被接受但 IMU 沒開，換 `0x37`、`0x3F`、`0xFF` 各試一次。
   - `absent (len N)`：封包太短，記下 N。
3. **光學與 IMU 是否同時有效**：在 `live` 狀態下把 Joy-Con 放在桌上滑動，游標要能動，而且 `[diag R]` 行的 `optical changed in …` 要大於 0。若某個遮罩只有其中一個有效，請記下是哪個。
4. **錄一段 CSV**：開啟 Record，靜置 5 秒，拿起來晃 5 秒，放回桌面滑動 5 秒，再關閉 Record。執行：
   ```bash
   python3 Tools/analyze_capture.py ~/Library/Logs/JoyPointer/captures/<檔名>.csv
   ```
   重點看 `pkt/s`、`report lengths`、`motion_ts ≈ … ticks/s`（約 1,000,000 代表微秒，約 1,000 代表毫秒）。
5. **靜止測試**：平放桌上，執行 Rest Test 10 s，再執行 60 s。記下 bias、std、`|a|`（理想值約 4096），以及兩種比例尺下的漂移角度。
6. **比例尺測試**：先做一次 Rest Test 10 s（之後的旋轉測試會扣掉 bias），然後把 Joy-Con 平放，Start Rotation Test，沿桌面慢慢轉**整整一圈 360°**，再 Stop。看 `if you turned 360°` 那行的 counts per °/s，比較接近 133.3（JoyCon2Mac）還是 16.8（joy2-rs）。建議重複 2 到 3 次。
7. **軸向**：錄 CSV，分別只做「左右轉（yaw）」和「上下點頭（pitch）」，各 3 次，看哪個 gx/gy/gz 欄位變化最大、正負號為何。

## 目前狀態

**已驗證（不需硬體）**

- `./build.sh` 可以在 macOS 27.2 / Swift 6.4（arm64）上建置。
- `Tests/run.sh` 108/108 通過（解析器、診斷、P0-C 狀態機與姿態演算法）。刻意植入錯誤時測試會失敗：gyro 偏移弄錯、不扣 bias、yaw 方向反轉，都有被抓到。
- P0-C 模擬測試涵蓋：待機不輸出、R 置中開始、再按 R 停止並隱藏游標、第三次 R 重新校正並恢復游標、Y 置中並開始、追蹤中 Y 重新校正且不停止、X 畫筆只在追蹤中有效、筆跡分段與清除、C 一律恢復游標、C 停止後動作不再輸出、重新開始時不沿用舊姿態並以新螢幕中央為準、yaw/pitch 對應 x/y、握把旋轉 30° 時 yaw 仍水平、超出邊界時停在邊緣、bias 學習後靜止 10 秒不漂移（不扣 bias 的對照組會漂 100 px 以上）、平滑與死區、指向方向學習。
- `analyze_capture.py` 用合成 CSV 測過。

**實機已驗證（2026-11-30，右 Joy-Con 2，macOS 27.2，約 4 分鐘連續連線）**

- 遮罩 `0x17` 可以讓 **IMU 和光學同時輸出**：IMU 在每個封包都是 live，光學計數器同時正常變化，桌面滑鼠可用。
- 封包長度固定 63 bytes（0x3F），約 **67 封包/秒**（間隔約 15 ms），連線期間穩定。
- 0x00 計數器 ≈ 1,000 ticks/s，單位是**毫秒**；每個封包約前進 15。
- 0x2A motion 時間戳 ≈ 996,000 ticks/s，單位是**微秒**（和 Mac 時鐘約差 0.4%，屬正常晶振誤差），可以直接用來計算 dt。

- 加速度比例尺：平放靜止時 |a| = 4108 counts，符合 **4096 counts = 1 g**。平放時重力落在 **+x** 軸（x 4107、y 18、z 104）。
- 陀螺儀比例尺（一次 360° 手轉）：量到 **15.87 counts per °/s**，接近 joy2-rs 的 16.8，排除 JoyCon2Mac 的 133.3（如果是 133.3，代表那次只轉了 43°）。暫定採用常見的 ±2000 °/s 量程值 **16.384**，誤差在手轉角度的範圍內，還需要重複測試確認。
- 平放時沿桌面轉動，主要變化在 **gyro x**（和重力在 x 軸一致）。
- 靜止 10 秒（673 筆樣本）的 bias：x −2.55、y −14.28、z 11.96 counts，換算最大約 0.87 °/s，**不扣除的話 10 秒會漂約 8.7°**，所以 bias 估算是必要的。雜訊 std 只有 0.9 到 1.9 counts（約 0.06 到 0.11 °/s），很低。

**尚未驗證（需要實體 Joy-Con 2）**

- 陀螺儀比例尺的重複測試（目前只有一次）。
- 拿在手上指向螢幕時，yaw/pitch 分別對應哪個軸、正負號為何（若方向相反，用選單的 Invert Horizontal / Vertical 修正）。
- P0-C 實機：使用者回報手感良好（2026-11-30）。R 開關加隱藏游標、Y 校正、X 畫筆、ZR 紅點的最新版本尚待再次實測；2026-12-01 已在 PowerPoint 全螢幕播放中實測：空中指標、紅點、畫筆都能正常使用；Keynote、延遲、長按是否只觸發一次還沒正式測。
- 60 秒靜止漂移，以及 bias 是否隨溫度或時間改變。
- 測試時電池只剩約 5%（3463 mV），低電量是否影響數據未知。
- 任何連線、重連、睡眠的行為變化（沿用 JoyMouse，未改動）。

## 已知限制

- 沒有磁力計可以修正 yaw，長時間連續追蹤一定會漂移；設計上靠隨時按 Y 重新校正來處理（P0-C）。
- joy2-rs 在送出遮罩前還多送了一個子指令 `0x0C 0x03`；目前沒有送。如果所有遮罩都顯示 `all zero`，下一步就試這個。
- `ARCHS="arm64 x86_64" ./build.sh` 可建置通用版（Apple Silicon 與 Intel）；Intel Mac 上尚未實測。

## 和其他專案的差異（2026-12-01 調查）

把 Joy-Con 2 當 Mac 桌面滑鼠、Joy-Con 當簡報翻頁器，都已經有很多專案；JoyPointer 不重做這些，而是把它們組成一個**簡報工具**：

| 功能 | 已有的專案 | JoyPointer |
|---|---|---|
| Joy-Con 2 光學桌面滑鼠（macOS） | [JoyMouse](https://github.com/myles-dean/joymouse)、[NX2mac](https://github.com/Infinite00857/NX2mac)、[deskpuck](https://github.com/Pyronewbic/deskpuck)、[joyglide](https://github.com/opsthomaz/joyglide) | 直接沿用 JoyMouse |
| Joy-Con 2 陀螺儀游標（macOS） | NX2mac（拿起即用、按住置中）、[JoyCon2Mac](https://github.com/OZORDI/JoyCon2Mac)（需關閉 SIP） | 按一下就以「螢幕中央」校正並開始；以重力為準計算 yaw/pitch，握把歪斜也不會變斜；不需關閉 SIP |
| Joy-Con 翻頁器 | [ukyo-clicker](https://github.com/rafalkrol-xyz/ukyo-clicker)、[joycon2click](https://github.com/mscherer/joycon2click) 等 | A/B 換頁 |
| 雷射筆效果 | [joy-presenter](https://github.com/maruta/joy-presenter)、[Joycon_Presentation_Remote](https://github.com/leoshome/Joycon_Presentation_Remote)（初代 Joy-Con、Windows/PowerPoint） | Joy-Con 2、macOS；紅點是系統層的覆蓋層，不依賴簡報軟體，並同時隱藏系統游標 |
| 在畫面上畫線標註 | 未找到 Joy-Con 方案 | 按住 X 畫、按蘑菇頭清除 |
| 實測協定資料 | 各專案的陀螺儀比例尺互相矛盾 | 實測記錄見上方「實機已驗證」 |

調查範圍是 GitHub 與網路搜尋，不保證沒有遺漏。

## 致謝與聲明

- 程式基底：[myles-dean/joymouse](https://github.com/myles-dean/joymouse)（MIT），其藍牙協定程式碼改寫自 [WaveBird](https://github.com/murphyjt/wavebird)（MIT）。詳見 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)。
- 協定研究：[ndeadly/switch2_controller_research](https://github.com/ndeadly/switch2_controller_research)、[joy2-rs](https://github.com/2vincentLin/joy2-rs)、[JoyCon2Mac](https://github.com/OZORDI/JoyCon2Mac)。
- 本專案與 Nintendo 無關，也未經其認可或贊助。Joy-Con 與 Nintendo Switch 為 Nintendo 的商標。
- 紅點與停止追蹤時隱藏游標，使用了 macOS 未公開的 WindowServer 屬性 `SetsCursorInBackground`（執行時才查找，找不到時游標維持顯示），未來系統更新可能失效。

