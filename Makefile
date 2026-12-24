.PHONY: all build test verify setup-wine clean

all: build

build:
	@bash "$(CURDIR)/scripts/build-linux.sh"

test: verify

verify:
	@bash "$(CURDIR)/scripts/verify-linux.sh"

setup-wine:
	@bash "$(CURDIR)/scripts/setup-wine-war3.sh" $(if $(WAR3),--war3-path "$(WAR3)",--check-only)

clean:
	rm -rf Development/Component/logs/*.j Development/Component/logs/*.log linux/src/jasshelper/build
