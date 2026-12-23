**free
///
// IQRUNIT - iRPGUnit test suite for service program IQRSRV
//
// Every test procedure calls one IQRSRV procedure and compares the
// result (return code, version, ECC level, mask, Adler-32 checksum of
// the modules / screen cells / PNG and SVG bytes) with expected values.
// The expected values were computed with Project Nayuki's reference
// implementation (Python package qrcodegen); the rendered screens, PNG
// and SVG images were checked and decoded with OpenCV.
//
// Requires iRPGUnit (https://github.com/tools-400/irpgunit) in the
// library list.
//
// Build: CALL IQRBUILD PARM(<library> <iRPGUnit library>) from the
//        project directory, see QCLSRC/iqrbuild.clle and README.md
// Run:   RUCALLTST TSTPGM(<library>/IQRUNIT)
//
// @version 2.2
// @date    2026-12-23
///

ctl-opt nomain option(*srcstmt:*nodebugio) ccsid(*char:*jobrun);

/copy qinclude,TESTCASE
/copy iqrsrv.rpgleinc

//------------------------------------------------------------------
// Test texts with non-ASCII characters
// UCS-2 hex literals: independent of the CCSID of the source file and
// of the job (CCSID 273, for example, has no euro sign)
//------------------------------------------------------------------
// Gr<u umlaut><sharp s>e aus B<o umlaut>blingen
dcl-c #TEXT_UMLAUT  u'0047007200FC00DF006500200061007500730020004200F60062006C0069006E00670065006E';
// <euro sign> 100
dcl-c #TEXT_EURO    u'20AC0020003100300030';
// Gr<u umlaut><sharp s>e aus <O umlaut>sterreich - 1 <euro sign><blank>
dcl-c #TEXT_MIXED   u'0047007200FC00DF00650020006100750073002000D6007300740065+
                      0072007200650069006300680020002D00200031002020AC0020';


//==================================================================
// qrMaxVersion5250
//==================================================================

///
// 27 x 67 cells (27x132 screen) holds version 2
///
dcl-proc testMaxVersion27x67 export;
  iEqual(2: qrMaxVersion5250(27: 67): 'version');
end-proc;

///
// 23 x 51 cells (24x80 screen) holds version 1
///
dcl-proc testMaxVersion23x51 export;
  iEqual(1: qrMaxVersion5250(23: 51): 'version');
end-proc;

///
// 22 rows are too few for version 1 (21 rows + 2 border rows)
///
dcl-proc testMaxVersion22x51 export;
  iEqual(0: qrMaxVersion5250(22: 51): 'version');
end-proc;

///
// 54 cells per row are too few for version 2 (55 needed)
///
dcl-proc testMaxVersion27x54 export;
  iEqual(1: qrMaxVersion5250(27: 54): 'version');
end-proc;


//==================================================================
// qrEncode
//==================================================================

