FROM golang:1.21-alpine AS builder
WORKDIR /src
COPY go.mod go.sum ./
RUN go mod download
COPY . .
RUN CGO_ENABLED=0 go build -trimpath -ldflags="-s -w" -o /out/roon-ohos-gateway ./cmd/gateway

FROM alpine:3.20
RUN apk add --no-cache ffmpeg ca-certificates tzdata
WORKDIR /app
COPY --from=builder /out/roon-ohos-gateway /usr/local/bin/roon-ohos-gateway
VOLUME ["/app/data"]
EXPOSE 9400
ENV ROON_OHOS_LISTEN=:9400 \
    ROON_DATA_DIR=/app/data \
    ROON_AUDIO_SOURCE=slimproto \
    ROON_DEFAULT_CODEC=opus
ENTRYPOINT ["roon-ohos-gateway"]
