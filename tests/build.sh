#!/bin/sh
#
# Test the build itself, in a copy of the tree (so that the real one is
# left as it is):
#
#   - make JWASM=... uses that assembler for tail.com and for the test
#     helpers, also when the tree was built before with the pinned one,
#     and going back to the pinned one assembles everything again;
#   - make dist is reproducible: two clean packaging runs give the same
#     archive, whose entries have the time SOURCE_DATE_EPOCH.
#
# The override is a script that notes each file it is asked for and
# then runs the pinned JWasm.
#
# Usage: tests/build.sh
# Environment: KEEP=1 to keep the work directory.

set -u

top=$(cd "$(dirname "$0")/.." && pwd)
work=$(mktemp -d "${TMPDIR:-/tmp}/tailbuild.XXXXXX")
pass=0
fail=0
LC_ALL=C
export LC_ALL

ok()     { pass=$((pass + 1)); }
not_ok() { echo "FAIL: $*"; fail=$((fail + 1)); }

# check NAME COMMAND...
check() {
    name=$1
    shift
    if "$@"; then ok; else not_ok "$name"; fi
}

# the tree, without what is built; the pinned JWasm is the real tree's
mkdir "$work/tree"
(cd "$top" && tar cf - --exclude=./build --exclude=./.git --exclude='*.com' .) |
    (cd "$work/tree" && tar xf -)
real=$("$top/scripts/fetch-jwasm" "$top/build/tools") || exit 2
mkdir -p "$work/tree/build"
ln -s "$top/build/tools" "$work/tree/build/tools"

cat > "$work/jwasm" <<EOS
#!/bin/sh
for a in "\$@"; do
    case \$a in -Fo*) echo "\${a#-Fo}" >> "$work/used" ;; esac
done
exec "$real" "\$@"
EOS
chmod +x "$work/jwasm"

cd "$work/tree" || exit 2
unset JWASM MAKEFLAGS MAKELEVEL
helpers='build/err2out.com build/keys.com build/scrdump.com build/fault.com build/lowmem.com build/tail8.com'

# used FILE: the override was asked to assemble FILE
used() { grep -qxF "$1" "$work/used" 2>/dev/null; }

# ------------------------------------------------------------------
# the JWASM override

# built with the pinned assembler first
make -s tail.com $helpers >"$work/make1.log" 2>&1
check "pinned build" test -f tail.com
check "pinned build: override not used" test ! -e "$work/used"
cp tail.com "$work/pinned.com"

# then the override: everything is assembled again, with it
make -s JWASM="$work/jwasm" tail.com $helpers >"$work/make2.log" 2>&1
for f in tail.com $helpers; do
    check "override assembles $f" used "$f"
done
check "override: same tail.com" cmp -s tail.com "$work/pinned.com"

# the same override again: nothing to do
rm -f "$work/used"
make -s JWASM="$work/jwasm" tail.com $helpers >"$work/make3.log" 2>&1
check "override again: nothing assembled" test ! -e "$work/used"

# the override from the environment
rm -f tail.com
JWASM="$work/jwasm" make -s tail.com >"$work/make4.log" 2>&1
check "override from the environment" used tail.com

# back to the pinned assembler: everything is assembled again, by it
rm -f "$work/used"
sleep 1
touch "$work/stamp"
sleep 1
make -s tail.com $helpers >"$work/make5.log" 2>&1
check "pinned again: override not used" test ! -e "$work/used"
for f in tail.com $helpers; do
    check "pinned again assembles $f" test "$f" -nt "$work/stamp"
done

# ------------------------------------------------------------------
# the archive

zip=build/tail16-$(cat VERSION).zip
epoch=1000000000                        # 2001-09-09 01:46:40 UTC

SOURCE_DATE_EPOCH=$epoch make -s dist >"$work/dist1.log" 2>&1
check "dist: archive made" test -f "$zip"
cp "$zip" "$work/one.zip" 2>/dev/null

# a clean build, later, in another timezone
sleep 2
make -s clean >/dev/null 2>&1
check "clean: archive gone" test ! -e "$zip"
check "clean: JWasm kept" test -e build/tools
TZ=Asia/Tokyo SOURCE_DATE_EPOCH=$epoch make -s dist >"$work/dist2.log" 2>&1
check "dist: reproducible" cmp -s "$zip" "$work/one.zip"

check "dist: entry times are SOURCE_DATE_EPOCH" sh -c \
    "TZ=UTC unzip -l '$zip' | grep -c '2001-09-09 01:46' | grep -qx 5"
check "dist: entries" test "$(unzip -Z1 "$zip" | tr '\n' ' ')" = \
    "tail.com help/topics/TAIL.txt README.md LICENSE VERSION "

# another time is another archive
SOURCE_DATE_EPOCH=$((epoch + 86400)) make -s dist >"$work/dist3.log" 2>&1
check "dist: SOURCE_DATE_EPOCH is honored" sh -c "! cmp -s '$zip' '$work/one.zip'"

# ------------------------------------------------------------------

cd "$top" || exit 2
echo "$pass passed, $fail failed"
if [ "$fail" -ne 0 ] || [ "${KEEP:-0}" = 1 ]; then
    echo "work directory: $work"
else
    rm -rf "$work"
fi
[ "$fail" -eq 0 ]
