# tail16

A POSIX-style `tail` for 16-bit real-mode DOS, written in 8086 assembly
and built with [JWasm](https://github.com/Baron-von-Riedesel/JWasm).

`tail.com` is a 2.8 KB `.COM` program that runs on any DOS from 2.0 and
an original PC up. It copies the last lines or bytes of files, or of
its standard input, to standard output, and it reads text from DOS,
Unix and classic Mac OS alike: a line ends at a CR LF, a LF or a CR.

It is the companion of [gr-dos/head16](https://github.com/gr-dos/head16)
and is laid out the same way: the
[gr-dos/hello16](https://github.com/gr-dos/hello16) conventions as a
layout 2 (assembly only) utility, assembled with JWasm, in MASM syntax,
rather than NASM (see [Building](#building)).

## Usage

    tail [-n [+]NUMBER | -c [+]NUMBER] [--] [FILE]...

    tail FILE                the last 10 lines of FILE
    tail -n 3 FILE           the last 3 lines
    tail -n +3 FILE          FILE from its line 3 on
    tail -c 512 FILE         the last 512 bytes
    tail -c +513 FILE        FILE from its byte 513 on
    tail A.TXT B.TXT         the last 10 lines of each, under its name
    dir | tail -n 5          the last 5 lines of standard input
    tail -n 5 A.TXT - <B.TXT - is standard input, in its place
    tail --help              show help (also -h, -?)
    tail --version           show version

The exit status is 0 when every input was read, and 1 if an input could
not be opened or read, the output failed, a device gave more input than
`tail` can hold, or an option was bad.

### Options

- **`-n NUMBER`** copies the last NUMBER lines of each input instead of
  the last 10. `-n 0` copies nothing. `-n -NUMBER`, `-nNUMBER` and the
  historical `-NUMBER` (`tail -5`) mean the same.
- **`-n +NUMBER`** copies each input from its line NUMBER on, the first
  line being 1: `-n +2` leaves the first line out. `+0` is `+1`.
- **`-c NUMBER`** copies the last NUMBER bytes (`-c -NUMBER` too), and
  **`-c +NUMBER`** each input from its byte NUMBER on, the first being 1.
  Bytes are counted as they are in the input, a CR LF as two, and the
  part copied may start between the two.
- NUMBER is a decimal number. One too large for 32 bits is the largest:
  from the end that means the whole input, from the start none of it.
- The last of `-n`, `-c` and `-NUMBER` on the command line is the one
  used.
- **`--`** ends the options, so that a later `-NAME` is a file.
- Options come before the operands (POSIX): in `tail A.TXT -n 2`, `-n`
  and `2` are file names.
- `-f` (follow a growing file) is not provided, nor the historical
  `+NUMBER` without `-n`.

### Operands

- **Files** are read in command-line order. A file that cannot be
  opened or read is reported on standard error, and `tail` goes on with
  the next.
- **`-`** is standard input, wherever it appears. With no operands,
  `tail` reads standard input: a redirected file, a pipe, or the
  keyboard (Ctrl+Z, then Enter, ends typed input). Standard input is
  what follows the position its handle is at, and is read to its end:
  a second `-` finds nothing more, except at the keyboard, where it
  reads what is typed next, up to another Ctrl+Z.
- **Several operands**: each input's part follows a header with its name
  as it was typed (`standard input` for `-`), and an empty line
  separates one input from the next, as POSIX has it:

      ==> A.TXT <==
      last line of A.TXT

      ==> B.TXT <==
      last line of B.TXT

  The header and the empty line are written with CR LF.
- `tail` does not expand wildcards, and splits the command line at
  blanks only: quotes are not special.

### Line endings

A line ends at a **CR LF** (DOS), a **LF** (Unix) or a **CR** (classic
Mac OS). A CR LF is one line ending, also when the two bytes fall in
different reads of the file; a LF followed by a CR is two. The formats
can be mixed in one file. A last line with no ending still counts as a
line, and the ending of the last line starts no line after it.

What is written depends on where standard output goes:

- **To the console**, every line ending is written as CR LF, so that a
  Unix or Mac file reads properly on the screen.
- **To a file, a pipe or another device**, the bytes are copied
  unchanged: each line keeps the ending it had, mixed endings stay
  mixed, and nothing is added after a last line that has no ending. So
  `tail -n 5 UNIX.TXT >NEW.TXT` gives a file with LF endings.

With `-c` the bytes are chosen first, as they are in the input, and
written the same way. To a file that is exactly the bytes asked for,
also when they start at the LF of a CR LF. On the console that LF is a
line ending like any other, and is written as CR LF.

"The console" is a character device that DOS marks as the console
output (bits 7 and 1 of its device information, INT 21h 4400h): `CON`.
`NUL`, `PRN` and `AUX` get the bytes unchanged, and so does a device
that is only the console input.

### Files, devices and memory

All I/O is DOS handle I/O (INT 21h 3Fh/40h/42h), a 4 KB buffer at a
time. How an input is read depends on what it is:

- **A disk file** is not read through. DOS gives its size (a seek to
  its end); for `-c` that is enough to know where to start. For lines,
  `tail` reads backwards from the end, a buffer at a time, counting
  line endings until it has found where the first line wanted starts.
  Then it seeks there and copies to the end. So `tail` of a large file
  reads only its end, lines are never held in memory, and neither their
  length nor the size of the file is limited. `-c +NUMBER` seeks past
  the bytes not wanted; `-n +NUMBER` reads and drops the lines before.
- **A redirected standard input and a pipe** are disk files to DOS (a
  pipe is a temporary file the shell wrote), and are read the same way.
- **A character device** (the keyboard, `AUX`) can only be read forwards
  and has no size. Counting from the start that does not matter. From
  the end, its input is kept in a ring in memory, and when the input
  ends the part wanted is copied from the ring. The ring is all the
  memory DOS gave `tail.com` that the program, its buffer and its stack
  do not use: about 56 KB when 64 KB are free. If the device gave more
  than the ring holds *and* more of it was wanted than is held, `tail`
  copies what it holds, reports `too much input: only its end is
  copied`, and exits with status 1.

In a disk file a Ctrl+Z (1Ah) is a byte like any other, and does not
end the file. A character device's input, the keyboard's too, does end
at a Ctrl+Z. The DOS console driver ends a *write* at a Ctrl+Z; `tail`
skips the Ctrl+Z and writes the rest, so a file that has one is still
shown in full on the screen.

`tail.com` needs about 7.5 KB of memory: the program, the buffer and a
small stack. With less it reports `not enough memory` and does nothing.
The ring is only needed for a character device read from its end, and
must then be at least 4 KB, so about 11.5 KB in all: with less, that
operand is reported (`tail: CON: not enough memory`) before anything is
read of it, the exit status is 1, and `tail` goes on with the next
operand. Files, a redirected standard input, a pipe, and any input
counted from the start never need it.

## Building

Everything is built and tested on a Linux host, driven by GNU make:

    make         # builds tail.com
    make test    # runs the test suite under DOSBox-X
    make dist    # builds build/tail16-VERSION.zip
    make check   # tests the build itself
    make clean

`make` first runs `scripts/fetch-jwasm`, which fetches the JWasm source
at the commit pinned in that script and builds it into `build/tools`
(this needs `git`, `make` and a C compiler; JWasm is not packaged by
the common distributions). To use another JWasm, name it, on the
command line or in the environment:

    make JWASM=/usr/local/bin/jwasm

`JWASM` wins over the pinned one whenever it is given, for `tail.com`
and for the test helpers. `build/jwasm.path` records the assembler last
used, so a build with another one, or without `JWASM` again, assembles
everything again.

`tail.com` is a flat binary assembled straight from `tail.asm`
(`jwasm -bin`), with no linker and no library, and `.8086` makes JWasm
reject any instruction newer than the 8086's. The same source and the
pinned JWasm give the same bytes on every host.

`make dist` (`scripts/mkdist`) is reproducible too: every entry of the
archive has the time `SOURCE_DATE_EPOCH`, as UTC, and the entries are in
a fixed order with no owner or extra fields. Without `SOURCE_DATE_EPOCH`
the time is that of the last git commit or, outside a git checkout,
1980-01-01 (315532800), so a release is the same archive wherever it is
packaged.

`make check` runs `tests/build.sh`, which tests both in a copy of the
tree: that a `JWASM` override is used, also after a build with the
pinned assembler, and that two clean packaging runs give identical
archives.

### Tests

`make test` runs `tests/run.sh`, which needs `dosbox-x` and `mtools` on
the host (override the emulator with `DOSBOX=`; set `KEEP=1` to keep the
work directory). There is no C version to compare against, so the
script is the specification. It builds fixtures in a temporary
directory, writes one batch file holding every DOS-side step, runs it
in a headless DOSBox-X emulating an 8086, and checks the results on the
host:

- redirected output byte for byte, for all three line-ending formats,
  mixed endings, a last line with no ending, empty lines, empty and
  short files, a 10,000-byte line, 205 KB files in each format, line
  endings on both sides of a buffer boundary read backwards and
  forwards, and Ctrl+Z bytes;
- lines and bytes, counted from the end and from the start, with counts
  of 0, of more than there is, and too large for 32 bits, and byte
  counts that split a CR LF;
- standard input from a redirected file, a pipe and the keyboard, and
  named more than once;
- the headers for several files;
- options, bad options, and files that cannot be opened;
- diagnostics on standard error, a full disk, and exit statuses;
- DOS calls that fail: getting a file's size, a seek and a read (failed
  or short) while reading backwards, the seek to the part wanted, and a
  read while copying, each followed by another file that must still be
  copied;
- little memory: files, pipes and forward reading without room for the
  ring, a device read from its end refused, and too little for the
  buffer;
- output to the console, by reading the text screen back.

Helpers make these possible. Five are small 8086 programs in `tests/`:
`err2out.com` runs `tail` with standard error sent to standard output
(DOS shells cannot redirect it), `keys.com` types keys into the BIOS
keyboard buffer, and `scrdump.com` writes the text screen to a file.
`fault.com` runs `tail` with INT 21h intercepted, and makes the Nth call
of a given function fail, or a read come short; when `tail` has ended it
puts the vector back, and writes a line that says whether the call was
reached and whether the vector is the one it found, which the tests
compare with the rest of the output. `lowmem.com` takes all the free
memory but a few kilobytes and runs `tail` in what is left. So
`tail.com` itself has no test code in it. The sixth, `tail8.com`, is `tail.asm` assembled with
`-DRING=8`: a `tail` whose ring for device input is 8 bytes, so that a
few typed keys fill it, come round in it, and are too many for it.

## Conventions

As in [gr-dos/hello16](https://github.com/gr-dos/hello16):

- `main` only changes by merging a pull request, and the `test` job of
  `.github/workflows/ci.yml` must pass first.
- `tail --version` prints `tail (dos-tail16) VERSION`, with the one line
  of the `VERSION` file, which the `Makefile` passes to the assembler.
  Versions are MS-DOS style: `0.01`, `0.02`, ... `1.00`.
- `.github/workflows/release.yml` runs on every push to `main`. If
  `VERSION` names a version with no `v<VERSION>` tag yet, it builds and
  tests `tail.com`, tags the merge commit, and publishes a GitHub
  release with `tail.com` and `tail16-VERSION.zip` (the program, its
  GR-DOS help topic `help/topics/TAIL.txt`, this README and the
  license). To release, bump `VERSION` in the pull request.

## Files

- `tail.asm`: the program
- `Makefile`: the JWasm build (`make`, `make test`, `make dist`,
  `make check`, `make clean`)
- `scripts/fetch-jwasm`: fetch and build the pinned JWasm
- `scripts/mkdist`: write the reproducible release archive
- `VERSION`: the version, assembled in and printed by `--version`
- `help/topics/TAIL.txt`: the GR-DOS help topic
- `tests/run.sh`: the test suite, run under DOSBox-X by `make test`
- `tests/*.asm`: the test helpers
- `tests/build.sh`: the tests of the build, run by `make check`
- `.github/workflows/ci.yml`: build and test on PRs and pushes to `main`
- `.github/workflows/release.yml`: tag and release when `VERSION` changes

## License

MIT. See `LICENSE`.
