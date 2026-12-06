# Native grinder: libsecp256k1 + pthreads hot loop.
# Build: make -C native/grinder
# Output: native/grinder/satoshi-grind

ROOT := $(abspath .)
THIRD_PARTY := $(ROOT)/third_party
# bitcoin-core/secp256k1 v0.8.0. See README.md for release provenance.
SECP_COMMIT := 6e2c8bc4ecdc6e71dbe7a368f360d8d453ce435d
SECP := $(THIRD_PARTY)/secp256k1
SECP_BUILD := $(THIRD_PARTY)/secp256k1-build/$(SECP_COMMIT)
SECP_LIB := $(SECP_BUILD)/lib/libsecp256k1.a

CC ?= cc
CFLAGS ?= -O3 -std=c11 -Wall -Wextra -Wno-unused-parameter
CFLAGS += -I$(SECP)/include -I$(ROOT)
# Let the compiler emit real per-object header deps instead of hand-listing
# every header on the pattern rule (which rebuilt both binaries on any edit).
CFLAGS += -MMD -MP
LDFLAGS ?=
LIBS := $(SECP_LIB) -lpthread

UNAME_S := $(shell uname -s)
ifeq ($(UNAME_S),Linux)
  LIBS += -lrt
  # glibc hides the POSIX clocks when compiling in strict C11 mode.
  main.o kangaroo.o: CFLAGS += -D_POSIX_C_SOURCE=200809L
endif

SRCS := main.c hash.c set.c walk.c
OBJS := $(SRCS:.c=.o)
BIN := satoshi-grind

# walk.c is the one TU that includes libsecp256k1's internal headers. Scope the
# src/ include to this object only — a global -I would put secp256k1's own
# hash.h ahead of ours on the search path for every other file here.
# -Wno-unused-function: we pull in whole field/group impls but use a few ops.
walk.o: CFLAGS += -I$(SECP)/src -Wno-unused-function

KANGAROO_SRCS := kangaroo.c kangaroo_main.c
KANGAROO_OBJS := $(KANGAROO_SRCS:.c=.o)
KANGAROO_BIN := satoshi-kangaroo

.PHONY: all clean distclean secp secp-checkout selftest bench kangaroo

all: $(BIN) $(KANGAROO_BIN)

# Check even on incremental builds. An order-only dependency keeps this
# verification from forcing the archive and both binaries to rebuild.
secp-checkout:
	@set -eu; \
	if [ ! -e "$(SECP)" ] && [ ! -L "$(SECP)" ]; then \
	  echo "Fetching libsecp256k1 $(SECP_COMMIT)..."; \
	  mkdir -p "$(THIRD_PARTY)"; \
	  mkdir "$(SECP)"; \
	  trap 'rm -rf "$(SECP)"' EXIT; \
	  git -C "$(SECP)" init --quiet; \
	  git -C "$(SECP)" fetch --depth 1 --no-tags https://github.com/bitcoin-core/secp256k1.git "$(SECP_COMMIT)"; \
	  git -C "$(SECP)" checkout --quiet --detach "$(SECP_COMMIT)"; \
	  trap - EXIT; \
	fi; \
	actual=unavailable; \
	if [ -e "$(SECP)/.git" ]; then \
	  actual=$$(git -C "$(SECP)" rev-parse --verify HEAD 2>/dev/null) || actual=unavailable; \
	fi; \
	if [ "$$actual" != "$(SECP_COMMIT)" ]; then \
	  echo "libsecp256k1: expected $(SECP_COMMIT), found $$actual at $(SECP). Move the checkout aside and retry." >&2; \
	  exit 1; \
	fi; \
	changes=$$(git -C "$(SECP)" status --porcelain --untracked-files=normal); \
	if [ -n "$$changes" ]; then \
	  echo "libsecp256k1: checkout at $(SECP) has local changes. Move it aside and retry." >&2; \
	  exit 1; \
	fi

$(SECP_LIB): Makefile | secp-checkout
	cmake -S $(SECP) -B $(SECP_BUILD) \
	  -DCMAKE_BUILD_TYPE=Release \
	  -DBUILD_SHARED_LIBS=OFF \
	  -DSECP256K1_ENABLE_MODULE_ECDH=OFF \
	  -DSECP256K1_ENABLE_MODULE_RECOVERY=OFF \
	  -DSECP256K1_ENABLE_MODULE_EXTRAKEYS=OFF \
	  -DSECP256K1_ENABLE_MODULE_SCHNORRSIG=OFF \
	  -DSECP256K1_ENABLE_MODULE_ELLSWIFT=OFF \
	  -DSECP256K1_ENABLE_MODULE_MUSIG=OFF \
	  -DSECP256K1_ENABLE_MODULE_SILENTPAYMENTS=OFF \
	  -DSECP256K1_BUILD_BENCHMARK=OFF \
	  -DSECP256K1_BUILD_TESTS=OFF \
	  -DSECP256K1_BUILD_EXHAUSTIVE_TESTS=OFF \
	  -DSECP256K1_BUILD_CTIME_TESTS=OFF \
	  -DSECP256K1_BUILD_EXAMPLES=OFF
	cmake --build $(SECP_BUILD) -j$$(sysctl -n hw.ncpu 2>/dev/null || nproc 2>/dev/null || echo 4)
	touch -c $@

secp: $(SECP_LIB)

%.o: %.c $(SECP_LIB) Makefile
	$(CC) $(CFLAGS) -c $< -o $@

-include $(OBJS:.o=.d) $(KANGAROO_OBJS:.o=.d)

$(BIN): $(OBJS) $(SECP_LIB)
	$(CC) $(CFLAGS) -o $@ $(OBJS) $(LIBS) $(LDFLAGS)

$(KANGAROO_BIN): $(KANGAROO_OBJS) $(SECP_LIB)
	$(CC) $(CFLAGS) -o $@ $(KANGAROO_OBJS) $(LIBS) $(LDFLAGS)

kangaroo: $(KANGAROO_BIN)

selftest: $(BIN) $(KANGAROO_BIN)
	./$(BIN) --selftest
	./$(KANGAROO_BIN) --selftest

bench: $(BIN)
	./$(BIN) --bench 500000
	./$(BIN) --bench-range 500000

clean:
	rm -f $(OBJS) $(KANGAROO_OBJS) $(OBJS:.o=.d) $(KANGAROO_OBJS:.o=.d) $(BIN) $(KANGAROO_BIN)

distclean: clean
	rm -rf $(THIRD_PARTY)/secp256k1-build
