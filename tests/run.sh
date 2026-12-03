#!/bin/sh
#
# Test tail.com under DOSBox-X, emulating an 8086.
#
# tail.com has no reference implementation, so this is its
# specification.  One batch file (steps.bat) runs every DOS-side step,
# and the results are checked on the host afterwards.  Each test below
# adds a step and says what it must give:
#
#   t RC 'COMMAND' ['FORMAT']
#       COMMAND's standard output, redirected to a file, must be exactly
#       the bytes printf(1) writes for FORMAT (none: no output), and its
#       exit status RC.  Redirected output is checked byte for byte: it
#       is where tail must leave line endings as they are.
#   tf RC 'COMMAND' FILE...
#       The same, with the bytes of the host FILEs as the output.
#   st RC 'COMMAND'
#       COMMAND, which says itself where its output goes, must give the
#       exit status RC.
#   says RC 'ARGUMENTS' 'LINE' [PROGRAM]
#       tail ARGUMENTS, with standard error sent to standard output
#       (err2out), must write the line LINE.  PROGRAM is tail8.com for
#       the tail with the small ring.
#   flt RC 'FAULT' 'ARGUMENTS' FILE...
#       tail ARGUMENTS, run by fault with one DOS call made to fail (see
#       below), must write the bytes of the host FILEs, diagnostics
#       included, and then fault must say that the call was reached and
#       that it put the INT 21h vector back.
#   low RC KB 'ARGUMENTS' ['FORMAT']
#   lowf RC KB 'ARGUMENTS' FILE...
#       tail ARGUMENTS, run by lowmem in about KB kilobytes of memory,
#       must write FORMAT, or the bytes of the host FILEs, diagnostics
#       included.
#   scr 'COMMAND' 'FORMAT'
#       COMMAND writes to the console; afterwards the text screen
#       (scrdump) must show the lines of FORMAT from its top, and
#       nothing else.  This is where tail must write CR LF for every
#       line ending: a bare LF would leave the next line indented, and a
#       bare CR would overwrite the line.
#   raw 'LINE'
#       A batch line of its own (to type keys before a step).
#
# Helpers, built by make (their directory is the second argument):
#   err2out.com  runs tail with standard error sent to standard output,
#                since DOS shells cannot redirect standard error
#   keys.com     puts keystrokes in the BIOS keyboard buffer ("~" is
#                Enter, "^" is Ctrl+Z, "_" is Ctrl+J), so that tail
#                reads them from the console (CON), not from a
#                redirected file; alone, it empties the buffer
#   scrdump.com  writes the text screen to its standard output
#   fault.com    runs tail with standard error sent to standard output
#                and one of its DOS calls intercepted: "fault AHAL N e"
#                makes the Nth call of INT 21h function AH, subfunction
#                AL (FF: any) fail, and "s" makes it a read of one byte
#                less than asked for.  3FFF is a read, 4200 a seek from
#                the start, 4201 from the current position and 4202
#                from the end.  It ends with a line that says whether
#                that call was made, and whether the vector is back.
#   lowmem.com   runs tail, standard error sent to standard output, with
#                all the free memory taken but some kilobytes
#   tail8.com    tail.com assembled with -DRING=8: the ring that holds
#                a device's input is 8 bytes, so that a few typed keys
#                fill it, come round, and are too many
#
# B: is a 160 KB floppy image (mtools), too small for BIG.TXT, for the
# full-disk error.
#
# Usage: tests/run.sh [path/to/tail.com [helper-dir]]
# Environment: DOSBOX (default dosbox-x), KEEP=1 to keep the work
#              directory.

set -u

top=$(cd "$(dirname "$0")/.." && pwd)
exe=${1:-$top/tail.com}
helpers=${2:-$top/build}
DOSBOX=${DOSBOX:-dosbox-x}

command -v "$DOSBOX" >/dev/null || { echo "$DOSBOX not found" >&2; exit 2; }
command -v mformat >/dev/null || { echo "mformat (mtools) not found" >&2; exit 2; }
for f in "$exe" "$helpers/err2out.com" "$helpers/keys.com" \
         "$helpers/scrdump.com" "$helpers/fault.com" \
         "$helpers/lowmem.com" "$helpers/tail8.com"; do
    [ -f "$f" ] || { echo "$f not found" >&2; exit 2; }
done
exe=$(cd "$(dirname "$exe")" && pwd)/$(basename "$exe")
helpers=$(cd "$helpers" && pwd)

work=$(mktemp -d "${TMPDIR:-/tmp}/dostail.XXXXXX")
pass=0
fail=0
LC_ALL=C
export LC_ALL

cd "$work" || exit 2
mkdir c want
cp "$exe" c/tail.com &&
cp "$helpers/err2out.com" "$helpers/keys.com" "$helpers/scrdump.com" \
   "$helpers/fault.com" "$helpers/lowmem.com" "$helpers/tail8.com" c/ ||
    exit 2

# ------------------------------------------------------------------
# fixtures

# lines FIRST LAST ENDING: lFIRST ... lLAST, each followed by ENDING
lines() {
    i=$1
    while [ $i -le "$2" ]; do
        printf "l%d$3" $i
        i=$((i + 1))
    done
}

# twelve lines in each of the three formats, and the last ten of each
lines 1 12 '\n'   > c/LF.TXT
lines 1 12 '\r\n' > c/CRLF.TXT
lines 1 12 '\r'   > c/CR.TXT
lines 3 12 '\n'   > lf10
lines 3 12 '\r\n' > crlf10
lines 3 12 '\r'   > cr10

# every ending, mixed: eight lines, the fifth and seventh empty and the
# last not ended.  MIX.k is its last k lines, and FROM.k what starts at
# line k.
set -- 'a\r\n' 'b\n' 'c\r' 'd\n' '\r' 'e\r\n' '\r\n' 'f'
: > MIX.0
: > FROM.9
k=8
while [ $k -ge 1 ]; do
    eval "piece=\${$k}"
    { printf "$piece"; cat FROM.$((k + 1)); } > FROM.$k
    cp FROM.$k MIX.$((9 - k))
    k=$((k - 1))
done
cp MIX.8 c/MIX.TXT
{ cat MIX.8; printf '\r'; } > c/MIXT.TXT    # the same, the last line ended

