**free
///
// IQRSRV - QR code encoder, 5250, PNG and SVG renderer
//
// Encodes text into a QR code symbol (ISO/IEC 18004, model 2,
// versions 1-40, numeric, alphanumeric and byte mode) and renders it
// into 5250 display file fields.
//
// 5250 rendering:
//   One module is 2 screen cells (cells are about twice as high as
//   wide). Light modules are blanks with attribute white + reverse
//   image (x'23'), dark modules are blanks with normal attribute
//   (x'20'). Every attribute byte occupies a screen cell; it is always
//   placed into a dark cell, so every module is displayed exactly.
//   The render area is a contiguous buffer of rows x width bytes:
//   a data structure over consecutive row fields or one CNTFLD field.
//
// PNG: 1 bit grayscale, not compressed (zlib with deflate stored
//   blocks), so no compression library is needed.
// SVG: one white rectangle and one black path (UTF-8 text).
// SQL: the functions iqrRenderPNG and iqrRenderSVG (QSQLSRC) call
//   qrRenderPNG_SQL and qrRenderSVG_SQL. THREAD(*SERIALIZE) protects
//   the global work storage if SQL runs them in several threads.
//
// Text is passed in UTF-8. The compiler converts the text of RPG callers
// from its CCSID, so Unicode fields keep characters that do not exist in
// the job CCSID (for example the euro sign in CCSID 273).
//
// The encoding steps (segment encoding, Reed-Solomon, module placement,
// mask penalty) follow the structure of Project Nayuki's QR Code
// generator library (MIT License, Copyright (c) Project Nayuki), so
// results can be verified against it (see IQRUNIT).
//
// Build: CALL IQRBUILD PARM(<library>) from the project directory,
//        see QCLSRC/iqrbuild.clle and README.md
//
// @version 1.2
// @date    2026-12-23
///

ctl-opt nomain option(*srcstmt:*nodebugio) ccsid(*char:*jobrun)
        thread(*serialize);

/copy iqrsrv.rpgleinc

//------------------------------------------------------------------
// Constants
//------------------------------------------------------------------
dcl-c #MAX_MODULES     31329;    // 177 x 177
dcl-c #MAX_CODEWORDS   3706;     // version 40
dcl-c #MAX_BLOCKBYTES  3787;     // codewords + one pad byte per block
dcl-c #MAX_WIDTH       999;      // max cells per screen row

dcl-c #MODE_NONE       0;
dcl-c #MODE_NUMERIC    1;
dcl-c #MODE_ALNUM      2;
dcl-c #MODE_BYTE       4;

dcl-c #ATTR_DARK       x'20';    // normal
dcl-c #ATTR_LIGHT      x'23';    // white, reverse image

// PNG (chunk names and signature are ASCII bytes)
dcl-c #PNG_SIGNATURE   x'89504E470D0A1A0A';
dcl-c #PNG_IHDR        x'49484452';
dcl-c #PNG_IDAT        x'49444154';
dcl-c #PNG_IEND        x'49454E44';
dcl-c #PNG_GRAY_1BIT   x'0100000000';  // depth 1, gray, no interlace
dcl-c #ZLIB_HEADER     x'7801';        // deflate, 32K window, no dict
dcl-c #MAX_PNG_ROW     1733;      // filter byte + (277 * 50 + 7) / 8
dcl-c #MAX_STORED      65535;     // max bytes of a stored block
dcl-c #ADLER_MOD       65521;
dcl-c #CRC_POLY        3988292384;   // x'EDB88320', reversed
dcl-c #CRC_ALL_ONES    4294967295;   // x'FFFFFFFF'

// Mask penalty weights
dcl-c #PENALTY_N1      3;
dcl-c #PENALTY_N2      3;
dcl-c #PENALTY_N3      40;
dcl-c #PENALTY_N4      10;

//------------------------------------------------------------------
// Global work storage
//------------------------------------------------------------------
dcl-s gInit        ind inz(*off);
dcl-s gPow2        int(10) dim(31);      // gPow2(n + 1) = 2 ** n
dcl-s gExp         int(10) dim(256);     // gExp(i + 1) = alpha ** i
dcl-s gLog         int(10) dim(256);     // gLog(v + 1) = log(v)
dcl-s gEccPerBlock int(10) dim(160);     // (level - 1) * 40 + version
dcl-s gNumBlocks   int(10) dim(160);

