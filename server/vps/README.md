# Hydros Speaker YouTube Audio API (VPS Deployment)

Production FastAPI + `yt-dlp` + `bgutil-ytdlp-pot-provider` + `ffmpeg` stack for a Linux VPS using Docker Compose.

## Quick Start on VPS

```bash
git clone https://github.com/vietdai-bk/esp32_radio_sd_bluetooth_speaker.git
cd esp32_radio_sd_bluetooth_speaker/server/vps
docker compose up -d --build
```

Verify:

```bash
curl http://127.0.0.1:8000/health
curl -I "http://127.0.0.1:8000/audio?v=dQw4w9WgXcQ"
```

Open port `8000` (or put Nginx/Caddy HTTPS in front of `127.0.0.1:8000`), then paste `http://<your-vps-ip>:8000` (or `https://yt.yourdomain.com`) into **Hydros Speaker → Kết nối → Server YouTube → Cài đặt**.

## Optional: Add `cookies.txt` if VPS IP is flagged by YouTube

If YouTube still asks `Sign in to confirm you're not a bot` on your VPS IP, export `cookies.txt` and mount it or set `YT_COOKIES` in `.env`, then restart:

```bash
docker compose restart hydros-yt-api
```