printf 'one\ntwo' > c/NOEOL.TXT             # last line not ended
printf 'only' > c/ONE.TXT                   # one line, not ended
lines 1 3 '\r\n' > c/SHORT.TXT              # fewer than ten lines
: > c/EMPTY.TXT
printf '\n\n\r\n\r\rx\n' > c/BLANK.TXT      # five empty lines, then x
printf 'a\n\r' > c/LFCR.TXT                 # a LF, then a CR: two endings
printf 'dash\r\n' > c/-DASH.TXT
mkdir c/DIR

# Ctrl-Z is a byte like any other in a file
printf 'a\032b\nc\032\nd\n' > c/CTRLZ.TXT

# a line longer than the read buffer (4096 bytes), between short ones,
# and one that ends the file, not ended
x10000=$(printf '%10000s' '' | tr ' ' x)
printf 'first\n%s\nthird\n' "$x10000" > c/LONG.TXT
printf '%s\nthird\n' "$x10000" > long2
printf 'first\r\n%s' "$x10000" > c/LONGEND.TXT
printf '%s' "$x10000" > longend1

# larger than 64 KiB (205,000 bytes), and than the B: floppy, in each
# format
awk 'BEGIN { for (i = 1; i <= 5000; i++)
                 printf "line %05d of a file larger than 64 KiB\r\n", i }' \
    > c/BIG.TXT
tr -d '\n' < c/BIG.TXT > c/BIGCR.TXT
tr -d '\r' < c/BIG.TXT > c/BIGLF.TXT
tail -n 10 c/BIG.TXT > big10
tail -n 4500 c/BIG.TXT > big4500
tail -n 4500 c/BIG.TXT | tr -d '\n' > bigcr4500
tail -n 4500 c/BIG.TXT | tr -d '\r' > biglf4500
tail -n 10 c/BIG.TXT | tr -d '\n' > bigcr10
tail -n +4000 c/BIG.TXT > bigfrom4000
tail -n +4000 c/BIG.TXT | tr -d '\n' > bigcrfrom4000
tail -c 100000 c/BIG.TXT > bigc100000
tail -c 70001 c/BIG.TXT > bigc70001
tail -c +150000 c/BIG.TXT > bigcfrom150000

# The file is read backwards from its end, 4096 bytes at a time: line
# endings at the edge of the last buffer.  B1, B2 and B3 are the last
# 4096 bytes: the lines x..., b and c.
x4090=$(printf '%4090s' '' | tr ' ' x)
printf '\n%s\nb\nc\n' "$x4090" > B1         # a CR | LF before it
printf '%sx\nb\nc\n' "$x4090" > B2          # a CR | x before it
printf '\r%s\nb\nc\n' "$x4090" > B3         # a LF | CR before it
{ printf 'a\r'; cat B1; } > c/BACK1.TXT
printf '%s\nb\nc\n' "$x4090" > back1.3
{ printf 'a\r'; cat B2; } > c/BACK2.TXT
{ printf 'a\n'; cat B3; } > c/BACK3.TXT
# two buffers and a byte, of lines of one byte each
awk 'BEGIN { for (i = 0; i < 4096; i++) printf "%d\r", i % 10; printf "z" }' \
    > c/BACK4.TXT
tail -c 4001 c/BACK4.TXT > back4.2001

# read forwards, for +NUMBER: line endings at the edge of the first
# buffer
x4095=$(printf '%4095s' '' | tr ' ' x)
printf '%s\r\nnext\r\n' "$x4095" > c/EDGE1.TXT   # CR | LF
printf '%s\rnext\r' "$x4095" > c/EDGE2.TXT       # CR | n: a CR line
printf '%s\r' "$x4095" > c/EDGE3.TXT             # CR | end of file
printf '%sx\ny\n' "$x4095" > c/EDGE4.TXT         # x | LF
printf '%s\n\nz\n' "$x4095" > c/EDGE5.TXT        # LF | LF: an empty line
printf '%s\r\r\nz' "$x4095" > c/EDGE6.TXT        # CR | CR LF: an empty line

mformat -C -f 160 -i b.img :: >/dev/null || exit 2

cat > c/rc.bat <<'EOS'
@echo off
if errorlevel 2 goto rc2
if errorlevel 1 goto rc1
echo rc0 >c:\r%1.out
goto end
:rc1
echo rc1 >c:\r%1.out
goto end
:rc2
echo rc2 >c:\r%1.out
:end
EOS

# ------------------------------------------------------------------
# the tests

n=0
printf '@echo off\r\n' > c/steps.bat

raw() { printf '%s\r\n' "$1" >> c/steps.bat; }

# step KIND RC COMMAND: the next step; its expected output goes to
# want/N afterwards
step() {
    n=$((n + 1))
    echo "$1" > want/$n.kind
    echo "$2" > want/$n.rc
    echo "$3" > want/$n.cmd
}

t() {
    step bytes "$1" "$2"
    raw "$2 >o$n.out"
    raw "call rc $n"
    printf "${3:-}" > want/$n
}

tf() {
    step bytes "$1" "$2"
    raw "$2 >o$n.out"
    raw "call rc $n"
    shift 2
    cat -- "$@" > want/$n
}

st() {
    step status "$1" "$2"
    raw "$2"
    raw "call rc $n"
}

says() {
    step says "$1" "tail $2"
    raw "err2out ${4:-tail.com} $2 >o$n.out"
    raw "call rc $n"
    printf '%s\n' "$3" > want/$n
}

flt() {
    step bytes "$1" "fault $2 tail $3"
    raw "fault $2 tail.com $3 >o$n.out"
    raw "call rc $n"
    shift 3
    { cat -- "$@"; printf 'fault: fired, vector restored\r\n'; } > want/$n
}

low() {
    step bytes "$1" "lowmem $2 tail $3"
    raw "lowmem $2 tail.com $3 >o$n.out"
    raw "call rc $n"
    printf "${4:-}" > want/$n
}

lowf() {
    step bytes "$1" "lowmem $2 tail $3"
    raw "lowmem $2 tail.com $3 >o$n.out"
    raw "call rc $n"
    shift 3
    cat -- "$@" > want/$n
}

scr() {
    step screen 0 "$1"
    raw "cls"
    raw "$1"
    raw "call rc $n"
    raw "scrdump >o$n.out"
    printf "$2" > want/$n
}

