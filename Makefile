.PHONY: check build test
check:
	bash -n streamstat.sh

build: check

test: check
	bash -n tests/run.sh
	bash tests/run.sh
