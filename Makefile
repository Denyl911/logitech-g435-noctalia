CARGO ?= cargo
BIN := helper/target/release/g435d

.PHONY: build test install install-udev e2e clean

build:
	cd helper && $(CARGO) build --release

test:
	cd helper && $(CARGO) test

install: build
	install -Dm755 $(BIN) ~/.local/bin/g435d

install-udev:
	sudo ./packaging/install-udev.sh

e2e: build
	./tests/e2e.sh

clean:
	cd helper && $(CARGO) clean