# --- the default count: the last ten lines, in each format
tf 0 'tail LF.TXT' lf10
tf 0 'tail CRLF.TXT' crlf10
tf 0 'tail CR.TXT' cr10

# --- -n NUMBER, in each format; -nNUMBER, -n -NUMBER and -NUMBER
t 0 'tail -n 3 LF.TXT' 'l10\nl11\nl12\n'
t 0 'tail -n 3 CRLF.TXT' 'l10\r\nl11\r\nl12\r\n'
t 0 'tail -n 3 CR.TXT' 'l10\rl11\rl12\r'
t 0 'tail -n3 CRLF.TXT' 'l10\r\nl11\r\nl12\r\n'
t 0 'tail -n -3 CR.TXT' 'l10\rl11\rl12\r'
t 0 'tail -n-3 LF.TXT' 'l10\nl11\nl12\n'
t 0 'tail -3 CR.TXT' 'l10\rl11\rl12\r'
t 0 'tail -n 1 LF.TXT' 'l12\n'
t 0 'tail -n 1 CRLF.TXT' 'l12\r\n'
t 0 'tail -n 1 CR.TXT' 'l12\r'
t 0 'tail -n 0 LF.TXT'
t 0 'tail -n 11 CRLF.TXT' 'l2\r\nl3\r\nl4\r\nl5\r\nl6\r\nl7\r\nl8\r\nl9\r\nl10\r\nl11\r\nl12\r\n'
tf 0 'tail -n 12 CRLF.TXT' c/CRLF.TXT
tf 0 'tail -n 13 CR.TXT' c/CR.TXT
tf 0 'tail -n 010 LF.TXT' lf10
t 0 'tail -n 2 -n 4 LF.TXT' 'l9\nl10\nl11\nl12\n'
t 0 'tail -n 4 -2 LF.TXT' 'l11\nl12\n'
t 0 'tail	-n	2	LF.TXT' 'l11\nl12\n'
# larger than any file, and than 32 bits: everything
tf 0 'tail -n 65536 LF.TXT' c/LF.TXT
tf 0 'tail -n 4294967295 LF.TXT' c/LF.TXT
tf 0 'tail -n 4294967296 LF.TXT' c/LF.TXT
tf 0 'tail -n 99999999999999999999 LF.TXT' c/LF.TXT

# --- -n +NUMBER: from that line on, the first being 1
tf 0 'tail -n +1 LF.TXT' c/LF.TXT
tf 0 'tail -n +0 CR.TXT' c/CR.TXT
t 0 'tail -n +11 LF.TXT' 'l11\nl12\n'
t 0 'tail -n +11 CRLF.TXT' 'l11\r\nl12\r\n'
t 0 'tail -n +11 CR.TXT' 'l11\rl12\r'
t 0 'tail -n+12 CRLF.TXT' 'l12\r\n'
t 0 'tail -n +13 CRLF.TXT'
t 0 'tail -n +14 CR.TXT'
t 0 'tail -n +4294967296 LF.TXT'
tf 0 'tail -n +3 LF.TXT' lf10

# --- -c NUMBER: the last bytes, as they are
t 0 'tail -c 4 LF.TXT' 'l12\n'
t 0 'tail -c4 LF.TXT' 'l12\n'
t 0 'tail -c -4 LF.TXT' 'l12\n'
t 0 'tail -c 0 LF.TXT'
# a CR LF can be split
t 0 'tail -c 1 CRLF.TXT' '\n'
t 0 'tail -c 2 CRLF.TXT' '\r\n'
t 0 'tail -c 6 CRLF.TXT' '\nl12\r\n'
t 0 'tail -c 7 CRLF.TXT' '\r\nl12\r\n'
t 0 'tail -c 3 NOEOL.TXT' 'two'
t 0 'tail -c 5 NOEOL.TXT' 'e\ntwo'
t 0 'tail -c 4 ONE.TXT' 'only'
t 0 'tail -c 5 ONE.TXT' 'only'
tf 0 'tail -c 65536 CR.TXT' c/CR.TXT
tf 0 'tail -c 4294967296 CR.TXT' c/CR.TXT
t 0 'tail -c 3 EMPTY.TXT'
t 0 'tail -c 3 CTRLZ.TXT' '\nd\n'
t 0 'tail -c 5 CTRLZ.TXT' 'c\032\nd\n'
# the last option wins
t 0 'tail -c 4 -n 1 CRLF.TXT' 'l12\r\n'
t 0 'tail -n 1 -c 1 CRLF.TXT' '\n'
t 0 'tail -n +2 -c 2 CRLF.TXT' '\r\n'
t 0 'tail -c +2 -1 CR.TXT' 'l12\r'

# --- -c +NUMBER: from that byte on, the first being 1
tf 0 'tail -c +1 CRLF.TXT' c/CRLF.TXT
tf 0 'tail -c +0 CRLF.TXT' c/CRLF.TXT
t 0 'tail -c +5 NOEOL.TXT' 'two'
t 0 'tail -c +4 NOEOL.TXT' '\ntwo'
t 0 'tail -c+7 NOEOL.TXT' 'o'
t 0 'tail -c +8 NOEOL.TXT'
t 0 'tail -c +9 NOEOL.TXT'
t 0 'tail -c +65536 NOEOL.TXT'
t 0 'tail -c +4294967296 NOEOL.TXT'
# from the LF of a CR LF
t 0 'tail -c +4 SHORT.TXT' '\nl2\r\nl3\r\n'
t 0 'tail -c +3 SHORT.TXT' '\r\nl2\r\nl3\r\n'

# --- mixed endings: every count, each ending kept as it is
k=0
while [ $k -le 8 ]; do
    tf 0 "tail -n $k MIX.TXT" MIX.$k
    k=$((k + 1))
done
tf 0 'tail MIX.TXT' MIX.8
k=1
while [ $k -le 9 ]; do
    tf 0 "tail -n +$k MIX.TXT" FROM.$k
    k=$((k + 1))
done
# the last line ended: its ending starts no line
t 0 'tail -n 1 MIXT.TXT' 'f\r'
t 0 'tail -n 2 MIXT.TXT' '\r\nf\r'
t 0 'tail -n 3 MIXT.TXT' 'e\r\n\r\nf\r'
tf 0 'tail -n 8 MIXT.TXT' c/MIXT.TXT
t 0 'tail -n +8 MIXT.TXT' 'f\r'
t 0 'tail -n +9 MIXT.TXT'
# a LF and then a CR are two line endings
t 0 'tail -n 1 LFCR.TXT' '\r'
t 0 'tail -n 2 LFCR.TXT' 'a\n\r'
t 0 'tail -n +2 LFCR.TXT' '\r'
t 0 'tail -n +3 LFCR.TXT'

