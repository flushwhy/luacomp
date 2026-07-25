.PHONY: build test clean
build:
	dune build
	cp -f _build/default/compiler/main.exe luacomp
test: build
	sh tests/run.sh
clean:
	dune clean
	rm -f luacomp
