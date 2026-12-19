**free
///
// IQRDEMO - QR code demo on a 5250 display
//
// Shows a QR code for the entered text on the right side of the screen,
// the input field, options and QR information on the left side.
// All QR and 5250 logic is in service program IQRSRV; this program
// only provides the screen field (one CNTFLD field for the QR area).
//
// Screen sizes:
//   27x132  QR version 1 or 2 (default 2)
//   24x80   QR version 1 only
//
// Function keys:
//   Enter  Update the QR code
//   F3     Exit
//   F5     Reset input
//   F6     Toggle QR version 1 / 2 (27x132 only)
//   F12    Cancel
//
// Build: CALL IQRBUILD PARM(<library>) from the project directory,
//        see QCLSRC/iqrbuild.clle and README.md
//
// @version 1.3
// @date    2026-12-19
///

ctl-opt main(main) option(*srcstmt:*nodebugio) ccsid(*char:*jobrun);

dcl-f IQRDEMO workstn indds(dspInd) infds(dspInfo);

/copy iqrsrv.rpgleinc

//------------------------------------------------------------------
// Constants
//------------------------------------------------------------------
dcl-c #ROWS_132       27;
dcl-c #WIDTH_132      67;
dcl-c #ROWS_80        23;          // last screen line stays empty
dcl-c #WIDTH_80       51;
dcl-c #DEFAULT_TEXT   'HTTPS://PUB400.COM';

//------------------------------------------------------------------
// Display file indicators and feedback
//------------------------------------------------------------------
dcl-ds dspInd len(99);
  exitKey    ind pos(3);
  resetKey   ind pos(5);
  versionKey ind pos(6);
  cancelKey  ind pos(12);
end-ds;

dcl-ds dspInfo;
  dspRows int(5) pos(152);
  dspCols int(5) pos(154);
end-ds;

//------------------------------------------------------------------
// Global variables
//------------------------------------------------------------------
dcl-s wideScreen ind;            // *on = 27x132
dcl-s qrVersion  int(10);        // QR version to display


///
// Main loop: render, display, process function keys
///
dcl-proc main;
  dcl-ds info likeds(qrInfo_t);
  dcl-s rc int(10);

  wideScreen = dspCols >= 132;
  prReset();

  dow *on;
    rc = prRender(info);
    prShowInfo(rc: info);
    prDisplay();

    select;
      when exitKey or cancelKey;
        leave;
      when resetKey;
        prReset();
      when versionKey and wideScreen;
        if qrVersion = 1;
          qrVersion = 2;
        else;
          qrVersion = 1;
        endif;
    endsl;
  enddo;

  close IQRDEMO;
end-proc;


///
// Reset input and options to their defaults
///
dcl-proc prReset;
  qrText = #DEFAULT_TEXT;
  ecc = 'L';                     // lowest ECC = largest capacity
  boost = 'Y';

  if wideScreen;
    qrVersion = 2;
  else;
    qrVersion = 1;
  endif;
end-proc;


///
// Render the QR code into the QR field of the current format
//
// @param info Returned QR information
// @return Return code of qrRender5250
///
dcl-proc prRender;
  dcl-pi *n int(10);
    info likeds(qrInfo_t);
  end-pi;

  dcl-s text varchar(96);

  text = %trimr(qrText);

  if wideScreen;
    return qrRender5250(text: ecc: boost = 'Y': qrVersion
                       : qrc132: #ROWS_132: #WIDTH_132: info);
  endif;

  return qrRender5250(text: ecc: boost = 'Y': qrVersion
                     : qrc80: #ROWS_80: #WIDTH_80: info);
end-proc;


///
// Fill the information fields on the left side
//
// @param rc   Return code of qrRender5250
// @param info QR information
///
dcl-proc prShowInfo;
  dcl-pi *n;
    rc   int(10) const;
    info likeds(qrInfo_t) const;
  end-pi;

  dcl-s percent varchar(4);

  clear verTxt;
  clear eccTxt;
  clear maskTxt;
  clear modeTxt;
  clear usedTxt;
  clear msg;

  // Mode and capacity are known even if the text is too long
  modeTxt = info.mode;
  if info.capacity > 0;
    usedTxt = %char(info.dataLength) + '/' + %char(info.capacity)
            + ' ' + info.unit;
  endif;

  if rc <> #QR_OK;
    verTxt = %char(qrVersion);
    msg = info.message;
    return;
  endif;

  select;
    when info.ecc = 'L';
      percent = '7%';
    when info.ecc = 'M';
      percent = '15%';
    when info.ecc = 'Q';
      percent = '25%';
    other;
      percent = '30%';
  endsl;

  verTxt = %char(info.version) + ' (' + %char(info.size) + 'x'
         + %char(info.size) + ')';
  eccTxt = info.ecc + ' (' + percent + ')';
  if info.ecc <> info.eccRequested;
    eccTxt = %trimr(eccTxt) + ' +';
  endif;
  maskTxt = %char(info.mask);
end-proc;


///
// Display the record format for the screen size
///
dcl-proc prDisplay;
  if wideScreen;
    exfmt DEMO132;
  else;
    exfmt DEMO80;
  endif;
end-proc;
