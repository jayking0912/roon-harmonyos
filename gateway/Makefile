UNAME_S := $(shell uname -s)
LDFLAGS :=
ifeq ($(UNAME_S),Darwin)
	LDFLAGS = -ldflags="-linkmode=external"
endif

.PHONY: test build run clean

test:
	go test -v -race $(LDFLAGS) -cover ./...

build:
	mkdir -p bin
	go build $(LDFLAGS) -o bin/roon-ohos-gateway ./cmd/gateway
ifeq ($(UNAME_S),Darwin)
	codesign -f -s - bin/roon-ohos-gateway
endif

run: build
	./bin/roon-ohos-gateway

clean:
	rm -rf bin coverage.out
