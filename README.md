# IQR – QR codes on IBM i 5250 screens

A QR code encoder written in ILE RPG that draws QR codes directly on a
5250 display file. No graphics, no Java, no PASE: just blanks and display
attributes.

* QR Code Model 2, versions 1–40, error correction levels L, M, Q and H
* Numeric, alphanumeric and byte mode, chosen automatically from the content
* Text is passed and encoded in UTF-8 (umlauts and € work)
* Rendering for 5250 screens: one QR module = 2 screen cells
* Works with 24×80 (QR version 1) and 27×132 screens (QR versions 1 and 2)
* PNG and SVG output for web pages, e-mails or documents (all versions)
* SQL functions `iqrRenderPNG` and `iqrRenderSVG`
* Verified against an established reference encoder; tested by scanning
  real 5250 screens with a phone camera

## How it works on a 5250 screen

A 5250 screen can't display pixels, but every field can switch the display
attribute. The service program fills a screen field with blanks and 5250
attribute bytes:

| Byte    | Meaning                     | Displayed as          |
|---------|-----------------------------|-----------------------|
| `x'23'` | white + reverse image       | following cells white |
| `x'20'` | normal                      | following cells black |
| `x'40'` | blank                       | in the current color  |

Each attribute byte takes up one screen cell itself and shows as a blank.
Since one QR module is two cells wide, the attribute bytes always fit into
dark cells, so every module is displayed exactly. Two cells per module also
make the modules roughly square, because a 5250 character cell is about
twice as tall as it is wide.

The number of screen rows limits the QR version. A symbol needs its own
rows plus a light border (quiet zone) of one row above and below:

| Screen | Rows for the QR code | QR version     | Max. digits | Max. A–Z, 0–9 | Max. bytes |
|--------|----------------------|----------------|-------------|---------------|------------|
| 24×80  | 23                   | 1 (21×21)      | 41          | 25            | 17         |
| 27×132 | 27                   | 2 (25×25)      | 77          | 47            | 32         |

Capacities are for error correction level L.

## Project layout

| Directory    | Contents                                                        |
|--------------|-----------------------------------------------------------------|
| `QRPGLESRC`  | `iqrsrv.rpgle` – service program, `iqrdemo.rpgle` – demo    |
| `QRPGLEINC`  | `iqrsrv.rpgleinc` – prototypes, templates and constants       |
| `QSRVSRC`    | `iqrsrv.bnd` – binder source of the service program           |
| `QDDSSRC`    | `iqrdemo.dspf` – display file of the demo                     |
| `QRPGUNIT`   | `iqrunit.rpgle` – iRPGUnit test suite                         |
| `QSQLSRC`    | `iqrsrv.sql` – SQL functions over the service program         |
| `QCLSRC`     | `iqrbuild.clle` – build program                               |

## Installation

