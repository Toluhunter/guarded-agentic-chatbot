FROM python:3.12-alpine

RUN pip install --no-cache-dir "websockets>=12,<14"

WORKDIR /app
COPY loadtest.py .

CMD ["python", "loadtest.py"]