# --- the last line not ended: no newline is added
t 0 'tail NOEOL.TXT' 'one\ntwo'
t 0 'tail -n 2 NOEOL.TXT' 'one\ntwo'
t 0 'tail -n 1 NOEOL.TXT' 'two'
t 0 'tail -n +2 NOEOL.TXT' 'two'
t 0 'tail ONE.TXT' 'only'
t 0 'tail -n 1 ONE.TXT' 'only'
t 0 'tail -n +1 ONE.TXT' 'only'
t 0 'tail -n +2 ONE.TXT'

# --- short and empty files, empty lines
tf 0 'tail SHORT.TXT' c/SHORT.TXT
t 0 'tail EMPTY.TXT'
t 0 'tail -n +1 EMPTY.TXT'
t 0 'tail -n +5 EMPTY.TXT'
t 0 'tail -c +5 EMPTY.TXT'
t 0 'tail -n 1 BLANK.TXT' 'x\n'
t 0 'tail -n 2 BLANK.TXT' '\rx\n'
t 0 'tail -n 3 BLANK.TXT' '\r\rx\n'
t 0 'tail -n 4 BLANK.TXT' '\r\n\r\rx\n'
t 0 'tail -n 5 BLANK.TXT' '\n\r\n\r\rx\n'
tf 0 'tail -n 6 BLANK.TXT' c/BLANK.TXT
t 0 'tail -n +2 BLANK.TXT' '\n\r\n\r\rx\n'
t 0 'tail -n +4 BLANK.TXT' '\r\rx\n'
t 0 'tail -n +6 BLANK.TXT' 'x\n'

# --- Ctrl-Z does not end a file
t 0 'tail -n 2 CTRLZ.TXT' 'c\032\nd\n'
tf 0 'tail CTRLZ.TXT' c/CTRLZ.TXT
tf 0 'tail <CTRLZ.TXT' c/CTRLZ.TXT
tf 0 'tail -n +1 <CTRLZ.TXT' c/CTRLZ.TXT
t 0 'tail -n +2 CTRLZ.TXT' 'c\032\nd\n'

# --- long lines and large files
t 0 'tail -n 1 LONG.TXT' 'third\n'
tf 0 'tail -n 2 LONG.TXT' long2
tf 0 'tail LONG.TXT' c/LONG.TXT
tf 0 'tail -n +2 LONG.TXT' long2
t 0 'tail -n +3 LONG.TXT' 'third\n'
tf 0 'tail -n 1 LONGEND.TXT' longend1
tf 0 'tail -n +2 LONGEND.TXT' longend1
tf 0 'tail -n 2 LONGEND.TXT' c/LONGEND.TXT
tf 0 'tail BIG.TXT' big10
tf 0 'tail BIGCR.TXT' bigcr10
tf 0 'tail -n 4500 BIG.TXT' big4500
tf 0 'tail -n 4500 BIGCR.TXT' bigcr4500
tf 0 'tail -n 4500 BIGLF.TXT' biglf4500
tf 0 'tail -n 5000 BIG.TXT' c/BIG.TXT
tf 0 'tail -n 5001 BIGCR.TXT' c/BIGCR.TXT
tf 0 'tail -n 4500 <BIG.TXT' big4500
tf 0 'tail -n +4000 BIG.TXT' bigfrom4000
tf 0 'tail -n +4000 BIGCR.TXT' bigcrfrom4000
tf 0 'tail -n +4000 <BIG.TXT' bigfrom4000
tf 0 'tail -n +1 BIG.TXT' c/BIG.TXT
t 0 'tail -n +5001 BIG.TXT'
tf 0 'tail -c 100000 BIG.TXT' bigc100000
tf 0 'tail -c 70001 BIG.TXT' bigc70001
tf 0 'tail -c 70001 <BIG.TXT' bigc70001
tf 0 'tail -c 205000 BIG.TXT' c/BIG.TXT
tf 0 'tail -c 205001 BIG.TXT' c/BIG.TXT
tf 0 'tail -c +150000 BIG.TXT' bigcfrom150000
tf 0 'tail -c +150000 <BIG.TXT' bigcfrom150000
tf 0 'tail -c +1 BIG.TXT' c/BIG.TXT
t 0 'tail -c +205001 BIG.TXT'
t 0 'tail -c +204999 BIG.TXT' '\r\n'

# --- line endings at the edge of a buffer, read backwards
tf 0 'tail -n 3 BACK1.TXT' back1.3
tf 0 'tail -n 4 BACK1.TXT' c/BACK1.TXT
tf 0 'tail -n 5 BACK1.TXT' c/BACK1.TXT
tf 0 'tail -n 3 BACK2.TXT' B2
tf 0 'tail -n 4 BACK2.TXT' c/BACK2.TXT
tf 0 'tail -n 3 BACK3.TXT' back1.3
tf 0 'tail -n 4 BACK3.TXT' B3
tf 0 'tail -n 5 BACK3.TXT' c/BACK3.TXT
tf 0 'tail -n 2001 BACK4.TXT' back4.2001
tf 0 'tail -n 4097 BACK4.TXT' c/BACK4.TXT
tf 0 'tail -n 3 <BACK1.TXT' back1.3
tf 0 'tail -n 4 <BACK1.TXT' c/BACK1.TXT

# --- and read forwards
t 0 'tail -n +2 EDGE1.TXT' 'next\r\n'
t 0 'tail -n +3 EDGE1.TXT'
t 0 'tail -n +2 EDGE2.TXT' 'next\r'
t 0 'tail -n +2 EDGE3.TXT'
t 0 'tail -n +2 EDGE4.TXT' 'y\n'
t 0 'tail -n +2 EDGE5.TXT' '\nz\n'
t 0 'tail -n +3 EDGE5.TXT' 'z\n'
t 0 'tail -n +2 EDGE6.TXT' '\r\nz'
t 0 'tail -n +3 EDGE6.TXT' 'z'
t 0 'tail -n +2 <EDGE1.TXT' 'next\r\n'
t 0 'tail -n +2 <EDGE2.TXT' 'next\r'
t 0 'tail -n 1 EDGE1.TXT' 'next\r\n'
t 0 'tail -n 1 EDGE6.TXT' 'z'
t 0 'tail -n 2 EDGE6.TXT' '\r\nz'

