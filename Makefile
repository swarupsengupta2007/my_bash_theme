CC ?= cc
CFLAGS ?= -O2 -pipe
WARN := -Wall -Wextra -Werror -std=c11 -D_FORTIFY_SOURCE=2 -fstack-protector-strong

ITER ?= 20

.PHONY: all bench clean

all: bin/bt-hist bin/bt-tick

bin/bt-hist: src/bt-hist.c
	@mkdir -p bin
	$(CC) $(CFLAGS) $(WARN) -o $@ $<

bin/bt-tick: src/bt-tick.c
	@mkdir -p bin
	$(CC) $(CFLAGS) $(WARN) -o $@ $<

bin/ptylat: bench/ptylat.c
	@mkdir -p bin
	$(CC) $(CFLAGS) $(WARN) -o $@ $< -lutil

bench: bin/bt-hist bin/ptylat
	@printf 'enter, outside git: '; bin/ptylat -n $(ITER) -d / -- bash --rcfile $(CURDIR)/bench/rc.bash -i
	@printf 'enter, inside git:  '; bin/ptylat -n $(ITER) -d $(CURDIR) -- bash --rcfile $(CURDIR)/bench/rc.bash -i

clean:
	rm -rf bin
