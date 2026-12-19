# HoloCubicCompanion (iOS SwiftUI)

專為 **Holocubic Crystal (clocteck-cubic)** 設計的無損伴侶 iOS App 原始碼，100% 對接小電視原生 `/api/system/fs/*` 與 `/hidpad/` 介面，不破壞任何原廠韌體。

## 功能一覽
1. **🎮 模擬器 ROM 與存檔管理 (`GamesView`)**
   - 即時讀取 `/api/system/fs/usage` 顯示小電視 SD 卡可用容量、已用空間與進度條。
   - 一鍵從 iPhone「檔案」App 匯入 `.nes`、`.gb`、`.gbc`、`.md`、`.gen`、`.bin`、`.gg`、`.sms`、`.pce` 等 ROM，自動分類上傳至 `/sd/roms/<platform>/`。
   - 支援備份下載與還原上傳遊戲存檔（`.sav` / `.srm` / `.state`），並支援左滑刪除檔案。
2. **🕹️ 無線手把 (`GamepadView`)**
   - 內嵌 `/hidpad/` 網頁手把並自動鎖定螢幕常亮，連上小電視熱點即可直接操作。
3. **🎬 影片自動裁切縮放上傳 (`VideoUploadView`)**
   - 透過 iOS 原生 `AVFoundation` 將相簿任意影片自動裁切縮放為 `320×240` (24 FPS MP4)，直接上傳至 `/sd/videos/`。

## 如何在 Mac 上編譯安裝到 iPhone
1. 在 Mac 開啟 **Xcode** → **File → New → Project → iOS App**（Interface 選 `SwiftUI`，Language 選 `Swift`，專案名稱 `HoloCubicCompanion`）。
2. 將本資料夾的 4 個 `.swift` 檔案覆蓋/拖入專案中。
3. 在 `Info.plist` 加入以下兩項權限設定（讓 App 能存取 `http://192.168.18.1` 明文區網與 iPhone 相簿）：
   - `NSAppTransportSecurity` → `NSAllowsLocalNetworking` = `YES`
   - `NSPhotoLibraryUsageDescription` = `選取影片並裁切轉檔後傳送至透明小電視`
4. 插上 iPhone、選擇您的 Apple ID（免費個人帳號即可簽章安裝 7 天）並按下 **Run (⌘R)** 即可安裝使用！