Requirements: IBM i 7.5 (it was developed and tested on 7.5; earlier
releases might work but haven't been tested), ILE RPG and CL compilers.
Optional, for the unit tests: [iRPGUnit](https://github.com/tools-400/irpgunit)
(tested with version 6.0.15).

1. Copy the project to a directory in the IFS, for example with git:

   ```
   git clone https://github.com/qpgmr-de/ibmi-qrcode.git /home/me/ibmi-qrcode
   ```

   Make sure the files are tagged as UTF-8 (CCSID 1208). If you copied them
   another way, run in PASE: `find /home/me/ibmi-qrcode -type f -exec setccsid 1208 {} \;`

2. Compile the build program and build all objects into your library.
   Source paths are relative, so change to the project directory first:

   ```
   CHGCURDIR  DIR('/home/me/ibmi-qrcode')
   CRTBNDCL   PGM(MYLIB/IQRBUILD) SRCSTMF('QCLSRC/iqrbuild.clle')
   CALL       PGM(MYLIB/IQRBUILD) PARM(MYLIB)
   ```

   To build the unit tests as well, pass the iRPGUnit library as second
   parameter:

   ```
   CALL       PGM(MYLIB/IQRBUILD) PARM(MYLIB RPGUNIT)
   ```

   This creates:

   | Object    | Type      | Description                                   |
   |-----------|-----------|-----------------------------------------------|
   | IQRSRV  | `*SRVPGM` | QR code encoder and 5250 renderer             |
   | IQRDEMO | `*FILE`   | Demo display file                             |
   | IQRDEMO | `*PGM`    | Demo program                                  |
   | IQRUNIT | `*SRVPGM` | iRPGUnit test suite (only with iRPGUnit)      |

   and the SQL functions `IQRRENDERPNG` and `IQRRENDERSVG`.

   `CRTDSPF` can't compile stream files, so the build program copies the
   DDS into a source member in QTEMP. Everything else is compiled directly
   from the IFS; the SQL functions are created with `RUNSQLSTM`.

3. Run the unit tests (optional, requires iRPGUnit):

   ```
   RPGUNIT/RUCALLTST TSTPGM(MYLIB/IQRUNIT) LIBL(*JOBD) JOBD(RPGUNIT/RPGUNIT)
   ```

   Use the library you installed iRPGUnit into instead of `RPGUNIT`. The
   suite has 38 test cases; the expected values were computed with a
   reference QR encoder.

## Demo program

```
ADDLIBLE MYLIB
CALL IQRDEMO
```

The 24×80 layout with the default text. This is a text mock-up of the screen,
but the QR code is the real symbol from IQRSRV (`██` = one dark module = two
screen cells):

```text
┌────────────────────────────────────────────────────────────────────────────────┐
│ QR Code Generator                                                              │
│                                 ██████████████    ████  ██  ██████████████     │
│                                 ██          ██    ██  ████  ██          ██     │
│ Text to encode:                 ██  ██████  ██  ██    ██    ██  ██████  ██     │
│ HTTPS://PUB400.COM______        ██  ██████  ██  ██  ██      ██  ██████  ██     │
│ ________________________        ██  ██████  ██  ██      ██  ██  ██████  ██     │
│ ________________________        ██          ██  ██  ████    ██          ██     │
│ ________________________        ██████████████  ██  ██  ██  ██████████████     │
│                                                 ██████                         │
│ Error correction: L             ██  ██████████    ██████    ██████████         │
│ L=7% M=15% Q=25% H=30%                    ██  ██  ████  ██████  ██      ██     │
│ Boost ECC (Y/N) : Y             ████  ████  ████  ████  ██  ████        ██     │
│                                 ██  ██████      ██████  ████    ████████       │
│ Version  : 1 (21x21)            ██  ████    ██          ██  ████               │
│ ECC used : M (15%) +                            ██████        ██  ████████     │
│ Mask     : 2                    ██████████████      ████      ████████         │
│ Mode     : Alphanumeric         ██          ██  ████    ██    ██  ██████       │
│ Used     : 18/25 chars          ██  ██████  ██  ██  ██████          ██  ██     │
│                                 ██  ██████  ██  ██      ██        ████         │
│                                 ██  ██████  ██  ████  ████████  ██             │
│                                 ██          ██        ██    ██      ██  ██     │
│                                 ██████████████  ██    ████████  ████           │
│ F3=Exit  F5=Reset                                                              │
│                                                                                │
└────────────────────────────────────────────────────────────────────────────────┘
```

Type a text on the left; the QR code on the right is updated with Enter.
Changing the error correction level or the boost option updates it right
away.

| Field / key      | Function                                                   |
|------------------|------------------------------------------------------------|
| Text to encode   | Up to 96 characters (CNTFLD: 2×48 on 132, 4×24 on 80 columns) |
| Error correction | L, M, Q or H (default L = largest capacity)                |
| Boost ECC        | Y = use the highest level that still fits the version      |
| F3 / F12         | Exit                                                       |
| F5               | Reset input                                                |
| F6               | Switch QR version 1 / 2 (27×132 only)                      |

On the left, the demo shows version, error correction level used, mask,
mode and usage (e.g. `18/47 chars`). Text that is too long shows a message
such as `Too long! Max 32 bytes`.

You get the 27×132 layout on a device that supports it, for example an
ACS session with display type 3477. Otherwise the 24×80 layout is used.

## Using the service program

Include the prototypes and bind to IQRSRV:

```rpgle
/copy iqrsrv.rpgleinc
```

Compile with `INCDIR('<project directory>/QRPGLEINC')` and
`BNDSRVPGM((MYLIB/IQRSRV))`.

The text parameters are UTF-8 (`varchar ccsid(*utf8) const`). You can pass
any character or Unicode field; the compiler converts it. A character that
doesn't exist in the CCSID of your field is lost before the call: CCSID 273
has no €, so use a Unicode field (or CCSID 1141) for such text.

Programs compiled against signature `IQRSRV V1` must be recompiled, because
the text parameters used the job CCSID there.

### Render a QR code into a screen field

Your program only provides the screen field. The easiest option is one
`CNTFLD` field; `CNTFLD` requires an input-capable field, so it is
protected with `DSPATR(PR)`. Example: 23 lines of 51 cells:

```
     A            QRC80       1173A  B  1 29CNTFLD(51)
     A                                      DSPATR(PR)
```

```rpgle
dcl-ds info likeds(qrInfo_t);
dcl-s rc int(10);

rc = qrRender5250('HTTPS://EXAMPLE.COM'   // text (converted to UTF-8)
                 : 'L'                    // error correction L/M/Q/H
                 : *on                    // boost error correction
                 : 0                      // version, 0 = smallest that fits
                 : qrc80                  // screen area
                 : 23                     // rows
                 : 51                     // cells per row
                 : info);

if rc <> #QR_OK;
  msg = info.message;                     // e.g. 'Too long! Max 25 chars'
endif;
```

The area is a contiguous buffer of rows × width bytes, so a data structure
over consecutive one-row output fields works as well. The symbol is
centered; the area needs at least `size + 2` rows and `(size + 2) × 2 + 1`
cells per row (size = 21 for version 1, 25 for version 2).
`qrMaxVersion5250(rows: width)` returns the largest version that fits.

### Create a PNG or SVG image

Encode once with `qrEncode`, then render the symbol. Both procedures take
the pixels per module (1–50) and the light border in modules (0–50; the
QR standard asks for 4).

```rpgle
dcl-ds symbol likeds(qrSymbol_t);
dcl-ds info   likeds(qrInfo_t);
dcl-s png    char(200000) ccsid(*hex);   // binary data
dcl-s pngLen int(10);
dcl-s svg    varchar(#QR_SVG_MAX) ccsid(1208);

rc = qrEncode('HTTPS://EXAMPLE.COM': 'M': 1: 40: *on: symbol: info);

rc = qrRenderPNG(symbol: 8: 4: png: %size(png): pngLen);
// %subst(png: 1: pngLen) is the PNG file

svg = qrRenderSVG(symbol: 8: 4);         // <svg ...>...</svg>
```

* **PNG**: 1 bit grayscale, not compressed (no compression library on
  IBM i needed). Version 1 at 8 pixels per module is about 7 KB, version 10
  about 34 KB. The buffer must be declared with `ccsid(*hex)`. If it is too
  small, `qrRenderPNG` returns `#QR_ERR_SIZE` and the required size in the
  length parameter. Write the data to a stream file without CCSID
  conversion.
* **SVG**: UTF-8 text, one white rectangle and one black path. It scales
  without loss; the scale only sets the default width and height. Version 1
  is about 1.7 KB. It can be written to a `.svg` file or placed directly
  into an HTML page.

### SQL functions

`iqrRenderPNG` and `iqrRenderSVG` encode a text and return the image, or
NULL if anything goes wrong (text too long, invalid parameter, image too
large). They are external functions over `qrRenderPNG_SQL` and
`qrRenderSVG_SQL` in IQRSRV.

```sql
VALUES MYLIB.iqrRenderPNG('HTTPS://PUB400.COM');

SELECT id, MYLIB.iqrRenderPNG(url, 'Q', 4, 4) AS qr
  FROM mytable;

CALL QSYS2.IFS_WRITE_BINARY(
       PATH_NAME   => '/home/me/qr.png',
       LINE        => MYLIB.iqrRenderPNG('HTTPS://PUB400.COM'),
       OVERWRITE   => 'REPLACE',
       END_OF_LINE => 'NONE');
```

| Parameter | Description                                              | Default |
|-----------|----------------------------------------------------------|---------|
| `text`    | Text to encode, `VARCHAR(16000) CCSID 1208`              |         |
| `ecc`     | Error correction L, M, Q or H (boosted if the data fits) | `'M'`   |
| `scale`   | Pixels per module, 1–50                                  | `8`     |
| `border`  | Light border in modules, 0–50                            | `4`     |

`iqrRenderPNG` returns a `BLOB(1M)`, `iqrRenderSVG` a `CLOB(320000)` in
UTF-8 (CCSID 1208).

### Procedures

| Procedure            | Description                                              |
|----------------------|----------------------------------------------------------|
| `qrEncode`           | Encode text into a symbol (`qrSymbol_t`), versions 1–40  |
| `qrIsDark`           | Check a module of a symbol                               |
| `qrMaxVersion5250`   | Largest version for a screen area                        |
| `qrRender5250`       | Encode and render into a screen area                     |
| `qrRenderSymbol5250` | Render an encoded symbol into a screen area              |
| `qrRenderPNG`        | Render an encoded symbol as a PNG image                  |
| `qrRenderSVG`        | Render an encoded symbol as an SVG image (UTF-8 text)    |
| `qrRenderPNG_SQL`    | SQL function `iqrRenderPNG` (`PARAMETER STYLE SQL`)      |
| `qrRenderSVG_SQL`    | SQL function `iqrRenderSVG` (`PARAMETER STYLE SQL`)      |

For other output formats, for example printer data, loop over the modules
with `qrIsDark(symbol: x: y)`.

Return codes: `#QR_OK`, `#QR_ERR_TOO_LONG`, `#QR_ERR_AREA`, `#QR_ERR_PARM`,
`#QR_ERR_SIZE`.
`qrInfo_t` returns the version, error correction level used, mask, mode,
data length, capacity and an error message. All procedures are documented
in `QRPGLEINC/iqrsrv.rpgleinc`.

## License

MIT License, see [LICENSE](LICENSE).

## Credits

The encoding steps (segment encoding, Reed–Solomon error correction,
module placement and mask selection) follow the structure of
[Project Nayuki's QR Code generator library](https://www.nayuki.io/page/qr-code-generator-library)
(MIT License). The unit tests compare against results of that library.

QR Code is a registered trademark of DENSO WAVE INCORPORATED.