dcl-s gSize        int(10);              // modules per side
dcl-ds gMatrix;
  gModules  char(#MAX_MODULES);
  gModule   char(1) dim(#MAX_MODULES) overlay(gModules);
end-ds;
dcl-ds gFunctionMap;
  gFunctions char(#MAX_MODULES);
  gFunction  char(1) dim(#MAX_MODULES) overlay(gFunctions);
end-ds;

dcl-s gData        int(10) dim(#MAX_CODEWORDS);   // data codewords
dcl-s gBitLen      int(10);                        // bits used in gData
dcl-s gCodewords   int(10) dim(#MAX_CODEWORDS);   // data + ECC, interleaved

dcl-s gCrcInit     ind inz(*off);
dcl-s gCrcTable    uns(10) dim(256);              // CRC-32 per byte value


//==================================================================
// Exported procedures
//==================================================================

///
// Encode text into a QR code symbol
//
// @param text       Text to encode (UTF-8, converted by the compiler)
// @param ecc        Error correction level L, M, Q or H
// @param minVersion Smallest version to use (1-40)
// @param maxVersion Largest version to use (1-40)
// @param boostEcc   *on = raise the ECC level if the data still fits
// @param symbol     Returned symbol
// @param info       Returned information
// @return #QR_OK, #QR_ERR_TOO_LONG or #QR_ERR_PARM
///
dcl-proc qrEncode export;
  dcl-pi *n int(10);
    text       varchar(24000) ccsid(*utf8) const;
    ecc        char(1) const;
    minVersion int(10) const;
    maxVersion int(10) const;
    boostEcc   ind const;
    symbol     likeds(qrSymbol_t);
    info       likeds(qrInfo_t);
  end-pi;

  dcl-s utf8      varchar(24000) ccsid(*utf8);
  dcl-s pBytes    pointer;
  dcl-s bytes     uns(3) dim(24000) based(pBytes);
  dcl-s length    int(10);
  dcl-s mode      int(10);
  dcl-s level     int(10);
  dcl-s newLevel  int(10);
  dcl-s version   int(10);
  dcl-s usedBits  int(10);
  dcl-s capBits   int(10);
  dcl-s i         int(10);
  dcl-s k         int(10);
  dcl-s chunk     int(10);
  dcl-s value     int(10);
  dcl-s count     int(10);

  prInit();
  clear symbol;
  clear info;
  info.eccRequested = ecc;

  level = prEccIndex(ecc);
  if level = 0 or minVersion < 1 or maxVersion > 40
     or minVersion > maxVersion;
    info.message = 'Invalid parameter';
    return #QR_ERR_PARM;
  endif;

  // Analyze the data
  utf8 = text;
  length = %len(utf8);
  pBytes = %addr(utf8: *data);
  mode = prDetectMode(pBytes: length);

  info.mode = prModeName(mode);
  info.unit = prUnitName(mode);
  info.dataLength = length;
  info.maxVersion = maxVersion;
  info.capacity = prCapacity(mode: maxVersion: level);

  // Find the smallest version that holds the data
  for i = minVersion to maxVersion;
    usedBits = prSegmentBits(mode: length: i);
    if usedBits >= 0 and usedBits <= prNumDataCodewords(i: level) * 8;
      version = i;
      leave;
    endif;
  endfor;

  if version = 0;
    info.message = 'Too long! Max ' + %char(info.capacity) + ' ' + info.unit;
    return #QR_ERR_TOO_LONG;
  endif;

  // Use a higher ECC level if the data still fits
  if boostEcc;
    for newLevel = level + 1 to 4;
      if usedBits <= prNumDataCodewords(version: newLevel) * 8;
        level = newLevel;
      endif;
    endfor;
  endif;

  // Build the data bit stream: mode, count, data, terminator, padding
  capBits = prNumDataCodewords(version: level) * 8;
  clear gData;
  gBitLen = 0;

  if mode <> #MODE_NONE;
    prAppendBits(mode: 4);
    prAppendBits(length: prCharCountBits(mode: version));

    select;
      when mode = #MODE_NUMERIC;
        i = 1;
        dow i <= length;
          chunk = %min(3: length - i + 1);
          value = 0;
          for k = 0 to chunk - 1;
            value = value * 10 + bytes(i + k) - 48;
          endfor;
          prAppendBits(value: chunk * 3 + 1);
          i += chunk;
        enddo;

      when mode = #MODE_ALNUM;
        i = 1;
        dow i <= length;
          if i < length;
            value = prAlnumValue(bytes(i)) * 45 + prAlnumValue(bytes(i + 1));
            prAppendBits(value: 11);
            i += 2;
          else;
            prAppendBits(prAlnumValue(bytes(i)): 6);
            i += 1;
          endif;
        enddo;

      other;
        for i = 1 to length;
          prAppendBits(bytes(i): 8);
        endfor;
    endsl;
  endif;

  prAppendBits(0: %min(4: capBits - gBitLen));
  prAppendBits(0: %rem(8 - %rem(gBitLen: 8): 8));
  value = 236;
  dow gBitLen < capBits;
    prAppendBits(value: 8);
    if value = 236;
      value = 17;
    else;
      value = 236;
    endif;
  enddo;

  // Error correction, matrix, mask
  count = prAddEccAndInterleave(version: level);

  symbol.version = version;
  symbol.size = version * 4 + 17;
  symbol.ecc = %subst('LMQH': level: 1);
  symbol.mask = prBuildMatrix(version: level: count);
  symbol.modules = %subst(gModules: 1: symbol.size * symbol.size);

  info.version = symbol.version;
  info.size = symbol.size;
  info.ecc = symbol.ecc;
  info.mask = symbol.mask;

  return #QR_OK;
end-proc;


///
// Check if a module of a symbol is dark
//
// @param symbol Symbol returned by qrEncode
// @param x      Column 0 to size-1
// @param y      Row 0 to size-1
// @return *on = dark, *off = light or outside the symbol
///
dcl-proc qrIsDark export;
  dcl-pi *n ind;
    symbol likeds(qrSymbol_t) const;
    x      int(10) const;
    y      int(10) const;
  end-pi;

  if x < 0 or y < 0 or x >= symbol.size or y >= symbol.size;
    return *off;
  endif;

  return %subst(symbol.modules: y * symbol.size + x + 1: 1) = '1';
end-proc;


///
// Largest QR version that fits into a 5250 screen area
//
// @param rows  Number of screen rows of the area
// @param width Number of cells per row of the area
// @return Version 1-40, 0 if not even version 1 fits
///
dcl-proc qrMaxVersion5250 export;
  dcl-pi *n int(10);
    rows  int(10) const;
    width int(10) const;
  end-pi;

  dcl-s version int(10);
  dcl-s size    int(10);

  for version = 40 downto 1;
    size = version * 4 + 17;
    if size + 2 <= rows and (size + 2) * 2 + 1 <= width;
      return version;
    endif;
  endfor;

  return 0;
end-proc;


///
// Encode text and render it into a 5250 screen area
//
// @param text     Text to encode (UTF-8, converted by the compiler)
// @param ecc      Error correction level L, M, Q or H
// @param boostEcc *on = raise the ECC level if the data still fits
// @param version  QR version to use, 0 = smallest that fits
// @param area     Screen area to fill
// @param rows     Number of rows of the area
// @param width    Number of cells per row (max 999)
// @param info     Returned information
// @return #QR_OK, #QR_ERR_TOO_LONG, #QR_ERR_AREA or #QR_ERR_PARM
///
dcl-proc qrRender5250 export;
  dcl-pi *n int(10);
    text     varchar(24000) ccsid(*utf8) const;
    ecc      char(1) const;
    boostEcc ind const;
    version  int(10) const;
    area     char(32767) options(*varsize);
    rows     int(10) const;
    width    int(10) const;
    info     likeds(qrInfo_t);
  end-pi;

  dcl-ds symbol likeds(qrSymbol_t);
  dcl-s maxVersion int(10);
  dcl-s rc         int(10);

  clear info;
  info.eccRequested = ecc;

  if rows < 1 or width < 1 or width > #MAX_WIDTH;
    info.message = 'Invalid screen area';
    return #QR_ERR_PARM;
  endif;

  %subst(area: 1: rows * width) = *blanks;

  if version < 0 or version > 40;
    info.message = 'Invalid version';
    return #QR_ERR_PARM;
  endif;

  maxVersion = qrMaxVersion5250(rows: width);
  if maxVersion = 0;
    info.message = 'Screen area too small';
    return #QR_ERR_AREA;
  endif;

  if version > maxVersion;
    info.maxVersion = maxVersion;
    info.message = 'Version ' + %char(version) + ' does not fit';
    return #QR_ERR_AREA;
  endif;

  if version = 0;
    rc = qrEncode(text: ecc: 1: maxVersion: boostEcc: symbol: info);
  else;
    rc = qrEncode(text: ecc: version: version: boostEcc: symbol: info);
  endif;

  if rc <> #QR_OK;
    return rc;
  endif;

  return qrRenderSymbol5250(symbol: area: rows: width);
end-proc;


///
// Render an encoded symbol into a 5250 screen area
//
// @param symbol Symbol returned by qrEncode
// @param area   Screen area to fill (rows x width bytes)
// @param rows   Number of rows of the area
// @param width  Number of cells per row (max 999)
// @return #QR_OK or #QR_ERR_AREA
///
dcl-proc qrRenderSymbol5250 export;
  dcl-pi *n int(10);
    symbol likeds(qrSymbol_t) const;
    area   char(32767) options(*varsize);
    rows   int(10) const;
    width  int(10) const;
  end-pi;

  dcl-s pRow pointer;
  dcl-s top  int(10);
  dcl-s row  int(10);

  if rows < 1 or width < 1 or width > #MAX_WIDTH;
    return #QR_ERR_AREA;
  endif;

  if symbol.size = 0 or rows < symbol.size + 2
     or width < (symbol.size + 2) * 2 + 1;
    %subst(area: 1: rows * width) = *blanks;
    return #QR_ERR_AREA;
  endif;

  top = %div(rows - symbol.size: 2);
  pRow = %addr(area);

  for row = 0 to rows - 1;
    prRenderRow(symbol: pRow: width: row - top);
    pRow += width;
  endfor;

  return #QR_OK;
end-proc;


///
// Render an encoded symbol as a PNG image
//
// Layout: signature, IHDR, one IDAT chunk with a zlib stream of
// stored deflate blocks (whole image rows per block), IEND.
// Every image row starts with filter byte 0; a set bit is white.
//
// @param symbol    Symbol returned by qrEncode
// @param scale     Pixels per module (1-50)
// @param border    Light border in modules (0-50, the standard is 4)
// @param png       Buffer for the PNG data
// @param pngSize   Size of the buffer in bytes
// @param pngLength Returned length of the PNG data; the required size
//                  if the buffer is too small
// @return #QR_OK, #QR_ERR_PARM or #QR_ERR_SIZE
///
dcl-proc qrRenderPNG export;
  dcl-pi *n int(10);
    symbol    likeds(qrSymbol_t) const;
    scale     int(10) const;
    border    int(10) const;
    png       char(16773104) options(*varsize) ccsid(*hex);
    pngSize   int(10) const;
    pngLength int(10);
  end-pi;

  dcl-s line       char(#MAX_PNG_ROW);
  dcl-s target     char(#MAX_PNG_ROW) based(pOut);
  dcl-s pOut       pointer;
  dcl-s pChunk     pointer;
  dcl-s pixels     int(10);
  dcl-s rowBytes   int(10);
  dcl-s rowsPerBlk int(10);
  dcl-s blocks     int(10);
  dcl-s rowsLeft   int(10);
  dcl-s rowsInBlk  int(10);
  dcl-s blockLen   int(10);
  dcl-s y          int(10);
  dcl-s rep        int(10);
  dcl-s adlerA     int(20) inz(1);
  dcl-s adlerB     int(20) inz(0);

  pngLength = 0;

  if symbol.size < 21 or symbol.size > 177
     or scale < 1 or scale > #QR_MAX_SCALE
     or border < 0 or border > #QR_MAX_BORDER;
    return #QR_ERR_PARM;
  endif;

  pixels = (symbol.size + 2 * border) * scale;
  rowBytes = 1 + %div(pixels + 7: 8);
  rowsPerBlk = %div(#MAX_STORED: rowBytes);
  blocks = %div(pixels + rowsPerBlk - 1: rowsPerBlk);

  // signature + IHDR (25) + IDAT header/CRC (12) + zlib + IEND (12)
  pngLength = 8 + 25 + 12
            + 2 + rowBytes * pixels + 5 * blocks + 4
            + 12;
  if pngLength > pngSize;
    return #QR_ERR_SIZE;
  endif;

  pOut = %addr(png);
  pOut = prPutBytes(pOut: #PNG_SIGNATURE);

  // IHDR: width, height, bit depth 1, grayscale
  pOut = prPutUns32(pOut: 13);
  pChunk = pOut;
  pOut = prPutBytes(pOut: #PNG_IHDR);
  pOut = prPutUns32(pOut: pixels);
  pOut = prPutUns32(pOut: pixels);
  pOut = prPutBytes(pOut: #PNG_GRAY_1BIT);
  pOut = prPutUns32(pOut: prCrc32(pChunk: pOut - pChunk));

  // IDAT: zlib header, stored blocks, Adler-32 of the image rows
  pOut = prPutUns32(pOut: 2 + rowBytes * pixels + 5 * blocks + 4);
  pChunk = pOut;
  pOut = prPutBytes(pOut: #PNG_IDAT);
  pOut = prPutBytes(pOut: #ZLIB_HEADER);

  rowsLeft = pixels;
  for y = -border to symbol.size + border - 1;
    prPngLine(symbol: y: scale: border: line);
    for rep = 1 to scale;
      if rowsInBlk = 0;
        rowsInBlk = %min(rowsPerBlk: rowsLeft);
        blockLen = rowsInBlk * rowBytes;
        if rowsInBlk = rowsLeft;
          pOut = prPutBytes(pOut: x'01');      // last block
        else;
          pOut = prPutBytes(pOut: x'00');
        endif;
        pOut = prPutUns16LE(pOut: blockLen);
        pOut = prPutUns16LE(pOut: #MAX_STORED - blockLen);
      endif;
      %subst(target: 1: rowBytes) = %subst(line: 1: rowBytes);
      pOut += rowBytes;
      prAdler32(%addr(line): rowBytes: adlerA: adlerB);
      rowsInBlk -= 1;
      rowsLeft -= 1;
    endfor;
  endfor;

  pOut = prPutUns32(pOut: adlerB * 65536 + adlerA);
  pOut = prPutUns32(pOut: prCrc32(pChunk: pOut - pChunk));

  // IEND
  pOut = prPutUns32(pOut: 0);
  pChunk = pOut;
  pOut = prPutBytes(pOut: #PNG_IEND);
  pOut = prPutUns32(pOut: prCrc32(pChunk: pOut - pChunk));

  return #QR_OK;
end-proc;


///
// Render an encoded symbol as an SVG image
//
// The viewBox uses module units, so every dark run is a path segment
// "M<x> <y>h<length>v1h-<length>z". The text is built in the job
// CCSID (invariant characters only) and converted to UTF-8 on return.
//
// @param symbol Symbol returned by qrEncode
// @param scale  Pixels per module for width and height (1-50)
// @param border Light border in modules (0-50, the standard is 4)
// @return SVG text, empty if a parameter is invalid
///
dcl-proc qrRenderSVG export;
  dcl-pi *n varchar(#QR_SVG_MAX) ccsid(1208);
    symbol likeds(qrSymbol_t) const;
    scale  int(10) const;
    border int(10) const;
  end-pi;

  dcl-s svg    varchar(#QR_SVG_MAX);
  dcl-s n      varchar(4);
  dcl-s pixels varchar(6);
  dcl-s x      int(10);
  dcl-s y      int(10);
  dcl-s start  int(10);
  dcl-s runLen varchar(4);

  if symbol.size < 21 or symbol.size > 177
     or scale < 1 or scale > #QR_MAX_SCALE
     or border < 0 or border > #QR_MAX_BORDER;
    return '';
  endif;

  n = %char(symbol.size + 2 * border);
  pixels = %char((symbol.size + 2 * border) * scale);

  svg = '<svg xmlns="http://www.w3.org/2000/svg" version="1.1"'
      + ' width="' + pixels + '" height="' + pixels + '"'
      + ' viewBox="0 0 ' + n + ' ' + n + '"'
      + ' shape-rendering="crispEdges">'
      + '<rect width="' + n + '" height="' + n + '" fill="white"/>'
      + '<path fill="black" d="';

  for y = 0 to symbol.size - 1;
    x = 0;
    dow x < symbol.size;
      if qrIsDark(symbol: x: y);
        start = x;
        dow qrIsDark(symbol: x: y);
          x += 1;
        enddo;
        runLen = %char(x - start);
        svg += 'M' + %char(start + border) + ' ' + %char(y + border)
             + 'h' + runLen + 'v1h-' + runLen + 'z';
      else;
        x += 1;
      endif;
    enddo;
  endfor;

  svg += '"/></svg>';

  return svg;
end-proc;


///
// SQL function iqrRenderPNG: encode text and render it as PNG
//
// @param text      Text to encode
// @param ecc       Error correction level L, M, Q or H
// @param scale     Pixels per module (1-50)
// @param border    Light border in modules (0-50)
// @param png       Returned BLOB
// @param textInd   Null indicator of text
// @param eccInd    Null indicator of ecc
// @param scaleInd  Null indicator of scale
// @param borderInd Null indicator of border
// @param pngInd    Returned null indicator of the result, -1 = NULL
// @param sqlState  SQLSTATE, not changed
///
dcl-proc qrRenderPNG_SQL export;
  dcl-pi *n;
    text      varchar(16000) ccsid(*utf8) const;
    ecc       char(1) const;
    scale     int(10) const;
    border    int(10) const;
    png       likeds(qrPngBlob_t);
    textInd   int(5) const;
    eccInd    int(5) const;
    scaleInd  int(5) const;
    borderInd int(5) const;
    pngInd    int(5);
    sqlState  char(5);
  end-pi;

  dcl-ds symbol likeds(qrSymbol_t);
  dcl-ds info   likeds(qrInfo_t);
  dcl-s length int(10);

  pngInd = -1;
  png.length = 0;

  if qrEncode(text: ecc: 1: 40: *on: symbol: info) <> #QR_OK;
    return;
  endif;

  if qrRenderPNG(symbol: scale: border: png.data: %size(png.data): length)
     <> #QR_OK;
    return;
  endif;

  png.length = length;
  pngInd = 0;
end-proc;


///
// SQL function iqrRenderSVG: encode text and render it as SVG
//
// @param text      Text to encode
// @param ecc       Error correction level L, M, Q or H
// @param scale     Pixels per module (1-50)
// @param border    Light border in modules (0-50)
// @param svg       Returned CLOB (4 byte length + data)
// @param textInd   Null indicator of text
// @param eccInd    Null indicator of ecc
// @param scaleInd  Null indicator of scale
// @param borderInd Null indicator of border
// @param svgInd    Returned null indicator of the result, -1 = NULL
// @param sqlState  SQLSTATE, not changed
///
dcl-proc qrRenderSVG_SQL export;
  dcl-pi *n;
    text      varchar(16000) ccsid(*utf8) const;
    ecc       char(1) const;
    scale     int(10) const;
    border    int(10) const;
    svg       varchar(#QR_SVG_MAX: 4) ccsid(1208);
    textInd   int(5) const;
    eccInd    int(5) const;
    scaleInd  int(5) const;
    borderInd int(5) const;
    svgInd    int(5);
    sqlState  char(5);
  end-pi;

  dcl-ds symbol likeds(qrSymbol_t);
  dcl-ds info   likeds(qrInfo_t);

  svgInd = -1;
  svg = '';

  if qrEncode(text: ecc: 1: 40: *on: symbol: info) <> #QR_OK;
    return;
  endif;

  svg = qrRenderSVG(symbol: scale: border);
  if %len(svg) > 0;
    svgInd = 0;
  endif;
end-proc;


//==================================================================
// Internal procedures: 5250 rendering
//==================================================================

///
// Render one screen row of a symbol
//
// Cell 1 is the attribute that starts the light quiet zone. A dark
// run starts with x'20' in its first cell; a light run is started by
// x'23' in the last cell of the preceding dark run.
//
// @param symbol Symbol to render
// @param pRow   Pointer to the row buffer
// @param width  Cells in the row
// @param symRow Symbol row to render, outside 0..size-1 = quiet zone
///
dcl-proc prRenderRow;
  dcl-pi *n;
    symbol likeds(qrSymbol_t) const;
    pRow   pointer value;
    width  int(10) const;
    symRow int(10) const;
  end-pi;

  dcl-s row   char(#MAX_WIDTH) based(pRow);
  dcl-s dark  ind dim(1000);
  dcl-s start int(10);
  dcl-s x     int(10);
  dcl-s cell  int(10);

  %subst(row: 1: width) = *blanks;
  %subst(row: 1: 1) = #ATTR_LIGHT;

  if symRow >= 0 and symRow < symbol.size;
    start = 2 + %div(width - 1 - symbol.size * 2: 2);
    for x = 0 to symbol.size - 1;
      if %subst(symbol.modules: symRow * symbol.size + x + 1: 1) = '1';
        dark(start + x * 2) = *on;
        dark(start + x * 2 + 1) = *on;
      endif;
    endfor;
  endif;

  for cell = 2 to width;
    if dark(cell) and not dark(cell - 1);
      %subst(row: cell: 1) = #ATTR_DARK;
    elseif not dark(cell) and dark(cell - 1);
      %subst(row: cell - 1: 1) = #ATTR_LIGHT;
    endif;
  endfor;
end-proc;


//==================================================================
// Internal procedures: PNG
//==================================================================

///
// Build one image row of the PNG for a module row
//
// Byte 1 is filter type 0 (none), then 1 bit per pixel, a set bit is
// white. Unused bits of the last byte are 0.
//
// @param symbol Symbol to render
// @param y      Module row, outside 0..size-1 = border
// @param scale  Pixels per module
// @param border Border in modules
// @param line   Returned image row
///
dcl-proc prPngLine;
  dcl-pi *n;
    symbol likeds(qrSymbol_t) const;
    y      int(10) const;
    scale  int(10) const;
    border int(10) const;
    line   char(#MAX_PNG_ROW);
  end-pi;

  dcl-ds byte;
    byteChar  char(1);
    byteValue uns(3) overlay(byteChar);
  end-ds;
  dcl-s pos   int(10) inz(1);
  dcl-s bits  int(10);
  dcl-s value int(10);
  dcl-s light ind;
  dcl-s x     int(10);
  dcl-s k     int(10);

  %subst(line: 1: 1) = x'00';

  for x = -border to symbol.size + border - 1;
    light = not qrIsDark(symbol: x: y);
    for k = 1 to scale;
      value *= 2;
      if light;
        value += 1;
      endif;
      bits += 1;
      if bits = 8;
        pos += 1;
        byteValue = value;
        %subst(line: pos: 1) = byteChar;
        value = 0;
        bits = 0;
      endif;
    endfor;
  endfor;

  if bits > 0;
    for k = bits + 1 to 8;
      value *= 2;
    endfor;
    pos += 1;
    byteValue = value;
    %subst(line: pos: 1) = byteChar;
  endif;
end-proc;


///
// Copy bytes to an output position
//
// @param pOut Output position
// @param data Bytes to copy
// @return Position after the copied bytes
///
dcl-proc prPutBytes;
  dcl-pi *n pointer;
    pOut pointer value;
    data varchar(16) const;
  end-pi;

  dcl-s target char(16) based(pOut);

  %subst(target: 1: %len(data)) = data;
  return pOut + %len(data);
end-proc;


///
// Write a 32 bit unsigned integer, big endian
//
// @param pOut  Output position
// @param value Value to write
// @return Position after the 4 bytes
///
dcl-proc prPutUns32;
  dcl-pi *n pointer;
    pOut  pointer value;
    value uns(10) value;
  end-pi;

  dcl-ds number;
    numValue uns(10);
    numChar  char(4) overlay(numValue);
  end-ds;
  dcl-s target char(4) based(pOut);

  numValue = value;            // IBM i stores integers big endian
  target = numChar;
  return pOut + 4;
end-proc;


///
// Write a 16 bit unsigned integer, little endian (deflate)
//
// @param pOut  Output position
// @param value Value 0-65535
// @return Position after the 2 bytes
///
dcl-proc prPutUns16LE;
  dcl-pi *n pointer;
    pOut  pointer value;
    value uns(5) value;
  end-pi;

  dcl-ds number;
    numValue uns(5);
    numHigh  char(1) overlay(numValue);
    numLow   char(1) overlay(numValue: 2);
  end-ds;
  dcl-s target char(2) based(pOut);

  numValue = value;
  target = numLow + numHigh;
  return pOut + 2;
end-proc;


///
// Compute the CRC-32 of a PNG chunk (ISO 3309, as zlib crc32)
//
// @param pData  Start of the chunk type
// @param length Bytes of chunk type and data
// @return CRC-32
///
dcl-proc prCrc32;
  dcl-pi *n uns(10);
    pData  pointer value;
    length int(10) value;
  end-pi;

  dcl-ds byte;
    byteChar  char(1);
    byteValue uns(3) overlay(byteChar);
  end-ds;
  dcl-s data char(1) based(pData);
  dcl-s poly uns(10) inz(#CRC_POLY);
  dcl-s ones uns(10) inz(#CRC_ALL_ONES);
  dcl-s crc  uns(10) inz(#CRC_ALL_ONES);
  dcl-s c    uns(10);
  dcl-s n    int(10);
  dcl-s k    int(10);
  dcl-s i    int(10);

  if not gCrcInit;
    for n = 0 to 255;
      c = n;
      for k = 1 to 8;
        if %bitand(c: 1) = 1;
          c = %bitxor(poly: %div(c: 2));
        else;
          c = %div(c: 2);
        endif;
      endfor;
      gCrcTable(n + 1) = c;
    endfor;
    gCrcInit = *on;
  endif;

  for i = 1 to length;
    byteChar = data;
    crc = %bitxor(gCrcTable(%bitand(%bitxor(crc: byteValue): 255) + 1)
                 : %div(crc: 256));
    pData += 1;
  endfor;

  return %bitxor(crc: ones);
end-proc;


///
// Add bytes to an Adler-32 checksum (zlib)
//
// @param pData  Start of the bytes
// @param length Number of bytes (max 65535)
// @param a      Running sum A, start with 1
// @param b      Running sum B, start with 0
///
dcl-proc prAdler32;
  dcl-pi *n;
    pData  pointer value;
    length int(10) const;
    a      int(20);
    b      int(20);
  end-pi;

  dcl-ds byte;
    byteChar  char(1);
    byteValue uns(3) overlay(byteChar);
  end-ds;
  dcl-s data char(1) based(pData);
  dcl-s i    int(10);

  for i = 1 to length;
    byteChar = data;
    a += byteValue;
    b += a;
    pData += 1;
  endfor;

  a = %rem(a: #ADLER_MOD);
  b = %rem(b: #ADLER_MOD);
end-proc;


//==================================================================
// Internal procedures: tables and helpers
//==================================================================

///
// Initialize power, GF(256) and ECC tables (once per activation)
///
dcl-proc prInit;
  dcl-s eccTable   varchar(480);
  dcl-s blockTable varchar(480);
  dcl-s i          int(10);
  dcl-s x          int(10);

  if gInit;
    return;
  endif;

  gPow2(1) = 1;
  for i = 2 to 31;
    gPow2(i) = gPow2(i - 1) * 2;
  endfor;

  // GF(256) with polynomial x^8 + x^4 + x^3 + x^2 + 1 (0x11D)
  x = 1;
  for i = 0 to 254;
    gExp(i + 1) = x;
    gLog(x + 1) = i;
    x *= 2;
    if x >= 256;
      x = %bitxor(x: 285);
    endif;
  endfor;

  // ECC codewords per block, versions 1-40, levels L, M, Q, H
  eccTable =
      '07 10 15 20 26 18 20 24 30 18 20 24 26 30 22 24 28 30 28 28 '
    + '28 28 30 30 26 28 30 30 30 30 30 30 30 30 30 30 30 30 30 30 '
    + '10 16 26 18 24 16 18 22 22 26 30 22 22 24 24 28 28 26 26 26 '
    + '26 28 28 28 28 28 28 28 28 28 28 28 28 28 28 28 28 28 28 28 '
    + '13 22 18 26 18 24 18 22 20 24 28 26 24 20 30 24 28 28 26 30 '
    + '28 30 30 30 30 28 30 30 30 30 30 30 30 30 30 30 30 30 30 30 '
    + '17 28 22 16 22 28 26 26 24 28 24 28 22 24 24 30 28 28 26 28 '
    + '30 24 30 30 30 30 30 30 30 30 30 30 30 30 30 30 30 30 30 30 ';

  // Number of error correction blocks, versions 1-40, levels L, M, Q, H
  blockTable =
      '01 01 01 01 01 02 02 02 02 04 04 04 04 04 06 06 06 06 07 08 '
    + '08 09 09 10 12 12 12 13 14 15 16 17 18 19 19 20 21 22 24 25 '
    + '01 01 01 02 02 04 04 04 05 05 05 08 09 09 10 10 11 13 14 16 '
    + '17 17 18 20 21 23 25 26 28 29 31 33 35 37 38 40 43 45 47 49 '
    + '01 01 02 02 04 04 06 06 08 08 08 10 12 16 12 17 16 18 21 20 '
    + '23 23 25 27 29 34 34 35 38 40 43 45 48 51 53 56 59 62 65 68 '
    + '01 01 02 04 04 04 05 06 08 08 11 11 16 16 18 16 19 21 25 25 '
    + '25 34 30 32 35 37 40 42 45 48 51 54 57 60 63 66 70 74 77 81 ';

  for i = 1 to 160;
    gEccPerBlock(i) = %int(%subst(eccTable: (i - 1) * 3 + 1: 2));
    gNumBlocks(i) = %int(%subst(blockTable: (i - 1) * 3 + 1: 2));
  endfor;

  gInit = *on;
end-proc;


///
// Test a bit of an integer
//
// @param value Integer value (>= 0)
// @param bitNo Bit number, 0 = least significant
// @return *on if the bit is set
///
dcl-proc prBit;
  dcl-pi *n ind;
    value int(10) const;
    bitNo int(10) const;
  end-pi;

  return %rem(%div(value: gPow2(bitNo + 1)): 2) = 1;
end-proc;


///
// Multiply two elements of GF(256)
//
// @param a Factor 0-255
// @param b Factor 0-255
// @return Product 0-255
///
dcl-proc prGfMul;
  dcl-pi *n int(10);
    a int(10) const;
    b int(10) const;
  end-pi;

  if a = 0 or b = 0;
    return 0;
  endif;

  return gExp(%rem(gLog(a + 1) + gLog(b + 1): 255) + 1);
end-proc;


///
// Convert an ECC level letter into a table index
//
// @param ecc Level L, M, Q or H (upper or lower case)
// @return 1 = L, 2 = M, 3 = Q, 4 = H, 0 = invalid
///
dcl-proc prEccIndex;
  dcl-pi *n int(10);
    ecc char(1) const;
  end-pi;

  if ecc = *blank;
    return 0;
  endif;

  return %scan(%xlate('lmqh': 'LMQH': ecc): 'LMQH');
end-proc;


///
// Index into the ECC tables
//
// @param version Version 1-40
// @param level   ECC level index 1-4
// @return Index 1-160
///
dcl-proc prTableIndex;
  dcl-pi *n int(10);
    version int(10) const;
    level   int(10) const;
  end-pi;

  return (level - 1) * 40 + version;
end-proc;


///
// Number of modules available for data and ECC codewords
//
// @param version Version 1-40
// @return Number of modules (bits)
///
dcl-proc prNumRawDataModules;
  dcl-pi *n int(10);
    version int(10) const;
  end-pi;

  dcl-s result   int(10);
  dcl-s numAlign int(10);

  result = (16 * version + 128) * version + 64;
  if version >= 2;
    numAlign = %div(version: 7) + 2;
    result -= (25 * numAlign - 10) * numAlign - 55;
    if version >= 7;
      result -= 36;
    endif;
  endif;

  return result;
end-proc;


///
// Number of data codewords of a version and ECC level
//
// @param version Version 1-40
// @param level   ECC level index 1-4
// @return Number of 8-bit data codewords
///
dcl-proc prNumDataCodewords;
  dcl-pi *n int(10);
    version int(10) const;
    level   int(10) const;
  end-pi;

  dcl-s idx int(10);

  idx = prTableIndex(version: level);
  return %div(prNumRawDataModules(version): 8)
       - gEccPerBlock(idx) * gNumBlocks(idx);
end-proc;


///
// Width of the character count field
//
// @param mode    Mode #MODE_NUMERIC, #MODE_ALNUM or #MODE_BYTE
// @param version Version 1-40
// @return Number of bits
///
dcl-proc prCharCountBits;
  dcl-pi *n int(10);
    mode    int(10) const;
    version int(10) const;
  end-pi;

  dcl-s group int(10);

  select;
    when version <= 9;
      group = 1;
    when version <= 26;
      group = 2;
    other;
      group = 3;
  endsl;

  select;
    when mode = #MODE_NUMERIC;
      return %int(%subst('101214': group * 2 - 1: 2));
    when mode = #MODE_ALNUM;
      return %int(%subst('091113': group * 2 - 1: 2));
    when mode = #MODE_BYTE;
      return %int(%subst('081616': group * 2 - 1: 2));
  endsl;

  return 0;
end-proc;


///
// Number of bits of a segment (header + data)
//
// @param mode    Mode of the segment
// @param length  Length in units of the mode
// @param version Version 1-40
// @return Number of bits, -1 if the length exceeds the count field
///
dcl-proc prSegmentBits;
  dcl-pi *n int(10);
    mode    int(10) const;
    length  int(10) const;
    version int(10) const;
  end-pi;

  dcl-s ccBits   int(10);
  dcl-s dataBits int(10);

  if mode = #MODE_NONE;
    return 0;
  endif;

  ccBits = prCharCountBits(mode: version);
  if length >= gPow2(ccBits + 1);
    return -1;
  endif;

  select;
    when mode = #MODE_NUMERIC;
      dataBits = %div(length: 3) * 10;
      select;
        when %rem(length: 3) = 1;
          dataBits += 4;
        when %rem(length: 3) = 2;
          dataBits += 7;
      endsl;
    when mode = #MODE_ALNUM;
      dataBits = %div(length: 2) * 11 + %rem(length: 2) * 6;
    other;
      dataBits = length * 8;
  endsl;

  return 4 + ccBits + dataBits;
end-proc;


///
// Maximum data length of a mode at a version and ECC level
//
// @param mode    Mode (#MODE_NONE counts as byte mode)
// @param version Version 1-40
// @param level   ECC level index 1-4
// @return Max length in units of the mode
///
dcl-proc prCapacity;
  dcl-pi *n int(10);
    mode    int(10) const;
    version int(10) const;
    level   int(10) const;
  end-pi;

  dcl-s useMode  int(10);
  dcl-s bits     int(10);
  dcl-s capacity int(10);

  useMode = mode;
  if useMode = #MODE_NONE;
    useMode = #MODE_BYTE;
  endif;

  bits = prNumDataCodewords(version: level) * 8 - 4
       - prCharCountBits(useMode: version);

  select;
    when useMode = #MODE_NUMERIC;
      capacity = %div(bits: 10) * 3;
      select;
        when %rem(bits: 10) >= 7;
          capacity += 2;
        when %rem(bits: 10) >= 4;
          capacity += 1;
      endsl;
    when useMode = #MODE_ALNUM;
      capacity = %div(bits: 11) * 2;
      if %rem(bits: 11) >= 6;
        capacity += 1;
      endif;
    other;
      capacity = %div(bits: 8);
  endsl;

  return capacity;
end-proc;


///
// Value of a character in alphanumeric mode
//
// @param byte UTF-8 / ASCII byte value
// @return Value 0-44, -1 if not in the alphanumeric set
///
dcl-proc prAlnumValue;
  dcl-pi *n int(10);
    byte int(10) const;
  end-pi;

  select;
    when byte >= 48 and byte <= 57;     // 0-9
      return byte - 48;
    when byte >= 65 and byte <= 90;     // A-Z
      return byte - 55;
    when byte = 32;                     // space
      return 36;
    when byte = 36;                     // $
      return 37;
    when byte = 37;                     // %
      return 38;
    when byte = 42;                     // *
      return 39;
    when byte = 43;                     // +
      return 40;
    when byte = 45;                     // -
      return 41;
    when byte = 46;                     // .
      return 42;
    when byte = 47;                     // /
      return 43;
    when byte = 58;                     // :
      return 44;
  endsl;

  return -1;
end-proc;


///
// Choose the most compact mode for the data
//
// @param pBytes Pointer to the UTF-8 data
// @param length Number of bytes
// @return #MODE_NONE, #MODE_NUMERIC, #MODE_ALNUM or #MODE_BYTE
///
dcl-proc prDetectMode;
  dcl-pi *n int(10);
    pBytes pointer value;
    length int(10) const;
  end-pi;

  dcl-s bytes   uns(3) dim(24000) based(pBytes);
  dcl-s numeric ind inz(*on);
  dcl-s i       int(10);

  if length = 0;
    return #MODE_NONE;
  endif;

  for i = 1 to length;
    if prAlnumValue(bytes(i)) < 0;
      return #MODE_BYTE;
    endif;
    if bytes(i) < 48 or bytes(i) > 57;
      numeric = *off;
    endif;
  endfor;

  if numeric;
    return #MODE_NUMERIC;
  endif;

  return #MODE_ALNUM;
end-proc;


///
// Display name of a mode
//
// @param mode Mode
// @return Name
///
dcl-proc prModeName;
  dcl-pi *n varchar(12);
    mode int(10) const;
  end-pi;

  select;
    when mode = #MODE_NUMERIC;
      return 'Numeric';
    when mode = #MODE_ALNUM;
      return 'Alphanumeric';
    when mode = #MODE_BYTE;
      return 'Byte';
  endsl;

  return 'None';
end-proc;


///
// Unit name of a mode
//
// @param mode Mode
// @return digits, chars or bytes
///
dcl-proc prUnitName;
  dcl-pi *n varchar(6);
    mode int(10) const;
  end-pi;

  select;
    when mode = #MODE_NUMERIC;
      return 'digits';
    when mode = #MODE_ALNUM;
      return 'chars';
  endsl;

  return 'bytes';
end-proc;


///
// Append bits to the data bit stream gData
//
// @param value Value to append (>= 0)
// @param count Number of bits, most significant first
///
dcl-proc prAppendBits;
  dcl-pi *n;
    value int(10) const;
    count int(10) const;
  end-pi;

  dcl-s i int(10);

  for i = count - 1 downto 0;
    if prBit(value: i);
      gData(%div(gBitLen: 8) + 1) += gPow2(8 - %rem(gBitLen: 8));
    endif;
    gBitLen += 1;
  endfor;
end-proc;


//==================================================================
// Internal procedures: Reed-Solomon error correction
//==================================================================

///
// Split gData into blocks, add ECC and interleave into gCodewords
//
// @param version Version 1-40
// @param level   ECC level index 1-4
// @return Number of codewords in gCodewords
///
dcl-proc prAddEccAndInterleave;
  dcl-pi *n int(10);
    version int(10) const;
    level   int(10) const;
  end-pi;

  dcl-s blocks    int(10) dim(#MAX_BLOCKBYTES);
  dcl-s divisor   int(10) dim(30);
  dcl-s remainder int(10) dim(30);
  dcl-s numBlocks int(10);
  dcl-s eccLen    int(10);
  dcl-s rawCw     int(10);
  dcl-s numShort  int(10);
  dcl-s shortLen  int(10);
  dcl-s blockLen  int(10);
  dcl-s dataLen   int(10);
  dcl-s base      int(10);
  dcl-s offset    int(10);
  dcl-s block     int(10);
  dcl-s i         int(10);
  dcl-s count     int(10);

  numBlocks = gNumBlocks(prTableIndex(version: level));
  eccLen = gEccPerBlock(prTableIndex(version: level));
  rawCw = %div(prNumRawDataModules(version): 8);
  numShort = numBlocks - %rem(rawCw: numBlocks);
  shortLen = %div(rawCw: numBlocks);
  blockLen = shortLen + 1;

  prRsDivisor(eccLen: divisor);

  // Each block: data, [pad byte for short blocks], ECC
  for block = 1 to numBlocks;
    dataLen = shortLen - eccLen;
    if block > numShort;
      dataLen += 1;
    endif;
    base = (block - 1) * blockLen;

    for i = 1 to dataLen;
      blocks(base + i) = gData(offset + i);
    endfor;

    prRsRemainder(%addr(gData(offset + 1)): dataLen: divisor: eccLen: remainder);
    offset += dataLen;

    for i = 1 to eccLen;
      blocks(base + blockLen - eccLen + i) = remainder(i);
    endfor;
  endfor;

  // Interleave, skipping the pad byte of short blocks
  for i = 0 to blockLen - 1;
    for block = 1 to numBlocks;
      if i <> shortLen - eccLen or block > numShort;
        count += 1;
        gCodewords(count) = blocks((block - 1) * blockLen + i + 1);
      endif;
    endfor;
  endfor;

  return count;
end-proc;


///
// Compute the Reed-Solomon generator polynomial
//
// @param degree  Number of ECC codewords (1-30)
// @param divisor Returned coefficients, highest power first
///
dcl-proc prRsDivisor;
  dcl-pi *n;
    degree  int(10) const;
    divisor int(10) dim(30);
  end-pi;

  dcl-s root int(10);
  dcl-s i    int(10);
  dcl-s j    int(10);

  clear divisor;
  divisor(degree) = 1;
  root = 1;

  for i = 1 to degree;
    for j = 1 to degree;
      divisor(j) = prGfMul(divisor(j): root);
      if j < degree;
        divisor(j) = %bitxor(divisor(j): divisor(j + 1));
      endif;
    endfor;
    root = prGfMul(root: 2);
  endfor;
end-proc;


///
// Compute the Reed-Solomon remainder (ECC codewords) of a block
//
// @param pData     Pointer to the data codewords (int(10) array)
// @param length    Number of data codewords
// @param divisor   Generator polynomial from prRsDivisor
// @param degree    Number of ECC codewords
// @param remainder Returned ECC codewords
///
dcl-proc prRsRemainder;
  dcl-pi *n;
    pData     pointer value;
    length    int(10) const;
    divisor   int(10) dim(30) const;
    degree    int(10) const;
    remainder int(10) dim(30);
  end-pi;

  dcl-s data   int(10) dim(#MAX_CODEWORDS) based(pData);
  dcl-s factor int(10);
  dcl-s i      int(10);
  dcl-s j      int(10);

  clear remainder;

  for i = 1 to length;
    factor = %bitxor(data(i): remainder(1));
    for j = 1 to degree - 1;
      remainder(j) = remainder(j + 1);
    endfor;
    remainder(degree) = 0;
    for j = 1 to degree;
      remainder(j) = %bitxor(remainder(j): prGfMul(divisor(j): factor));
    endfor;
  endfor;
end-proc;


//==================================================================
// Internal procedures: module matrix
//==================================================================

///
// Build the module matrix and choose the best mask
//
// @param version Version 1-40
// @param level   ECC level index 1-4
// @param count   Number of codewords in gCodewords
// @return Mask used (0-7)
///
dcl-proc prBuildMatrix;
  dcl-pi *n int(10);
    version int(10) const;
    level   int(10) const;
    count   int(10) const;
  end-pi;

  dcl-s mask       int(10);
  dcl-s bestMask   int(10);
  dcl-s penalty    int(10);
  dcl-s minPenalty int(10) inz(*hival);

  gSize = version * 4 + 17;
  %subst(gModules: 1: gSize * gSize) = *all'0';
  %subst(gFunctions: 1: gSize * gSize) = *all'0';

  prDrawFunctionPatterns(version: level);
  prDrawCodewords(count);

  for mask = 0 to 7;
    prApplyMask(mask);
    prDrawFormatBits(level: mask);
    penalty = prPenaltyScore();
    if penalty < minPenalty;
      bestMask = mask;
      minPenalty = penalty;
    endif;
    prApplyMask(mask);            // XOR again = undo
  endfor;

  prApplyMask(bestMask);
  prDrawFormatBits(level: bestMask);

  return bestMask;
end-proc;


///
// Set a function module (not available for data)
//
// @param x    Column
// @param y    Row
// @param dark *on = dark module
///
dcl-proc prSetFunction;
  dcl-pi *n;
    x    int(10) const;
    y    int(10) const;
    dark ind const;
  end-pi;

  dcl-s idx int(10);

  idx = y * gSize + x + 1;
  if dark;
    gModule(idx) = '1';
  else;
    gModule(idx) = '0';
  endif;
  gFunction(idx) = '1';
end-proc;


///
// Draw timing, finder and alignment patterns and reserve format and
// version areas
//
// @param version Version 1-40
// @param level   ECC level index 1-4
///
dcl-proc prDrawFunctionPatterns;
  dcl-pi *n;
    version int(10) const;
    level   int(10) const;
  end-pi;

  dcl-s alignPos int(10) dim(7);
  dcl-s numAlign int(10);
  dcl-s step     int(10);
  dcl-s i        int(10);
  dcl-s j        int(10);

  // Timing patterns
  for i = 0 to gSize - 1;
    prSetFunction(6: i: %rem(i: 2) = 0);
    prSetFunction(i: 6: %rem(i: 2) = 0);
  endfor;

  // Finder patterns incl. separators
  prDrawFinder(3: 3);
  prDrawFinder(gSize - 4: 3);
  prDrawFinder(3: gSize - 4);

  // Alignment patterns
  if version >= 2;
    numAlign = %div(version: 7) + 2;
    step = %div(version * 8 + numAlign * 3 + 5: numAlign * 4 - 4) * 2;
    alignPos(1) = 6;
    for i = 2 to numAlign;
      alignPos(i) = gSize - 7 - (numAlign - i) * step;
    endfor;

    for i = 1 to numAlign;
      for j = 1 to numAlign;
        if not (i = 1 and j = 1 or i = 1 and j = numAlign
                or i = numAlign and j = 1);
          prDrawAlignment(alignPos(i): alignPos(j));
        endif;
      endfor;
    endfor;
  endif;

  // Reserve format area (real bits drawn per mask), version info
  prDrawFormatBits(level: 0);
  prDrawVersion(version);
end-proc;


///
// Draw a finder pattern with separator
//
// @param cx Center column
// @param cy Center row
///
dcl-proc prDrawFinder;
  dcl-pi *n;
    cx int(10) const;
    cy int(10) const;
  end-pi;

  dcl-s dx   int(10);
  dcl-s dy   int(10);
  dcl-s x    int(10);
  dcl-s y    int(10);
  dcl-s dist int(10);

  for dy = -4 to 4;
    for dx = -4 to 4;
      x = cx + dx;
      y = cy + dy;
      if x >= 0 and x < gSize and y >= 0 and y < gSize;
        dist = %max(%abs(dx): %abs(dy));
        prSetFunction(x: y: dist <> 2 and dist <> 4);
      endif;
    endfor;
  endfor;
end-proc;


///
// Draw an alignment pattern
//
// @param cx Center column
// @param cy Center row
///
dcl-proc prDrawAlignment;
  dcl-pi *n;
    cx int(10) const;
    cy int(10) const;
  end-pi;

  dcl-s dx int(10);
  dcl-s dy int(10);

  for dy = -2 to 2;
    for dx = -2 to 2;
      prSetFunction(cx + dx: cy + dy: %max(%abs(dx): %abs(dy)) <> 1);
    endfor;
  endfor;
end-proc;


///
// Draw both copies of the format information
//
// @param level ECC level index 1-4
// @param mask  Mask 0-7
///
dcl-proc prDrawFormatBits;
  dcl-pi *n;
    level int(10) const;
    mask  int(10) const;
  end-pi;

  dcl-s data int(10);
  dcl-s rem  int(10);
  dcl-s bits int(10);
  dcl-s i    int(10);

  // Format bits of the level: L = 01, M = 00, Q = 11, H = 10
  data = %int(%subst('1032': level: 1)) * 8 + mask;

  // BCH(15,5) code, generator 0x537, XOR mask 0x5412
  rem = data;
  for i = 1 to 10;
    rem *= 2;
    if rem >= 1024;
      rem = %bitxor(rem: 1335);
    endif;
  endfor;
  bits = %bitxor(data * 1024 + rem: 21522);

  // First copy, around the top left finder
  for i = 0 to 5;
    prSetFunction(8: i: prBit(bits: i));
  endfor;
  prSetFunction(8: 7: prBit(bits: 6));
  prSetFunction(8: 8: prBit(bits: 7));
  prSetFunction(7: 8: prBit(bits: 8));
  for i = 9 to 14;
    prSetFunction(14 - i: 8: prBit(bits: i));
  endfor;

  // Second copy, top right and bottom left finder
  for i = 0 to 7;
    prSetFunction(gSize - 1 - i: 8: prBit(bits: i));
  endfor;
  for i = 8 to 14;
    prSetFunction(8: gSize - 15 + i: prBit(bits: i));
  endfor;
  prSetFunction(8: gSize - 8: *on);         // always dark
end-proc;


///
// Draw both copies of the version information (version 7 and up)
//
// @param version Version 1-40
///
dcl-proc prDrawVersion;
  dcl-pi *n;
    version int(10) const;
  end-pi;

  dcl-s rem  int(10);
  dcl-s bits int(10);
  dcl-s dark ind;
  dcl-s a    int(10);
  dcl-s b    int(10);
  dcl-s i    int(10);

  if version < 7;
    return;
  endif;

  // BCH(18,6) code, generator 0x1F25
  rem = version;
  for i = 1 to 12;
    rem *= 2;
    if rem >= 4096;
      rem = %bitxor(rem: 7973);
    endif;
  endfor;
  bits = version * 4096 + rem;

  for i = 0 to 17;
    dark = prBit(bits: i);
    a = gSize - 11 + %rem(i: 3);
    b = %div(i: 3);
    prSetFunction(a: b: dark);
    prSetFunction(b: a: dark);
  endfor;
end-proc;


///
// Place the codewords in zigzag order into the non-function modules
//
// @param count Number of codewords in gCodewords
///
dcl-proc prDrawCodewords;
  dcl-pi *n;
    count int(10) const;
  end-pi;

  dcl-s totalBits int(10);
  dcl-s bitNo     int(10);
  dcl-s column    int(10);
  dcl-s right     int(10);
  dcl-s vert      int(10);
  dcl-s j         int(10);
  dcl-s x         int(10);
  dcl-s y         int(10);
  dcl-s idx       int(10);
  dcl-s upward    ind;

  totalBits = count * 8;

  for column = gSize - 1 by 2 downto 1;
    right = column;
    if right <= 6;
      right -= 1;                           // skip the timing column
    endif;
    upward = %bitand(right + 1: 2) = 0;

    for vert = 0 to gSize - 1;
      for j = 0 to 1;
        x = right - j;
        if upward;
          y = gSize - 1 - vert;
        else;
          y = vert;
        endif;

        idx = y * gSize + x + 1;
        if gFunction(idx) <> '1' and bitNo < totalBits;
          if prBit(gCodewords(%div(bitNo: 8) + 1): 7 - %rem(bitNo: 8));
            gModule(idx) = '1';
          else;
            gModule(idx) = '0';
          endif;
          bitNo += 1;
        endif;
      endfor;
    endfor;
  endfor;
end-proc;


///
// XOR a mask pattern over all non-function modules
//
// @param mask Mask 0-7
///
dcl-proc prApplyMask;
  dcl-pi *n;
    mask int(10) const;
  end-pi;

  dcl-s x      int(10);
  dcl-s y      int(10);
  dcl-s idx    int(10);
  dcl-s invert ind;

  for y = 0 to gSize - 1;
    for x = 0 to gSize - 1;
      idx = y * gSize + x + 1;
      if gFunction(idx) = '1';
        iter;
      endif;

      select;
        when mask = 0;
          invert = %rem(x + y: 2) = 0;
        when mask = 1;
          invert = %rem(y: 2) = 0;
        when mask = 2;
          invert = %rem(x: 3) = 0;
        when mask = 3;
          invert = %rem(x + y: 3) = 0;
        when mask = 4;
          invert = %rem(%div(x: 3) + %div(y: 2): 2) = 0;
        when mask = 5;
          invert = %rem(x * y: 2) + %rem(x * y: 3) = 0;
        when mask = 6;
          invert = %rem(%rem(x * y: 2) + %rem(x * y: 3): 2) = 0;
        other;
          invert = %rem(%rem(x + y: 2) + %rem(x * y: 3): 2) = 0;
      endsl;

      if invert;
        if gModule(idx) = '1';
          gModule(idx) = '0';
        else;
          gModule(idx) = '1';
        endif;
      endif;
    endfor;
  endfor;
end-proc;


///
// Penalty score of the current matrix (lower is better)
//
// @return Penalty points (rules N1-N4)
///
dcl-proc prPenaltyScore;
  dcl-pi *n int(10);
  end-pi;

  dcl-s result    int(10);
  dcl-s history   int(10) dim(7);
  dcl-s runColor  ind;
  dcl-s runLength int(10);
  dcl-s dark      ind;
  dcl-s color     char(1);
  dcl-s darkCount int(10);
  dcl-s total     int(10);
  dcl-s k         int(10);
  dcl-s x         int(10);
  dcl-s y         int(10);
  dcl-s idx       int(10);

  // N1 + N3 in rows
  for y = 0 to gSize - 1;
    runColor = *off;
    runLength = 0;
    clear history;
    for x = 0 to gSize - 1;
      dark = gModule(y * gSize + x + 1) = '1';
      if dark = runColor;
        runLength += 1;
        if runLength = 5;
          result += #PENALTY_N1;
        elseif runLength > 5;
          result += 1;
        endif;
      else;
        prAddHistory(runLength: history);
        if not runColor;
          result += prFinderCount(history) * #PENALTY_N3;
        endif;
        runColor = dark;
        runLength = 1;
      endif;
    endfor;
    result += prFinderTerminate(runColor: runLength: history) * #PENALTY_N3;
  endfor;

  // N1 + N3 in columns
  for x = 0 to gSize - 1;
    runColor = *off;
    runLength = 0;
    clear history;
    for y = 0 to gSize - 1;
      dark = gModule(y * gSize + x + 1) = '1';
      if dark = runColor;
        runLength += 1;
        if runLength = 5;
          result += #PENALTY_N1;
        elseif runLength > 5;
          result += 1;
        endif;
      else;
        prAddHistory(runLength: history);
        if not runColor;
          result += prFinderCount(history) * #PENALTY_N3;
        endif;
        runColor = dark;
        runLength = 1;
      endif;
    endfor;
    result += prFinderTerminate(runColor: runLength: history) * #PENALTY_N3;
  endfor;

  // N2: 2x2 blocks of the same color
  for y = 0 to gSize - 2;
    for x = 0 to gSize - 2;
      idx = y * gSize + x + 1;
      color = gModule(idx);
      if color = gModule(idx + 1) and color = gModule(idx + gSize)
         and color = gModule(idx + gSize + 1);
        result += #PENALTY_N2;
      endif;
    endfor;
  endfor;

  // N4: balance of dark and light modules
  total = gSize * gSize;
  for idx = 1 to total;
    if gModule(idx) = '1';
      darkCount += 1;
    endif;
  endfor;
  k = %div(%abs(darkCount * 20 - total * 10) + total - 1: total) - 1;
  result += k * #PENALTY_N4;

  return result;
end-proc;


///
// Add a run length to the finder pattern history
//
// @param runLength Length of the finished run
// @param history   Run history, most recent first
///
dcl-proc prAddHistory;
  dcl-pi *n;
    runLength int(10) const;
    history   int(10) dim(7);
  end-pi;

  dcl-s length int(10);
  dcl-s i      int(10);

  length = runLength;
  if history(1) = 0;
    length += gSize;                        // light border before row
  endif;

  for i = 7 downto 2;
    history(i) = history(i - 1);
  endfor;
  history(1) = length;
end-proc;


///
// Count finder-like patterns (1:1:3:1:1 with light border) in history
//
// @param history Run history, most recent first
// @return 0, 1 or 2
///
dcl-proc prFinderCount;
  dcl-pi *n int(10);
    history int(10) dim(7) const;
  end-pi;

  dcl-s n      int(10);
  dcl-s core   ind;
  dcl-s result int(10);

  n = history(2);
  core = n > 0 and history(3) = n and history(4) = n * 3
         and history(5) = n and history(6) = n;

  if core and history(1) >= n * 4 and history(7) >= n;
    result += 1;
  endif;
  if core and history(7) >= n * 4 and history(1) >= n;
    result += 1;
  endif;

  return result;
end-proc;


///
// Finish a row / column and count finder-like patterns
//
// @param runColor  Color of the current run (*on = dark)
// @param runLength Length of the current run
// @param history   Run history, most recent first
// @return 0, 1 or 2
///
dcl-proc prFinderTerminate;
  dcl-pi *n int(10);
    runColor  ind const;
    runLength int(10) const;
    history   int(10) dim(7);
  end-pi;

  dcl-s length int(10);

  length = runLength;
  if runColor;
    prAddHistory(length: history);
    length = 0;
  endif;
  length += gSize;                          // light border after row
  prAddHistory(length: history);

  return prFinderCount(history);
end-proc;
