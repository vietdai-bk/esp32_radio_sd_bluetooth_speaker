---
title: Hydros Speaker YouTube Audio API
emoji: 🔊
colorFrom: yellow
colorTo: gray
sdk: gradio
sdk_version: 4.44.0
app_file: app.py
pinned: false
---

# Hydros Speaker — YouTube Audio Backend (Hugging Face Spaces - Free Gradio)

FastAPI + Gradio + `yt-dlp` + `ffmpeg` microservice that extracts ADTS `.aac` audio for the **Hydros Speaker** Flutter app on Hugging Face's free CPU basic tier.

## Deploy on Hugging Face Spaces (Free)

1. Go to [huggingface.co/new-space](https://huggingface.co/new-space).
2. Choose **Space SDK: Gradio** (`Blank`), Hardware: **CPU basic (free)**.
3. Upload the files from `server/` (`app.py`, `requirements.txt`, `packages.txt`, `README.md`) to your Space.
4. *(Optional)*: In **Space Settings → Variables and secrets**, add a Secret named `YT_COOKIES` containing your exported `cookies.txt` content if YouTube asks for bot verification on cloud IPs.
5. Copy your Space URL (e.g. `https://<username>-<space-name>.hf.space`) and paste it into the **Hydros Speaker** app (**Kết nối → Server YouTube → Cài đặt**).