# --- standard input: redirected, a pipe, and -
tf 0 'tail <LF.TXT' lf10
tf 0 'tail <CRLF.TXT' crlf10
tf 0 'tail <CR.TXT' cr10
t 0 'tail -n 3 - <CR.TXT' 'l10\rl11\rl12\r'
tf 0 'tail -n 4 <MIX.TXT' MIX.4
tf 0 'tail -n +4 <MIX.TXT' FROM.4
tf 0 'type MIX.TXT | tail -n 6' MIX.6
tf 0 'type MIX.TXT | tail -n +6' FROM.6
tf 0 'type CRLF.TXT | tail' crlf10
t 0 'type CRLF.TXT | tail -c 6' '\nl12\r\n'
t 0 'type SHORT.TXT | tail -c +4' '\nl2\r\nl3\r\n'
tf 0 'type BIG.TXT | tail -n 4500' big4500
tf 0 'type BIG.TXT | tail -c 70001' bigc70001
tf 0 'type BIG.TXT | tail -n +4000' bigfrom4000
tf 0 'type BIG.TXT | tail -c +150000' bigcfrom150000
t 0 'tail -n 2 <NOEOL.TXT' 'one\ntwo'
t 0 'tail -c 2 <NOEOL.TXT' 'wo'
t 0 'tail -c +6 <NOEOL.TXT' 'wo'
t 0 'tail <EMPTY.TXT'
t 0 'tail -n 0 <LF.TXT'

# --- standard input named again: it has been read to its end.  H is
# the header, N the empty line and the header.
H='==> standard input <==\r\n'
N='\r\n==> standard input <==\r\n'
t 0 'tail -n 1 - - <LF.TXT' "${H}l12\n${N}"
t 0 'tail -n +12 - - <CRLF.TXT' "${H}l12\r\n${N}"
t 0 'tail -c 2 - - <CR.TXT' "${H}2\r${N}"
t 0 'tail -c +38 - - <CR.TXT' "${H}2\r${N}"
t 0 'tail -n 0 - - <LF.TXT' "${H}${N}"
t 0 'tail -n 1 - LF.TXT - <CR.TXT' \
    "${H}l12\r\r\n==> LF.TXT <==\r\nl12\n${N}"

# --- several files: a header before each, an empty line between
t 0 'tail -n 2 LF.TXT CRLF.TXT CR.TXT' \
    '==> LF.TXT <==\r\nl11\nl12\n\r\n==> CRLF.TXT <==\r\nl11\r\nl12\r\n\r\n==> CR.TXT <==\r\nl11\rl12\r'
{ printf '==> CRLF.TXT <==\r\n'; cat crlf10
  printf '\r\n==> lf.txt <==\r\n'; cat lf10; } > two
tf 0 'tail CRLF.TXT lf.txt' two
t 0 'tail -n 1 NOEOL.TXT ONE.TXT EMPTY.TXT SHORT.TXT' \
    '==> NOEOL.TXT <==\r\ntwo\r\n==> ONE.TXT <==\r\nonly\r\n==> EMPTY.TXT <==\r\n\r\n==> SHORT.TXT <==\r\nl3\r\n'
t 0 'tail -n +12 LF.TXT CR.TXT' \
    '==> LF.TXT <==\r\nl12\n\r\n==> CR.TXT <==\r\nl12\r'
t 0 'tail -c 2 LF.TXT CRLF.TXT' \
    '==> LF.TXT <==\r\n2\n\r\n==> CRLF.TXT <==\r\n\r\n'
t 0 'tail -c +38 LF.TXT CR.TXT' \
    '==> LF.TXT <==\r\n2\n\r\n==> CR.TXT <==\r\n2\r'
t 0 'tail -n 1 LF.TXT - <CR.TXT' \
    '==> LF.TXT <==\r\nl12\n\r\n==> standard input <==\r\nl12\r'
t 0 'tail -n 1 - LF.TXT <CR.TXT' \
    '==> standard input <==\r\nl12\r\r\n==> LF.TXT <==\r\nl12\n'
t 0 'tail -n 0 LF.TXT CR.TXT' '==> LF.TXT <==\r\n\r\n==> CR.TXT <==\r\n'
t 0 'tail -n 1 LF.TXT LF.TXT' \
    '==> LF.TXT <==\r\nl12\n\r\n==> LF.TXT <==\r\nl12\n'
t 0 'tail -n 1 BIG.TXT BIGCR.TXT' \
    '==> BIG.TXT <==\r\nline 05000 of a file larger than 64 KiB\r\n\r\n==> BIGCR.TXT <==\r\nline 05000 of a file larger than 64 KiB\r'
t 0 'tail -n 1 C:\SHORT.TXT' 'l3\r\n'
# a file that cannot be opened: no header, and the others still copied
t 1 'tail -n 1 LF.TXT MISSING.TXT CR.TXT' \
    '==> LF.TXT <==\r\nl12\n\r\n==> CR.TXT <==\r\nl12\r'
t 1 'tail -n 1 MISSING.TXT CR.TXT' '==> CR.TXT <==\r\nl12\r'

# --- options
st 0 'tail --help >help.out'
st 0 'tail -h >help2.out'
st 0 'tail -? >help3.out'
t 0 'tail --version' "tail (dos-tail16) $(cat "$top/VERSION")\r\n"
t 0 'tail -n 1 -- -DASH.TXT' 'dash\r\n'
t 0 'tail -- -DASH.TXT' 'dash\r\n'
t 1 'tail -DASH.TXT'
t 1 'tail -n'
t 1 'tail -c'
t 1 'tail -n x LF.TXT'
t 1 'tail -n 5x LF.TXT'
t 1 'tail -n + LF.TXT'
t 1 'tail -n - LF.TXT'
t 1 'tail -n +-5 LF.TXT'
t 1 'tail -n --5 LF.TXT'
t 1 'tail -c x LF.TXT'
t 1 'tail -c +5x LF.TXT'
t 1 'tail -5x LF.TXT'
t 1 'tail -x LF.TXT'
t 1 'tail -f LF.TXT'
t 1 'tail --bogus LF.TXT'
t 1 'tail --helpx'
t 1 'tail --hel'
# after an operand, -n is a file name (POSIX)
t 1 'tail LF.TXT -n 2' '==> LF.TXT <==\r\nl3\nl4\nl5\nl6\nl7\nl8\nl9\nl10\nl11\nl12\n'