///
// Uppercase URL: alphanumeric mode, ECC boosted from M to Q
///
dcl-proc testEncodeAlnumUrl export;
  prCheckEncode('HTTPS://IBM.BIZ/ABC123': 'M': 1: 2: *on:
                #QR_OK: 2: 'Q': 6: 2725445971);
end-proc;

///
// Digits only: numeric mode
///
dcl-proc testEncodeNumeric20 export;
  prCheckEncode('01234567890123456789': 'L': 1: 2: *off:
                #QR_OK: 1: 'L': 3: 3375300831);
end-proc;

///
// Mixed case text: byte mode, ECC boosted from Q to H
///
dcl-proc testEncodeByteMixed export;
  prCheckEncode('Hello, IBM i!': 'Q': 1: 40: *on:
                #QR_OK: 2: 'H': 2: 2327380289);
end-proc;

///
// Umlauts: 2 bytes each in UTF-8
///
dcl-proc testEncodeUtf8Umlaut export;
  prCheckEncode(#TEXT_UMLAUT: 'H': 1: 40: *off:
                #QR_OK: 3: 'H': 3: 2994012583);
end-proc;

///
// Euro sign: 3 bytes in UTF-8
///
dcl-proc testEncodeEuroSign export;
  prCheckEncode(#TEXT_EURO: 'M': 1: 40: *off:
                #QR_OK: 1: 'M': 4: 3483828463);
end-proc;

///
// 500 digits: version 10, two error correction blocks
///
dcl-proc testEncodeNumeric500 export;
  prCheckEncode(prRepeat('0123456789': 50): 'M': 1: 40: *off:
                #QR_OK: 10: 'M': 0: 2346059403);
end-proc;

///
// 405 bytes: version 19, version information, many blocks
///
dcl-proc testEncodeByte405 export;
  prCheckEncode(prRepeat('The quick brown fox jumps over the lazy dog. ': 9):
                'Q': 1: 40: *off:
                #QR_OK: 19: 'Q': 2: 1930957017);
end-proc;

///
// 990 alphanumeric characters incl. all special characters
///
dcl-proc testEncodeAlnum990 export;
  prCheckEncode(prRepeat('QR CODE TEST $%*+-./: 0123456789 ': 30):
                'L': 1: 40: *off:
                #QR_OK: 18: 'L': 5: 2393509820);
end-proc;

///
// 1200 bytes at level H: version 39
///
dcl-proc testEncodeByte1200 export;
  prCheckEncode(prRepeat('abcdefghijklmnopqrstuvwxyz0123': 40):
                'H': 1: 40: *off:
                #QR_OK: 39: 'H': 2: 2765962203);
end-proc;

///
// Empty text: valid symbol without data
///
dcl-proc testEncodeEmpty export;
  prCheckEncode('': 'M': 1: 40: *off:
                #QR_OK: 1: 'M': 6: 3539927283);
end-proc;

///
// 26 alphanumeric characters don't fit version 1 at level L (max 25)
///
dcl-proc testEncodeTooLong export;
  dcl-ds symbol likeds(qrSymbol_t);
  dcl-ds info   likeds(qrInfo_t);

  iEqual(#QR_ERR_TOO_LONG
        : qrEncode('ABCDEFGHIJKLMNOPQRSTUVWXYZ': 'L': 1: 1: *off
                  : symbol: info)
        : 'return code');
  iEqual(25: info.capacity: 'capacity');
  aEqual('Too long! Max 25 chars': info.message: 'message');
end-proc;

///
// Version forced to 2, ECC boosted from L to H
///
dcl-proc testEncodeForcedV2 export;
  prCheckEncode('HELLO': 'L': 2: 2: *on:
                #QR_OK: 2: 'H': 6: 2253127999);
end-proc;

///
// Invalid ECC level
///
dcl-proc testEncodeInvalidEcc export;
  dcl-ds symbol likeds(qrSymbol_t);
  dcl-ds info   likeds(qrInfo_t);

  iEqual(#QR_ERR_PARM
        : qrEncode('HELLO': 'X': 1: 40: *off: symbol: info)
        : 'return code');
end-proc;

///
// Mode, length and capacity in qrInfo_t
///
dcl-proc testEncodeInfo export;
  dcl-ds symbol likeds(qrSymbol_t);
  dcl-ds info   likeds(qrInfo_t);

  iEqual(#QR_OK
        : qrEncode('HTTPS://IBM.BIZ/ABC123': 'M': 1: 2: *on: symbol: info)
        : 'return code');
  aEqual('Alphanumeric': info.mode: 'mode');
  aEqual('chars': info.unit: 'unit');
  iEqual(22: info.dataLength: 'data length');
  iEqual(38: info.capacity: 'capacity');
  aEqual('M': info.eccRequested: 'requested ECC');
  aEqual('Q': info.ecc: 'used ECC');
end-proc;


//==================================================================
// qrRender5250
//==================================================================

///
// 27x132 screen, smallest version: version 1
///
dcl-proc testRender27x132 export;
  prCheckRender('HTTPS://PUB400.COM': 'M': *on: 0: 27: 67:
                #QR_OK: 2733179277);
end-proc;

///
// 24x80 screen with version 1 (QR area 23 rows)
///
dcl-proc testRender24x80V1 export;
  prCheckRender('HTTPS://PUB400.COM': 'M': *on: 1: 23: 51:
                #QR_OK: 2561081733);
end-proc;

///
// 27x132 screen with version 2
///
dcl-proc testRender27x132V2 export;
  prCheckRender('https://www.pub400.com/': 'M': *on: 2: 27: 67:
                #QR_OK: 2488402473);
end-proc;

///
// Version 2 does not fit a 24x80 screen; area is blanked
///
dcl-proc testRenderV2In24x80 export;
  prCheckRender('Hello': 'M': *off: 2: 23: 51:
                #QR_ERR_AREA: 76873729);
end-proc;

///
// Text too long for version 1; area is blanked
///
dcl-proc testRenderTooLong24x80 export;
  prCheckRender('https://www.pub400.com/': 'M': *on: 0: 23: 51:
                #QR_ERR_TOO_LONG: 76873729);
end-proc;


//==================================================================
// qrRenderPNG
//==================================================================

///
// Version 1, 8 pixels per module, standard border: 232 x 232 pixels
///
dcl-proc testPngV1Scale8 export;
  prCheckPng('HTTPS://PUB400.COM': 8: 4: 140000:
             #QR_OK: 7028: 238372959);
end-proc;

///
// 1 pixel per module, no border: 21 x 21 pixels, padding bits
///
dcl-proc testPngV1Scale1 export;
  prCheckPng('HTTPS://PUB400.COM': 1: 0: 140000:
             #QR_OK: 152: 2698979306);
end-proc;

///
// Version 26 with 1032 x 1032 pixels: 3 deflate blocks
///
dcl-proc testPngV26MultiBlock export;
  prCheckPng(prRepeat(#TEXT_MIXED: 40): 8: 4: 140000:
             #QR_OK: 134238: 2498999528);
end-proc;

///
// Buffer too small: required size is returned
///
dcl-proc testPngBufferTooSmall export;
  prCheckPng('HTTPS://PUB400.COM': 8: 4: 7027:
             #QR_ERR_SIZE: 7028: -1);
end-proc;

///
// Invalid scale
///
dcl-proc testPngInvalidScale export;
  prCheckPng('HTTPS://PUB400.COM': 0: 4: 140000:
             #QR_ERR_PARM: 0: -1);
end-proc;

///
// Symbol not encoded
///
dcl-proc testPngNoSymbol export;
  dcl-ds symbol likeds(qrSymbol_t) inz;
  dcl-s png    char(100) ccsid(*hex);
  dcl-s length int(10);

  iEqual(#QR_ERR_PARM: qrRenderPNG(symbol: 8: 4: png: %size(png): length)
        : 'return code');
  iEqual(0: length: 'length');
end-proc;


//==================================================================
// qrRenderSVG
//==================================================================

///
// Version 1, 8 pixels per module, standard border
///
dcl-proc testSvgV1 export;
  prCheckSvg('HTTPS://PUB400.COM': 8: 4: 1729: 3080837828);
end-proc;

///
// Version 26 with UTF-8 text (umlauts, euro sign)
///
dcl-proc testSvgV26 export;
  prCheckSvg(prRepeat(#TEXT_MIXED: 40): 8: 4:
             53354: 1317175305);
end-proc;

///
// Invalid border: empty result
///
dcl-proc testSvgInvalidBorder export;
  prCheckSvg('HTTPS://PUB400.COM': 8: 51: 0: -1);
end-proc;


//==================================================================
// qrRenderPNG_SQL / qrRenderSVG_SQL (SQL functions)
//==================================================================

///
// PNG of version 1, same bytes as qrRenderPNG
///
dcl-proc testSqlPngV1 export;
  prCheckSqlPng('HTTPS://PUB400.COM': 'L': 8: 4: 0: 7028: 238372959);
end-proc;

///
// Text too long for version 40: NULL
///
dcl-proc testSqlPngTooLong export;
  prCheckSqlPng(prRepeat('abcdefghij': 300): 'L': 8: 4: -1: 0: -1);
end-proc;

///
// Invalid ECC level: NULL
///
dcl-proc testSqlPngInvalidEcc export;
  prCheckSqlPng('HTTPS://PUB400.COM': 'X': 8: 4: -1: 0: -1);
end-proc;

///
// PNG larger than the BLOB (6050 x 6050 pixels): NULL
///
dcl-proc testSqlPngTooLarge export;
  prCheckSqlPng('HTTPS://PUB400.COM': 'L': 50: 50: -1: 0: -1);
end-proc;

///
// SVG of version 1, same text as qrRenderSVG
///
dcl-proc testSqlSvgV1 export;
  prCheckSqlSvg('HTTPS://PUB400.COM': 'L': 8: 4: 0: 1729: 3080837828);
end-proc;

///
// Invalid scale: NULL
///
dcl-proc testSqlSvgInvalidScale export;
  prCheckSqlSvg('HTTPS://PUB400.COM': 'L': 0: 4: -1: 0: -1);
end-proc;


//==================================================================
// Internal procedures
//==================================================================

///
// Encode and compare with the expected values
//
// @param text        Text to encode
// @param ecc         Requested ECC level
// @param minVersion  Smallest version
// @param maxVersion  Largest version
// @param boostEcc    Boost ECC level
// @param expRc       Expected return code
// @param expVersion  Expected version
// @param expEcc      Expected ECC level used
// @param expMask     Expected mask
// @param expChecksum Expected Adler-32 of the modules
///
dcl-proc prCheckEncode;
  dcl-pi *n;
    text        varchar(8000) ccsid(*utf8) const;
    ecc         char(1) const;
    minVersion  int(10) const;
    maxVersion  int(10) const;
    boostEcc    ind const;
    expRc       int(10) const;
    expVersion  int(10) const;
    expEcc      char(1) const;
    expMask     int(10) const;
    expChecksum int(20) const;
  end-pi;

  dcl-ds symbol likeds(qrSymbol_t);
  dcl-ds info   likeds(qrInfo_t);

  iEqual(expRc
        : qrEncode(text: ecc: minVersion: maxVersion: boostEcc: symbol: info)
        : 'return code');
  iEqual(expVersion: symbol.version: 'version');
  aEqual(expEcc: symbol.ecc: 'ECC level');
  iEqual(expMask: symbol.mask: 'mask');
  iEqual(expChecksum
        : prChecksum(%addr(symbol.modules): symbol.size * symbol.size)
        : 'module checksum');
end-proc;


///
// Render and compare with the expected values
//
// @param text        Text to encode
// @param ecc         Requested ECC level
// @param boostEcc    Boost ECC level
// @param version     Version, 0 = smallest that fits
// @param rows        Rows of the area
// @param width       Cells per row
// @param expRc       Expected return code
// @param expChecksum Expected Adler-32 of the screen cells
///
dcl-proc prCheckRender;
  dcl-pi *n;
    text        varchar(8000) ccsid(*utf8) const;
    ecc         char(1) const;
    boostEcc    ind const;
    version     int(10) const;
    rows        int(10) const;
    width       int(10) const;
    expRc       int(10) const;
    expChecksum int(20) const;
  end-pi;

  dcl-ds info likeds(qrInfo_t);
  dcl-s area char(4000);

  iEqual(expRc
        : qrRender5250(text: ecc: boostEcc: version: area: rows: width: info)
        : 'return code');
  iEqual(expChecksum: prChecksum(%addr(area): rows * width)
        : 'screen checksum');
end-proc;


///
// Encode (ECC L, boosted) and render as PNG, compare with the
// expected values
//
// @param text        Text to encode
// @param scale       Pixels per module
// @param border      Border in modules
// @param bufSize     Buffer size passed to qrRenderPNG
// @param expRc       Expected return code
// @param expLength   Expected PNG length
// @param expChecksum Expected Adler-32 of the PNG bytes, -1 = none
///
dcl-proc prCheckPng;
  dcl-pi *n;
    text        varchar(8000) ccsid(*utf8) const;
    scale       int(10) const;
    border      int(10) const;
    bufSize     int(10) const;
    expRc       int(10) const;
    expLength   int(10) const;
    expChecksum int(20) const;
  end-pi;

  dcl-ds symbol likeds(qrSymbol_t);
  dcl-ds info   likeds(qrInfo_t);
  dcl-s png    char(140000) ccsid(*hex);
  dcl-s length int(10);

  iEqual(#QR_OK: qrEncode(text: 'L': 1: 40: *on: symbol: info)
        : 'encode');
  iEqual(expRc: qrRenderPNG(symbol: scale: border: png: bufSize: length)
        : 'return code');
  iEqual(expLength: length: 'length');
  if expChecksum >= 0;
    iEqual(expChecksum: prByteChecksum(%addr(png): length): 'checksum');
  endif;
end-proc;


///
// Encode (ECC L, boosted) and render as SVG, compare with the
// expected values
//
// @param text        Text to encode
// @param scale       Pixels per module
// @param border      Border in modules
// @param expLength   Expected length in bytes (UTF-8)
// @param expChecksum Expected Adler-32 of the UTF-8 bytes, -1 = none
///
dcl-proc prCheckSvg;
  dcl-pi *n;
    text        varchar(8000) ccsid(*utf8) const;
    scale       int(10) const;
    border      int(10) const;
    expLength   int(10) const;
    expChecksum int(20) const;
  end-pi;

  dcl-ds symbol likeds(qrSymbol_t);
  dcl-ds info   likeds(qrInfo_t);
  dcl-s svg varchar(#QR_SVG_MAX) ccsid(1208);

  iEqual(#QR_OK: qrEncode(text: 'L': 1: 40: *on: symbol: info)
        : 'encode');
  svg = qrRenderSVG(symbol: scale: border);
  iEqual(expLength: %len(svg): 'length');
  if expChecksum >= 0;
    iEqual(expChecksum: prByteChecksum(%addr(svg: *data): %len(svg))
          : 'checksum');
  endif;
end-proc;


///
// Call qrRenderPNG_SQL like the SQL function and compare the result
//
// @param text        Text to encode
// @param ecc         ECC level
// @param scale       Pixels per module
// @param border      Border in modules
// @param expInd      Expected null indicator (0 or -1)
// @param expLength   Expected BLOB length
// @param expChecksum Expected Adler-32 of the BLOB, -1 = none
///
dcl-proc prCheckSqlPng;
  dcl-pi *n;
    text        varchar(8000) ccsid(*utf8) const;
    ecc         char(1) const;
    scale       int(10) const;
    border      int(10) const;
    expInd      int(5) const;
    expLength   int(10) const;
    expChecksum int(20) const;
  end-pi;

  dcl-ds png likeds(qrPngBlob_t) static;
  dcl-s pngInd   int(5);
  dcl-s sqlState char(5) inz('00000');

  qrRenderPNG_SQL(text: ecc: scale: border: png: 0: 0: 0: 0:
                  pngInd: sqlState);
  iEqual(expInd: pngInd: 'null indicator');
  iEqual(expLength: png.length: 'length');
  aEqual('00000': sqlState: 'SQLSTATE');
  if expChecksum >= 0;
    iEqual(expChecksum: prByteChecksum(%addr(png.data): png.length)
          : 'checksum');
  endif;
end-proc;


///
// Call qrRenderSVG_SQL like the SQL function and compare the result
//
// @param text        Text to encode
// @param ecc         ECC level
// @param scale       Pixels per module
// @param border      Border in modules
// @param expInd      Expected null indicator (0 or -1)
// @param expLength   Expected CLOB length in bytes
// @param expChecksum Expected Adler-32 of the CLOB, -1 = none
///
dcl-proc prCheckSqlSvg;
  dcl-pi *n;
    text        varchar(8000) ccsid(*utf8) const;
    ecc         char(1) const;
    scale       int(10) const;
    border      int(10) const;
    expInd      int(5) const;
    expLength   int(10) const;
    expChecksum int(20) const;
  end-pi;

  dcl-s svg      varchar(#QR_SVG_MAX: 4) ccsid(1208) static;
  dcl-s svgInd   int(5);
  dcl-s sqlState char(5) inz('00000');

  qrRenderSVG_SQL(text: ecc: scale: border: svg: 0: 0: 0: 0:
                  svgInd: sqlState);
  iEqual(expInd: svgInd: 'null indicator');
  iEqual(expLength: %len(svg): 'length');
  aEqual('00000': sqlState: 'SQLSTATE');
  if expChecksum >= 0;
    iEqual(expChecksum: prByteChecksum(%addr(svg: *data): %len(svg))
          : 'checksum');
  endif;
end-proc;


///
// Adler-32 checksum of bytes (as zlib.adler32)
//
// @param pData  Start of the data
// @param length Number of bytes
// @return Checksum
///
dcl-proc prByteChecksum;
  dcl-pi *n int(20);
    pData  pointer value;
    length int(10) const;
  end-pi;

  dcl-ds byte;
    byteChar  char(1);
    byteValue uns(3) overlay(byteChar);
  end-ds;
  dcl-s data char(1) based(pData);
  dcl-s a    int(20) inz(1);
  dcl-s b    int(20);
  dcl-s i    int(10);

  for i = 1 to length;
    byteChar = data;
    a = %rem(a + byteValue: 65521);
    b = %rem(b + a: 65521);
    pData += 1;
  endfor;

  return b * 65536 + a;
end-proc;


///
// Adler-32 checksum over modules or screen cells
//
// Values: '1' = 1, '0' = 0 (modules);
//         x'20' = 1, x'23' = 2, blank = 0, other = 3 (screen cells)
//
// @param pData  Pointer to the data
// @param length Number of bytes
// @return Checksum
///
dcl-proc prChecksum;
  dcl-pi *n int(20);
    pData  pointer value;
    length int(10) const;
  end-pi;

  dcl-s data  char(32767) based(pData);
  dcl-s a     int(20) inz(1);
  dcl-s b     int(20);
  dcl-s value int(10);
  dcl-s i     int(10);
  dcl-s byte  char(1);

  for i = 1 to length;
    byte = %subst(data: i: 1);
    select;
      when byte = '1' or byte = x'20';
        value = 1;
      when byte = '0' or byte = ' ';
        value = 0;
      when byte = x'23';
        value = 2;
      other;
        value = 3;
    endsl;
    a = %rem(a + value: 65521);
    b = %rem(b + a: 65521);
  endfor;

  return b * 65536 + a;
end-proc;


///
// Repeat a string
//
// @param text  String to repeat
// @param count Number of repetitions
// @return Repeated string
///
dcl-proc prRepeat;
  dcl-pi *n varchar(8000) ccsid(*utf8);
    text  varchar(1000) ccsid(*utf8) const;
    count int(10) const;
  end-pi;

  dcl-s result varchar(8000) ccsid(*utf8);
  dcl-s i      int(10);

  for i = 1 to count;
    result += text;
  endfor;

  return result;
end-proc;
