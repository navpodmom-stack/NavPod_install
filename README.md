# NavPod 測站安裝包

適用於 Raspberry Pi 5、Raspberry Pi OS 64-bit 和透過 USB 或 UART 連接的 u-blox ZED-F9P。安裝器會配置開機錄製 UBX、每五分鐘更新狀態 CSV、每日清理舊檔，並可啟用 Syncthing 和狀態回傳排程。請先在一台測站驗收，再部署到其他站。

## 1. 設定 F9P

1. 將 GNSS 天線置於能收訊的位置，用符合板子和天線接頭的線材連接。用 USB 資料線把 F9P 連到 Windows 電腦，在 [u-center](https://www.u-blox.com/en/product/u-center) 選擇對應的連接埠，先確認有收到衛星訊號。
2. 在設定頁面將 `UBX-RXM-RAWX` 和 `UBX-RXM-SFRBX` 啟用於 **USB**。若 USB 只供這個記錄器使用，停用同一介面的 NMEA 輸出。需要 UART1 備援時，再依板型設定 UART1 的訊息和鮑率。
3. 將量測週期設為 100 ms，確認每次量測都產生一個導航週期，時間基準設 GPS。送出並儲存設定，拔插後確認 RAWX 約每秒 10 筆、SFRBX 有輸出。
4. 將 F9P 改接 Raspberry Pi。若板子透過 USB 橋接到 UART，請查板商文件，並讓 `--baud` 與該 UART 設定一致。原生 USB 和 UART 的介面說明可查 [ZED-F9P 整合手冊](https://content.u-blox.com/sites/default/files/ZED-F9P_IntegrationManual_UBX-18010802.pdf)。

## 2. 安裝 Raspberry Pi OS

用 [Raspberry Pi Imager](https://www.raspberrypi.com/documentation/computers/imager.html) 選 Raspberry Pi 5 與 Raspberry Pi OS 64-bit，將映像寫入 microSD。預先設定主機名稱、使用者、網路與 Asia/Taipei 時區。要遠端操作時，在 Imager 設定 SSH 或 Raspberry Pi Connect，並用自己的帳戶完成配對。

## 3. 安裝測站服務

將本資料夾內的檔案放到 GitHub 儲存庫根目錄。以下的 `OWNER/navpod-install` 是要換成實際儲存庫網址的範例。也可把發行版 ZIP 傳到 Pi 解壓縮後，直接進入資料夾執行最後一行。

```bash
git clone https://github.com/OWNER/navpod-install.git
cd navpod-install
sudo bash install.sh --syncthing
```

- 預設用執行 sudo 的使用者，讀取 `/dev/ttyACM0`，儲存於該使用者家目錄下的 `navpod_raw/`。可指定 `--user`、`--device` 和 `--baud`。若裝置有固定識別連結，優先用 `ls -l /dev/serial/by-id/` 找到的路徑。
- 使用 UART 的 ciapi 測站可執行下列指令。先確認 `/dev/ttyAMA3` 已啟用、未被序列主控台或其他記錄器佔用，並讓 F9P 在所連 UART 上以 460800 輸出所需的 UBX 訊息。在 Syncthing 共享中也用同一個資料目錄。

  ```bash
  sudo bash install.sh --user ciapi --device /dev/ttyAMA3 --baud 460800 --data-dir /home/ciapi/NavPod --syncthing
  ```

- 記錄器執行期間保持序列埠開啟，每到 UTC 整點就結束上一檔。日期目錄和檔名使用 UTC，檔名時間為該檔第一個完整封包的接收時間。跨整點的封包完整寫在收到最後一段資料的那一小時。第一檔可能不足一小時，沒有收到有效封包的時段不會產生空檔。
- 安裝器以 Raspberry Pi OS 的 APT 套件來源安裝選用的 Syncthing。若現有站點使用 Syncthing 官方套件來源，可先依[官方 APT 說明](https://apt.syncthing.net/)設定，安裝器會沿用已安裝的程式。
- 可用同一組參數重跑。設定值以本次參數為準。正常停止時會完成當前檔案，異常中斷的檔案可能留為 `.ubx.tmp`。重新安裝會重啟錄製服務，請在維護時段執行。
- 舊站升級前，先備份站上腳本和資料，安排維護時段。以原安裝帳號執行 `crontab -e`，並用 `sudo crontab -e` 檢查 root 的排程，移除舊的 `aotodelete.sh` 和向 `navpod_direct` 回傳的 rsync 排程。新 timer 會接手。若舊站有自訂 systemd override，先用 `systemctl cat navpod-uart-logger.service`、`systemctl cat navpod-status.service` 和 `systemctl cat navpod-status.timer` 確認相容性。
- 測站每天本機時間 03:00 清理超過 45 天的 `.ubx`、3 天的 `.ubx.tmp` 和 15 天的狀態 CSV。狀態 CSV 仍使用本機日期與時間。

## 4. 同步 UBX 到中央接收電腦

1. 在測站開啟 Syncthing 管理頁 `http://127.0.0.1:8384`。遠端操作可從工作電腦執行 `ssh -L 8384:127.0.0.1:8384 USER@PI_HOST`，再開啟同一網址。
2. 測站與中央接收電腦（原文件的「NavPod 媽媽」）互換裝置 ID 並核准。測站將 `navpod_raw/` 作為資料夾共享，類型選「僅傳送」，每站選不同的資料夾 ID。在該資料夾的「忽略樣式」加入 `*.ubx.tmp`，避免同步錄到一半的檔案。
3. 中央端接受共享，選各站專用目錄和「僅接收」。要長期保存時，請把已完成的檔案另外備份到同步資料夾外。來源端的清檔會透過 Syncthing 傳遞，即使中央資料夾設為僅接收。參見 [Syncthing FAQ](https://docs.syncthing.net/users/faq.html)。

## 5. 將狀態 CSV 送到彙整站

### 路線 A：由中央接收電腦轉送

在中央接收電腦把這一站的 Syncthing 共享再分享給彙整站。在彙整站按每站分開接收，類型設「僅接收」，並設定下列忽略樣式，僅接收 `status/`。

```text
!/status
!/status/**
*
```

### 路線 B：測站經 Tailscale 直接回傳

1. 彙整站需有 Linux、OpenSSH 伺服器、rsync 和一個可寫入自己家目錄的接收帳號。依 [Tailscale Linux 安裝說明](https://tailscale.com/docs/install/linux) 將測站與彙整站加入同一 Tailnet，授權測站連線到彙整站的 SSH。下例用一般 OpenSSH 金鑰驗證。
2. 在測站以第 3 節的服務使用者登入。先確認彙整站的 SSH host key 指紋。若還沒有 SSH 金鑰，使用 `ssh-keygen -t ed25519` 建立專用金鑰，並設定 SSH 讓服務能在無人值守時使用它。以下的帳號、主機與站名都需換成實際值。

```bash
ssh-copy-id collector@collector-host
ssh collector@collector-host 'mkdir -p "$HOME/navpod_direct/taipei-01/status"'
sudo bash install.sh --syncthing --station taipei-01 --status-target collector@collector-host
sudo systemctl start navpod-status-sync.service
```

如果彙整站是全新的 Raspberry Pi OS 或 Debian，先在彙整站執行 `sudo apt update`、`sudo apt install openssh-server rsync` 和 `sudo systemctl enable --now ssh`，並建立要用於接收資料的非 root 帳號。

安裝器先驗證無互動 SSH、遠端目錄和 rsync，再啟用每五分鐘的傳輸。彙整站上的舊 CSV 會保留，即使測站已清掉同名檔案。彙整站儀表板與將資料發布到 GitHub 的流程，仍待原手冊補齊。此 GitHub 儲存庫用來發行安裝程式。

## 6. 驗收

```bash
systemctl status navpod-uart-logger.service
systemctl list-timers 'navpod-*'
journalctl -u navpod-uart-logger.service -n 30 --no-pager
find "$HOME/navpod_raw" -name '*.ubx.tmp' -size +0c
tail -n 2 "$HOME/navpod_raw/status/status_$(date +%Y%m%d).csv"
```

若使用自訂資料目錄，請將上面指令中的 `"$HOME/navpod_raw"` 換成該路徑。確認接上 F9P 後 `.ubx.tmp` 會增大，下一個 UTC 整點後出現正式 `.ubx`。狀態 CSV 應有 16 欄且每五分鐘新增一列。重開機後再檢查服務與排程，並在選定的中央端確認有收到檔案。若使用直傳，從 `journalctl -u navpod-status-sync.service` 查看傳輸結果。驗收時應確認檔案內有 RAWX 與 SFRBX，並檢查前後檔案的 RAWX 觀測時間是否連續。