# --- errors
t 1 'tail MISSING.TXT'
t 1 'tail NODIR\LF.TXT'
t 1 'tail DIR'
st 1 'tail -n 5000 BIG.TXT >B:\OUT.TXT'

# --- diagnostics, on standard error
says 1 'MISSING.TXT' 'tail: MISSING.TXT: No such file or directory'
says 1 'NODIR\LF.TXT' 'tail: NODIR\LF.TXT: No such file or directory'
says 1 '-x' "tail: unrecognized option '-x'"
says 1 '-x' "Try 'tail --help' for more information."
says 1 '--bogus LF.TXT' "tail: unrecognized option '--bogus'"
says 1 '-n 5x LF.TXT' "tail: invalid number of lines: '5x'"
says 1 '-n +5x LF.TXT' "tail: invalid number of lines: '+5x'"
says 1 '-nx LF.TXT' "tail: invalid number of lines: 'x'"
says 1 '-c 5x LF.TXT' "tail: invalid number of bytes: '5x'"
says 1 '-c- LF.TXT' "tail: invalid number of bytes: '-'"
says 1 '-n' "tail: option requires an argument -- 'n'"
says 1 '-c' "tail: option requires an argument -- 'c'"
says 1 '-n 1 MISSING.TXT LF.TXT' 'tail: MISSING.TXT: No such file or directory'
says 1 '-n 1 MISSING.TXT LF.TXT' '==> LF.TXT <=='

# --- the console as input: keys typed, kept until a Ctrl+Z ends them
raw 'keys a~b~c~^~'
t 0 'tail -n 2' 'b\r\nc\r\n'
raw 'keys a~b~c~^~'
t 0 'tail' 'a\r\nb\r\nc\r\n'
raw 'keys a~b~c~^~'
t 0 'tail -n 1 -' 'c\r\n'
raw 'keys a~b~c~^~'
t 0 'tail -n +2' 'b\r\nc\r\n'
raw 'keys a~b~c~^~'
t 0 'tail -n 0'
raw 'keys abc~de~^~'
t 0 'tail -c 7' 'c\r\nde\r\n'
raw 'keys abc~de~^~'
t 0 'tail -c +3' 'c\r\nde\r\n'
raw 'keys abc~de~^~'
t 0 'tail -c +10'
raw 'keys ^~'
t 0 'tail'
# a typed Ctrl+J is a LF
raw 'keys a_b_c~^~'
t 0 'tail -n 2' 'b\nc\r\n'
# named twice: each time to a Ctrl+Z
raw 'keys a~b~^~c~d~^~'
t 0 'tail -n 1 - -' "${H}b\r\n${N}d\r\n"
# and by its name
raw 'keys x~y~^~'
t 0 'tail -n 1 CON - <LF.TXT' "==> CON <==\r\ny\r\n${N}l12\n"
raw 'keys'

# --- the ring that holds a device's input, with 8 bytes
# just full
raw 'keys ab~cd~^~'
t 0 'tail8 -n 2' 'ab\r\ncd\r\n'
raw 'keys ab~cd~^~'
t 0 'tail8 -n 3' 'ab\r\ncd\r\n'
raw 'keys ab~cd~^~'
t 0 'tail8 -c 8' 'ab\r\ncd\r\n'
raw 'keys ab~cd~^~'
t 0 'tail8 -c 9' 'ab\r\ncd\r\n'
# come round: the lines wanted are in both parts of it
raw 'keys a~b~c~d~e~^~'
t 0 'tail8 -n 2' 'd\r\ne\r\n'
raw 'keys a~b~c~d~e~^~'
t 0 'tail8 -n 1' 'e\r\n'
raw 'keys a~bcd~ef~^~'
t 0 'tail8 -n 1' 'ef\r\n'
raw 'keys a~bcd~ef~^~'
t 0 'tail8 -c 5' '\nef\r\n'
raw 'keys a~bcd~ef~^~'
t 0 'tail8 -c 8' 'cd\r\nef\r\n'
raw 'keys a~b~c~d~e~^~'
t 0 'tail8 -n 0'
# too much: what is held is copied, and tail says so
raw 'keys a~b~c~d~e~^~'
t 1 'tail8 -n 3' '\r\nd\r\ne\r\n'
raw 'keys a~bcd~ef~^~'
t 1 'tail8 -c 9' 'cd\r\nef\r\n'
raw 'keys a~b~c~d~e~^~'
says 1 '-n 3' 'tail: standard input: too much input: only its end is copied' tail8.com
# from the start nothing is held
raw 'keys a~bcd~ef~gh~^~'
t 0 'tail8 -n +2' 'bcd\r\nef\r\ngh\r\n'
raw 'keys a~bcd~ef~gh~^~'
t 0 'tail8 -c +3' '\nbcd\r\nef\r\ngh\r\n'
raw 'keys'

