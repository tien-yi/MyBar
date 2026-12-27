# MyBar

[English](README.md) | **繁體中文**

自製的 MacBook Pro Touch Bar 小工具：細線條圖示、媒體控制、App 捷徑，切到 Word 等 App 時自動讓回原生 Touch Bar。**不需要「輔助使用」權限。**

![MyBar 在 Touch Bar 上的樣子](screenshots/zh/touchbar.png)

以下都是 Touch Bar 和選單的實際截圖，只有歌名換成範例文字。

## 功能

**在亮度或音量鍵上左右滑，會展開滑桿：**

![亮度滑桿](screenshots/zh/slider.png)

**切到 Word 等 App 時，自動縮成右側顯示時間的一格，其餘空間讓給原生 Touch Bar。** 點一下時間可以展開：

![縮小後的 MyBar](screenshots/minimized.png)

### 按鍵（由左到右）

| 按鍵 | 功能 |
|---|---|
| ⌄ | 收回 MyBar，改用原生 Touch Bar |
| 相機 | 開啟「截圖」 |
| 播放／暫停 | 控制 macOS 的「正在播放」，包含網頁播放器 |
| 歌名 | 點一下到播放頁面；往左滑是下一首，往右滑是上一首 |
| App 圖示 | 打開或切換到該 App |
| 亮度 | 每按一次約 3%，共 32 級；左右滑動可無級調整 |
| 音量 | 每按一次約 6%，共 16 級；左右滑動可無級調整 |
| 日期時間 | 長按讓 Mac 睡眠 |

### 選單列設定

<img src="screenshots/zh/menu.png" width="290" alt="MyBar 選單">

- **自訂 App 捷徑**：加入、移除、左右移動，最多 8 個。
- **自訂使用原生 Touch Bar 的 App**：切到這些 App 時，MyBar 自動讓位。預設是 Word、Excel、PowerPoint。
- **所有 App 都用原生 Touch Bar**：重開 MyBar 後會恢復成關閉。
- **圖示與文字跟隨螢幕亮度**：螢幕變暗時，MyBar 的內容也變暗。
- **登入時自動開啟**

### 語言

介面有繁體中文和英文，依 macOS 的語言順序自動選擇，其他語言會顯示英文。想單獨指定 MyBar 的語言，到「系統設定 → 一般 → 語言與地區 → 應用程式」加入 MyBar，選好後重新打開它。

## 系統需求

- 有 Touch Bar 的 Apple 晶片 MacBook Pro
- macOS 14.2 以上

只在 13 吋 M2 MacBook Pro、macOS 27.3 上測試過，其他機型和版本沒有試過。

## 安裝

### 從原始碼編譯（建議）

需要 Apple 的 Command Line Tools。還沒安裝的話，先執行 `xcode-select --install`。

1. 按這一頁的 **Code → Download ZIP** 下載並解壓縮，或用 `git clone`。
2. 在終端機進入該資料夾，執行：

   ```sh
   sh build.sh
   ```

3. 把產生的 `MyBar.app` 拖到「應用程式」，然後打開。
4. 點選單列的 MyBar 圖示，勾選「登入時自動開啟」。

### 下載編譯好的版本

到 **Releases** 下載 `MyBar-1.8.zip`。這個 App 沒有 Apple 開發者簽章，也沒有經過 Apple 公證，在別台 Mac 上可能會被系統擋下。遇到這種情況，請改用上面的方法自行編譯。

不要和 MTMR 等其他 Touch Bar 工具同時執行，它們會搶同一條 Touch Bar。

## 權限與隱私

- 不需要「輔助使用」權限。
- 在 Safari 播放時點歌名，macOS 會詢問是否允許 MyBar 控制 Safari，用來切到正在播放的分頁。MyBar 只在點歌名時比對分頁的名稱和網址，不儲存，也不傳送。不允許的話，只有這個功能沒有作用。
- MyBar 本身不連線到網路，設定只存在你的 Mac 裡。
- 更新或重新編譯後，macOS 可能會再詢問一次 Safari 的權限。

## 已知限制

- 用 Safari 以外的瀏覽器播放，或找不到分頁時，點歌名不會有動作。播放／暫停和切歌不受影響。
- macOS 只給第三方 App 一格固定寬度的位置，所以縮小後只能顯示時間，也不能移到最右邊。
- MyBar 使用 Apple 未公開的功能（Touch Bar、亮度、播放控制），macOS 大改版後可能需要修正，也不能上架 App Store。

## 檔案

| 檔案 | 內容 |
|---|---|
| `main.swift` | 全部的程式 |
| `Private.h` | Apple 未公開的 Touch Bar 功能宣告 |
| `Info.plist` | App 名稱、版本等資訊 |
| `en.lproj`、`zh-Hant.lproj` | 權限詢問視窗的英文和中文說明 |
| `build.sh` | 編譯並產生 `MyBar.app` |

## 移除

先在選單取消「登入時自動開啟」，結束 MyBar，再把 `MyBar.app` 丟到垃圾桶。

## 版本

- **1.8**：新增英文介面，依系統語言自動切換。
- **1.7.1**：左右滑歌名的方向對調。
- **1.7**：點歌名改為到播放頁面，左右滑歌名切換上一首／下一首。
- **1.6**：整體調亮，螢幕較暗時仍看得清楚。
- **1.5**：在亮度或音量鍵上左右滑動，會展開滑桿做無級調整。
- **1.4**：亮度改為 32 級；改由系統通知更新歌名，沒播歌時更省電。
- **1.3**：縮小時的小格只顯示時間，字放大。
- **1.2**：亮度、音量、播放等線條按鈕調亮。
- **1.1**：播放／暫停改成細線條圖示。
- **1.0**：第一版。

## 授權

採用 [MIT 授權](LICENSE)：可以自由使用、修改和散布，但要保留著作權與授權聲明。軟體依現狀提供，不附任何保證。

程式由 Claude Code 協助撰寫。
