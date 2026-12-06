# Campaign X (v13) loader image: CPU-only PyTorch, safetensors and numpy pinned and
# baked in, so the pod needs no network at run time.
FROM python:3.12-slim
RUN pip install --no-cache-dir --index-url https://download.pytorch.org/whl/cpu torch==2.5.1 \
 && pip install --no-cache-dir safetensors==0.4.5 numpy==2.1.3 \
 && python -c "import torch, safetensors, numpy; print(torch.__version__, safetensors.__version__, numpy.__version__)"
COPY loader.py files.json /app/
CMD ["sleep", "infinity"]