# --- DOS calls that fail: tail says so, and goes on with the next file.
# Of LF.TXT only the header is written, then the diagnostic (ERR), then
# all that was asked of CR.TXT (CRx).  fault's last line shows that the
# call was the one meant: named by its function, and counted in the
# order tail makes them.
printf '==> LF.TXT <==\r\ntail: LF.TXT: read error\r\n' > ERR
printf '\r\n==> CR.TXT <==\r\n' > HCR
{ cat HCR; printf 'l11\rl12\r'; } > CR2            # -n 2
{ cat HCR; printf '2\r'; } > CRC2                  # -c 2
{ cat HCR; tail -c +2 c/CR.TXT; } > CRCP2          # -c +2
{ cat HCR; lines 2 12 '\r'; } > CRNP2              # -n +2
{ cat HCR; cat c/CR.TXT; } > CRALL                # more than it has
# the size of the file: where it is, and where it ends
flt 1 '4201 1 e' '-n 2 LF.TXT CR.TXT' ERR CR2
flt 1 '4202 1 e' '-n 2 LF.TXT CR.TXT' ERR CR2
flt 1 '4202 1 e' '-c 2 LF.TXT CR.TXT' ERR CRC2
# reading backwards: the seek, the read, and a read that comes short
flt 1 '4200 1 e' '-n 2 LF.TXT CR.TXT' ERR CR2
flt 1 '3FFF 1 e' '-n 2 LF.TXT CR.TXT' ERR CR2
flt 1 '3FFF 1 s' '-n 2 LF.TXT CR.TXT' ERR CR2
# the same in the second buffer from the end
printf '==> BIG.TXT <==\r\ntail: BIG.TXT: read error\r\n' > ERRBIG
flt 1 '4200 2 e' '-n 4500 BIG.TXT CR.TXT' ERRBIG CRALL
flt 1 '3FFF 2 e' '-n 4500 BIG.TXT CR.TXT' ERRBIG CRALL
flt 1 '3FFF 2 s' '-n 4500 BIG.TXT CR.TXT' ERRBIG CRALL
# the seek to the part wanted, once it is found
flt 1 '4200 2 e' '-n 2 LF.TXT CR.TXT' ERR CR2
flt 1 '4200 1 e' '-c 2 LF.TXT CR.TXT' ERR CRC2
flt 1 '4200 1 e' '-c +2 LF.TXT CR.TXT' ERR CRCP2
# copying it: the first read, and a later one, after 4096 bytes are out
flt 1 '3FFF 2 e' '-n 2 LF.TXT CR.TXT' ERR CR2
flt 1 '3FFF 1 e' '-c 2 LF.TXT CR.TXT' ERR CRC2
flt 1 '3FFF 1 e' '-c +2 LF.TXT CR.TXT' ERR CRCP2
tail -c 6000 c/BIG.TXT | head -c 4096 > big4096
printf 'tail: BIG.TXT: read error\r\n' > ERRBIG2
printf '==> BIG.TXT <==\r\n' > HBIG
flt 1 '3FFF 2 e' '-c 6000 BIG.TXT CR.TXT' HBIG big4096 ERRBIG2 CRALL
tail -n 150 c/BIG.TXT | head -c 4096 > bign4096
flt 1 '3FFF 4 e' '-n 150 BIG.TXT CR.TXT' HBIG bign4096 ERRBIG2 CRALL
# dropping lines from the start, and copying what follows them
flt 1 '3FFF 1 e' '-n +2 LF.TXT CR.TXT' ERR CRNP2
# line 150 starts in the second buffer: the rest of that is out
tail -n +150 c/BIG.TXT | head -c 2083 > big2083
{ cat HCR; lines 150 12 '\r'; } > CRNONE
flt 1 '3FFF 3 e' '-n +150 BIG.TXT CR.TXT' HBIG big2083 ERRBIG2 CRNONE
# standard input, and a file alone
printf 'tail: standard input: read error\r\n' > ERRIN
flt 1 '3FFF 1 e' '-n 2 <LF.TXT' ERRIN
flt 1 '4202 1 e' '-n 2 <LF.TXT' ERRIN
printf 'tail: LF.TXT: read error\r\n' > ERR1
flt 1 '4200 1 e' '-n 2 LF.TXT' ERR1
# a call that is not made is not said to be: nothing fails
step bytes 0 'fault 3FFF 9 e tail -n 2 LF.TXT'
raw "fault 3FFF 9 e tail.com -n 2 LF.TXT >o$n.out"
raw "call rc $n"
printf 'l11\nl12\nfault: not fired, vector restored\r\n' > want/$n
# and afterwards DOS is as it was
t 0 'tail -n 2 LF.TXT' 'l11\nl12\n'

# --- little memory.  tail.com needs its buffer and stack, about 7.5 KB
# with the program, and 4 KB more only for a device read from its end.
# With 10 KB less the environment there is no room for that ring:
# files, standard input from a file or a pipe, and a device read from
# the start do without
low 0 10 '-n 2 LF.TXT' 'l11\nl12\n'
low 0 10 '-c 5 CRLF.TXT' 'l12\r\n'
low 0 10 '-n +11 CR.TXT' 'l11\rl12\r'
lowf 0 10 '-n 2 LONG.TXT' long2
lowf 0 10 '-n 4500 BIG.TXT' big4500
lowf 0 10 '-n +4000 BIG.TXT' bigfrom4000
lowf 0 10 '-c 70001 BIG.TXT' bigc70001
low 0 10 '-n 2 <CR.TXT' 'l11\rl12\r'
step bytes 0 'type MIX.TXT | lowmem 10 tail -n 6'
raw "type MIX.TXT | lowmem 10 tail.com -n 6 >o$n.out"
raw "call rc $n"
cp MIX.6 want/$n
raw 'keys a~b~c~^~'
low 0 10 '-n +2' 'b\r\nc\r\n'
raw 'keys abc~de~^~'
low 0 10 '-c +3' 'c\r\nde\r\n'
# a device read from its end is refused, before anything is read of it,
# and tail goes on
raw 'keys a~b~^~'
low 1 10 '-n 1' 'tail: standard input: not enough memory\r\n'
low 1 10 '-c 1 -' 'tail: standard input: not enough memory\r\n'
low 1 10 '-n 1 CON LF.TXT - CR.TXT' \
    '==> CON <==\r\ntail: CON: not enough memory\r\n\r\n==> LF.TXT <==\r\nl12\n\r\n==> standard input <==\r\ntail: standard input: not enough memory\r\n\r\n==> CR.TXT <==\r\nl12\r'
# the keys are still there: with room for the ring they are read
low 0 14 '-n 1' 'b\r\n'
raw 'keys'
# with too little for the buffer nothing is done
low 1 5 '-n 2 LF.TXT' 'tail: not enough memory\r\n'
low 1 5 '-n +2 LF.TXT' 'tail: not enough memory\r\n'
low 1 5 '--version' 'tail: not enough memory\r\n'

