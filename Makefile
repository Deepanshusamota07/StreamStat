.PHONY: build test
build:
	bash streamstat.sh --build

test: build
	bash -n streamstat.sh
	bash -n tests/run.sh
	bash tests/run.sh
