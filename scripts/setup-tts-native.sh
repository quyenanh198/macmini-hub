#!/bin/bash
# Tạo venv native cho tts-studio trên macOS (M4). Chạy lại được, idempotent.
set -euo pipefail

TTS_REPO="${TTS_REPO:-$HOME/TTS-Studio}"
VENV="$TTS_REPO/.venv-native"
HUB_REPO="${HUB_REPO:-$HOME/macmini-hub}"
DATA_ROOT="$(grep "^DATA_ROOT=" "$HUB_REPO/.env" 2>/dev/null | cut -d= -f2- || true)"
DATA="${TTS_STUDIO_DATA:-${DATA_ROOT:-/Volumes/hubdata}/TTSStudio}"

export PATH="$HOME/.local/bin:$PATH"
command -v uv >/dev/null || { echo "cần uv: curl -LsSf https://astral.sh/uv/install.sh | sh"; exit 1; }
[ -d "$TTS_REPO" ] || git clone https://github.com/quyenanh198/TTS-Studio.git "$TTS_REPO"
git -C "$TTS_REPO" pull --ff-only

uv venv --python 3.12 --clear "$VENV"
# torch 2.8 (MPS ổn định): torchaudio >=2.9 chuyển sang torchcodec, đòi FFmpeg shared dylibs
# không có trên máy này — 2.8 còn backend soundfile nên load audio chạy được.
uv pip install --python "$VENV/bin/python" "torch==2.8.0" "torchaudio==2.8.0" soundfile
# app tự cài thêm gói (f5-tts, seed-vc, GPU wheels…) bằng `python -m pip` — venv uv không kèm pip, phải seed
uv pip install --python "$VENV/bin/python" pip
uv pip install --python "$VENV/bin/python" -r "$TTS_REPO/requirements.txt"
# container lấy ffmpeg qua apt; native không có apt nên dùng binary đóng gói sẵn của imageio-ffmpeg (fallback trong ffmpeg.py)
uv pip install --python "$VENV/bin/python" imageio-ffmpeg

# ffmpeg + ffprobe thật (static arm64, ffmpeg 7.0) vào thư mục bundled-binary của app —
# thắng fallback imageio trong ffmpeg.py và có cả ffprobe (imageio không kèm).
uv pip install --python "$VENV/bin/python" static-ffmpeg
if [ ! -x "$DATA/bin/ffmpeg/ffprobe" ]; then
  FF=$("$VENV/bin/python" -c 'import static_ffmpeg.run as r; print(" ".join(r.get_or_fetch_platform_executables_else_raise()))' | tail -1)
  mkdir -p "$DATA/bin/ffmpeg"
  cp $FF "$DATA/bin/ffmpeg/"
  chmod +x "$DATA/bin/ffmpeg/ffmpeg" "$DATA/bin/ffmpeg/ffprobe"
fi

# Build SPA once (native uvicorn serves frontend/dist); host has no node — use docker.
if [ ! -f "$TTS_REPO/frontend/dist/index.html" ]; then
  docker run --rm -v "$TTS_REPO/frontend":/f -w /f node:22-slim sh -c 'npm ci && npm run build'
fi

mkdir -p "$DATA"
echo "OK. Test: TTS_STUDIO_DATA=$DATA $VENV/bin/python -c 'import torch; print(torch.backends.mps.is_available())'"
