---
title: Hydros Speaker YouTube Audio API
emoji: 🔊
colorFrom: yellow
colorTo: gray
sdk: docker
app_port: 7860
pinned: false
---

# Hydros Speaker — YouTube Audio Backend (Hugging Face Spaces)

FastAPI + `yt-dlp` + `ffmpeg` microservice that extracts ADTS `.aac` audio for the **Hydros Speaker** Flutter app.

## Deploy on Hugging Face Spaces (Free)

1. Go to [huggingface.co/new-space](https://huggingface.co/new-space).
2. Choose **Space SDK: Docker** (`Blank`), Hardware: **CPU basic (free)**.
3. Upload the files from `server/` (`Dockerfile`, `requirements.txt`, `app.py`, `README.md`) to your Space.
4. *(Optional, recommended if YouTube asks for bot verification on cloud IPs)*: In **Space Settings → Variables and secrets**, add a Secret named `YT_COOKIES` containing your exported `cookies.txt` content.
5. Copy your Space URL (e.g. `https://<username>-<space-name>.hf.space`) and paste it into the **Hydros Speaker** app (**Kết nối → Server YouTube**).
