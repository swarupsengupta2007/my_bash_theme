CC ?= cc
CFLAGS ?= -O2 -pipe
WARN := -Wall -Wextra -Werror -std=c11 -D_FORTIFY_SOURCE=2 -fstack-protector-strong

ITER ?= 20

# The release bundle: only what runs, with a static bin/bt-ARCH for every
# architecture on offer.
VERSION ?= $(shell git describe --tags --always --dirty)
BUNDLE := install.sh theme.bash render.bash config.bash

.PHONY: all bench clean dist

all: bin/bt

bin/bt: src/bt.c src/hist.c src/tick.c src/vcs.c src/shell.c src/lat.c src/bt.h
	@mkdir -p bin
	$(CC) $(CFLAGS) $(WARN) $(LDFLAGS) -o $@ $(filter %.c,$^) -lutil

bench: bin/bt
	@printf 'enter, outside git: '; bin/bt lat -n $(ITER) -d / -- bash --rcfile $(CURDIR)/bench/rc.bash -i
	@printf 'enter, inside git:  '; bin/bt lat -n $(ITER) -d $(CURDIR) -- bash --rcfile $(CURDIR)/bench/rc.bash -i

dist:
	@ls bin/bt-* >/dev/null
	rm -rf dist
	mkdir -p dist/my_bash_theme/bin
	cp $(BUNDLE) dist/my_bash_theme
	install -m 755 bin/bt-* dist/my_bash_theme/bin
	printf '%s\n' '$(VERSION)' >dist/my_bash_theme/VERSION
	tar -C dist --sort=name --owner=0 --group=0 --numeric-owner -czf dist/my_bash_theme.tar.gz my_bash_theme
	rm -r dist/my_bash_theme
	cd dist && sha256sum my_bash_theme.tar.gz >my_bash_theme.tar.gz.sha256

clean:
	rm -rf bin dist
