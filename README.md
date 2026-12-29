# Wibuku Remote App Bridge

Arsitektur 2-HP (iPhone <-> Android LSPosed) untuk menonton anime dari aplikasi Android `wibuku.app.wibuku` di iPhone tanpa PC/VPS.

## Arsitektur & Pemisahan Ketat
- **`android-lsposed/`**: Satu-satunya pihak yang berkomunikasi dengan server Wibuku. Menangkap session headers, device hash, Firebase App Check, dan Base API URL dinamis via hook `java.net.HttpURLConnection`, serta menjalankan embedded HTTP server di port `8787` + mDNS `_wibuku-bridge._tcp.`.
- **`ios-client/`**: Aplikasi SwiftUI + AVKit yang **hanya** berkomunikasi dengan Android Bridge di port `8787` (Auto-Scan Bonjour + LAN subnet scan, Tailscale, atau Manual). Tidak ada konfigurasi atau request langsung ke server Wibuku dari iOS.

## Build Artifacts (GitHub Actions)
Workflow `.github/workflows/build.yml` menghasilkan:
- `wibuku-bridge-android.apk` (LSPosed Module)
- `WibukuRemote-unsigned.ipa` (iOS Client unsigned)
