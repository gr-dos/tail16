# Build tail.com for 16-bit MS-DOS with JWasm.
#   make                    fetch and build the pinned JWasm into
#                           build/tools, then assemble tail.com
#   make JWASM=/path/jwasm  use that JWasm instead
#   make test               run the test suite under DOSBox-X
#   make dist               build/tail16-VERSION.zip
#   make check              test the build itself (tests/build.sh)
#
# tail.com is one flat binary assembled from tail.asm, with no linker
# and no library, so the same source and JWasm give the same bytes.

VERSION := $(shell cat VERSION)
JWFLAGS  = -q -bin -WX -X

# The assembler: JWASM if it is given (on the command line or in the
# environment), otherwise the pinned one (scripts/fetch-jwasm).
# build/jwasm.path holds its path. Every make looks at it again, and
# rewrites it only when the assembler is another one than last time, so
# that everything assembled is then assembled again.
JWASM    ?=
JWASM_IS := build/jwasm.path
JW        = "$$(cat $(JWASM_IS))"

tail.com: tail.asm VERSION $(JWASM_IS)
	$(JW) $(JWFLAGS) -DVERSION=$(VERSION) -Fo$@ tail.asm

$(JWASM_IS): FORCE
	@mkdir -p build
	@jwasm=$(if $(JWASM),'$(JWASM)',$$(scripts/fetch-jwasm $(CURDIR)/build/tools)) \
	  && { [ "$$(cat $@ 2>/dev/null)" = "$$jwasm" ] \
	       || printf '%s\n' "$$jwasm" > $@; }

# Test helpers (8086 .COM programs), and a tail.com whose ring for
# device input is 8 bytes, so that typed keys can fill it.
HELPERS = build/err2out.com build/keys.com build/scrdump.com build/fault.com \
          build/lowmem.com build/tail8.com

build/tail8.com: tail.asm VERSION $(JWASM_IS)
	$(JW) $(JWFLAGS) -DVERSION=$(VERSION) -DRING=8 -Fo$@ tail.asm

build/%.com: tests/%.asm $(JWASM_IS)
	$(JW) $(JWFLAGS) -Fo$@ $<

test: tail.com $(HELPERS)
	sh tests/run.sh $(CURDIR)/tail.com $(CURDIR)/build

# The release archive (scripts/mkdist): the program, its GR-DOS help
# topic, and the notices. It is made again every time, since its entry
# times come from SOURCE_DATE_EPOCH or the last commit.
dist: tail.com
	scripts/mkdist

# The build's own promises: a JWASM override is honored, and the
# archive is reproducible.
check:
	sh tests/build.sh

# Keeps the fetched JWasm (build/tools).
clean:
	rm -rf tail.com *.err *.lst $(filter-out build/tools,$(wildcard build/*))

.PHONY: test dist check clean FORCE