# --- the console as output: CR LF for every line ending
scr 'tail -n 3 LF.TXT' 'l10\nl11\nl12\n'
scr 'tail -n 3 CRLF.TXT' 'l10\nl11\nl12\n'
scr 'tail -n 3 CR.TXT' 'l10\nl11\nl12\n'
scr 'tail LF.TXT' 'l3\nl4\nl5\nl6\nl7\nl8\nl9\nl10\nl11\nl12\n'
scr 'tail CR.TXT' 'l3\nl4\nl5\nl6\nl7\nl8\nl9\nl10\nl11\nl12\n'
scr 'tail -n +10 CR.TXT' 'l10\nl11\nl12\n'
scr 'tail -n +10 LF.TXT' 'l10\nl11\nl12\n'
scr 'tail MIX.TXT' 'a\nb\nc\nd\n\ne\n\nf\n'
scr 'tail -n 5 MIX.TXT' 'd\n\ne\n\nf\n'
scr 'tail -n +3 MIX.TXT' 'c\nd\n\ne\n\nf\n'
scr 'tail -n 6 BLANK.TXT' '\n\n\n\n\nx\n'
scr 'tail NOEOL.TXT' 'one\ntwo\n'
scr 'tail -n 3 <CR.TXT' 'l10\nl11\nl12\n'
scr 'type CR.TXT | tail -n 3' 'l10\nl11\nl12\n'
scr 'tail -n 2 LF.TXT CR.TXT NOEOL.TXT' \
    '==> LF.TXT <==\nl11\nl12\n\n==> CR.TXT <==\nl11\nl12\n\n==> NOEOL.TXT <==\none\ntwo\n'
# bytes are chosen first, and their line endings then written as CR LF:
# the LF of a split CR LF is a line ending
scr 'tail -c 7 CR.TXT' '11\nl12\n'
scr 'tail -c 12 LF.TXT' 'l10\nl11\nl12\n'
scr 'tail -c 11 CRLF.TXT' '\nl11\nl12\n'
scr 'tail -c +6 SHORT.TXT' '2\nl3\n'
scr 'tail -c +4 SHORT.TXT' '\nl2\nl3\n'
# line endings on both sides of the read buffer
scr 'tail -n +2 EDGE6.TXT' '\nz\n'
scr 'tail -n 2 BACK1.TXT' 'b\nc\n'
scr 'tail -c +4094 EDGE1.TXT' 'xx\nnext\n'
scr 'tail -c +4094 EDGE6.TXT' 'xx\n\nz\n'
scr 'tail --version' "tail (dos-tail16) $(cat "$top/VERSION")\n"

SDL_VIDEODRIVER=dummy SDL_AUDIODRIVER=dummy timeout 600 \
    "$DOSBOX" -defaultconf -silent -nogui -nomenu \
    -set "cpu cputype=8086" -set "cpu cycles=max" \
    -c "mount c \"$work/c\"" \
    -c "imgmount b \"$work/b.img\" -t floppy" \
    -c "c:" -c "steps.bat" -c "exit" >dosbox.log 2>&1

# ------------------------------------------------------------------
# checks

ok()     { pass=$((pass + 1)); }
not_ok() { echo "FAIL: $*"; fail=$((fail + 1)); }

# check NAME COMMAND...
check() {
    name=$1
    shift
    if "$@"; then ok; else not_ok "$name"; fi
}

# rows: standard input without its trailing empty lines
rows() {
    awk '{ row[NR] = $0; if ($0 != "") last = NR }
         END { for (r = 1; r <= last; r++) print row[r] }'
}

i=1
while [ $i -le $n ]; do
    cmd=$(cat want/$i.cmd)
    out=c/O$i.OUT

    got=$(tr -d ' \r' < "c/R$i.OUT" 2>/dev/null | sed 's/^rc//')
    if [ "$got" = "$(cat want/$i.rc)" ]; then
        ok
    else
        not_ok "step $i ($cmd): exit status ${got:-missing}," \
            "expected $(cat want/$i.rc)"
    fi

    case $(cat want/$i.kind) in
    bytes)
        if [ -f "$out" ] && cmp -s "$out" want/$i; then
            ok
        else
            not_ok "step $i ($cmd): output differs"
            cmp "$out" want/$i 2>&1 | sed 's/^/    /'
        fi ;;
    says)
        if tr -d '\r' < "$out" 2>/dev/null | grep -qxF -- "$(cat want/$i)"; then
            ok
        else
            not_ok "step $i ($cmd): no line '$(cat want/$i)'"
            sed 's/^/    /' "$out" 2>/dev/null
        fi ;;
    screen)
        # the rows of the screen, without the empty ones below the text
        tr -d '\r' < "$out" 2>/dev/null | rows > got.txt
        # a line wider than the screen wraps, and more than 24 lines
        # scroll: the cursor is on the row after the last
        fold -w 80 want/$i | tail -n 24 | rows > want.txt
        if cmp -s got.txt want.txt; then
            ok
        else
            not_ok "step $i ($cmd): the screen differs"
            diff want.txt got.txt | sed 's/^/    /'
        fi ;;
    esac
    i=$((i + 1))
done

# --help, in HELP.OUT: -h and -? write the same
help=c/HELP.OUT
check "help: usage" grep -q '^Usage: tail \[-n \[+\]NUMBER | -c \[+\]NUMBER\] \[FILE\]' $help
check "help: every line ends in CR LF" sh -c \
    "test \$(grep -c . $help) = \$(tr -cd '\r' < $help | wc -c)"
check "help: fits the screen" sh -c \
    "! tr -d '\r' < $help | awk 'length(\$0) > 79' | grep -q ."
check "help: -h same as --help" cmp -s $help c/HELP2.OUT
check "help: -? same as --help" cmp -s $help c/HELP3.OUT

# the full disk: B: took what fits of the output, and no more
check "full disk: the floppy is full" sh -c \
    "mdir -i b.img ::OUT.TXT 2>/dev/null | grep -q ' 0 bytes free'"

# the GR-DOS help topic: its header, plain ASCII, and lines that fit an
# 80-column screen
topic=$top/help/topics/TAIL.txt
check "help topic: header" test "$(sed -n 1p "$topic")" = "Topic: TAIL"
check "help topic: Files" grep -qx 'Files: TAIL.COM' "$topic"
check "help topic: ASCII" sh -c "! LC_ALL=C grep -q '[^ -~]' '$topic'"
check "help topic: width" sh -c "! awk 'length(\$0) > 79' '$topic' | grep -q ."

# ------------------------------------------------------------------

echo "$pass passed, $fail failed"
if [ "$fail" -ne 0 ] || [ "${KEEP:-0}" = 1 ]; then
    echo "work directory: $work"
else
    rm -rf "$work"
fi
[ "$fail" -eq 0 ]
