--------------------------------------------------------------------
-- IQRSRV - SQL functions
--
-- iqrRenderPNG  text -> PNG image (BLOB), NULL on any error
-- iqrRenderSVG  text -> SVG image (CLOB, UTF-8), NULL on any error
--
-- External scalar functions over the IQRSRV procedures
-- qrRenderPNG_SQL and qrRenderSVG_SQL. Unqualified names resolve
-- to the default schema: IQRBUILD runs this with
--   RUNSQLSTM ... NAMING(*SQL) DFTRDBCOL(<library>)
--
-- Examples:
--   VALUES iqrRenderPNG('HTTPS://PUB400.COM');
--   SELECT iqrRenderPNG(url, 'Q', 4, 4) FROM mytable;
--   VALUES iqrRenderSVG('HTTPS://PUB400.COM');
--
-- Parameters:
--   text    Text to encode (UTF-8, converted by Db2)
--   ecc     Error correction level L, M, Q or H (boosted if the
--           data still fits), default M
--   scale   Pixels per module 1-50, default 8
--   border  Light border in modules 0-50, default 4
--
-- @version 1.1
-- @date    2026-12-23
--------------------------------------------------------------------

CREATE OR REPLACE FUNCTION iqrRenderPNG (
    text   VARCHAR(16000) CCSID 1208,
    ecc    CHAR(1) DEFAULT 'M',
    scale  INTEGER DEFAULT 8,
    border INTEGER DEFAULT 4)
  RETURNS BLOB(1M)
  LANGUAGE RPGLE
  SPECIFIC IQRPNG
  DETERMINISTIC
  NO SQL
  RETURNS NULL ON NULL INPUT
  NO EXTERNAL ACTION
  NOT FENCED
  DISALLOW PARALLEL
  PARAMETER STYLE SQL
  EXTERNAL NAME 'IQRSRV(qrRenderPNG_SQL)';

COMMENT ON SPECIFIC FUNCTION IQRPNG IS
  'QR code as PNG image (IQR)';

CREATE OR REPLACE FUNCTION iqrRenderSVG (
    text   VARCHAR(16000) CCSID 1208,
    ecc    CHAR(1) DEFAULT 'M',
    scale  INTEGER DEFAULT 8,
    border INTEGER DEFAULT 4)
  RETURNS CLOB(320000) CCSID 1208
  LANGUAGE RPGLE
  SPECIFIC IQRSVG
  DETERMINISTIC
  NO SQL
  RETURNS NULL ON NULL INPUT
  NO EXTERNAL ACTION
  NOT FENCED
  DISALLOW PARALLEL
  PARAMETER STYLE SQL
  EXTERNAL NAME 'IQRSRV(qrRenderSVG_SQL)';

COMMENT ON SPECIFIC FUNCTION IQRSVG IS
  'QR code as SVG image (IQR)';
