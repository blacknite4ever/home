' ============================================================================
' UTILITY:GOPHER.HXP - Home Text-Mode RFC 1436 Gopher Browser
' Freestanding 32-bit FreeBASIC (Zero libc, Zero libfb, Pure INT 0x80 ABI)
' Supports 80x25 VGA & CONSOLE=HIRES (100x37 / 128x48) + PS/2 Mouse
' ============================================================================

#define MAX_COLS          128
#define MAX_ROWS          48
#define RAW_BUF_MAX       65536
#define MAX_LINES         1536
#define MAX_HISTORY       32

' VGA 16-Color Attributes
#define COL_BLACK         0
#define COL_BLUE          1
#define COL_GREEN         2
#define COL_CYAN          3
#define COL_RED           4
#define COL_MAGENTA       5
#define COL_BROWN         6
#define COL_LGRAY         7
#define COL_DGRAY         8
#define COL_LBLUE         9
#define COL_LGREEN        10
#define COL_LCYAN         11
#define COL_LRED          12
#define COL_YELLOW        14
#define COL_WHITE         15
#define MKATTR(fg, bg)    (((bg) Shl 4) Or ((fg) And &h0F))

' INT 0x80 Syscall Numbers (HXP Spec v1.7)
#define SYS_EXIT             0
#define SYS_GET_TICKS        4
#define SYS_GET_KEY          5
#define SYS_YIELD            6
#define SYS_GET_ARGS         12
#define SYS_SET_CURSOR       13
#define SYS_BLIT_SCREEN      16
#define SYS_GET_CONSOLE_INFO 17
#define SYS_TCP_OPEN         25
#define SYS_TCP_SEND         26
#define SYS_TCP_RECV         27
#define SYS_TCP_CLOSE        28
#define SYS_DNS_RESOLVE      29
#define SYS_FILE_OPEN        34
#define SYS_FILE_WRITE       36
#define SYS_FILE_CLOSE       38
#define SYS_GET_MOUSE        39

' Extended Keys
#define KEY_UP               &h83
#define KEY_DOWN             &h84
#define KEY_LEFT             &h85
#define KEY_RIGHT            &h86
#define KEY_HOME             &h87
#define KEY_END              &h88
#define KEY_PGUP             &h8A
#define KEY_PGDN             &h8B

' Page & Prompt Modes
#define PAGE_MENU            0
#define PAGE_TEXT            1

#define PROMPT_NONE          0
#define PROMPT_GOTO          1
#define PROMPT_SEARCH        2

Declare Function hxp_syscall3 cdecl Alias "hxp_syscall3" ( _
    ByVal num As UInteger, _
    ByVal a1 As UInteger, _
    ByVal a2 As UInteger, _
    ByVal a3 As UInteger _
) As Integer

Type HxpMouseState Field = 1
    X       As Integer
    Y       As Integer
    DX      As Integer
    DY      As Integer
    Buttons As UInteger
    Wheel   As Integer
End Type

Type GopherLine Field = 1
    ItemType As UByte
    Pad0     As UByte
    Port     As UShort
    DispOff  As Integer
    DispLen  As Integer
    SelOff   As Integer
    SelLen   As Integer
    HostOff  As Integer
    HostLen  As Integer
End Type

Type HistEntry Field = 1
    Host(0 To 63) As UByte
    Sel(0 To 127) As UByte
    Port          As UShort
    ItemType      As UByte
    IsPortal      As UByte
    ScrollTop     As Integer
    CurRow        As Integer
End Type

' ============================================================================
' Ring 3 Static Buffers (.bss - 0 bytes on disk)
' ============================================================================
Dim Shared ScreenBuf(0 To (MAX_COLS * MAX_ROWS) - 1) As UShort
Dim Shared RawBuf(0 To RAW_BUF_MAX - 1) As UByte
Dim Shared Lines(0 To MAX_LINES - 1) As GopherLine
Dim Shared Hist(0 To MAX_HISTORY - 1) As HistEntry
Dim Shared RxChunk(0 To 1023) As UByte
Dim Shared SendBuf(0 To 255) As UByte
Dim Shared ArgBuf(0 To 127) As UByte

Dim Shared ConCols As Integer
Dim Shared ConRows As Integer
Dim Shared ViewRows As Integer

Dim Shared RawLen As Integer
Dim Shared LineCount As Integer
Dim Shared PageMode As UByte
Dim Shared TopLine As Integer
Dim Shared CurLine As Integer

Dim Shared CurHost(0 To 63) As UByte
Dim Shared CurSel(0 To 127) As UByte
Dim Shared CurPort As UShort
Dim Shared CurItemType As UByte
Dim Shared CurIsPortal As UByte

Dim Shared HistPos As Integer
Dim Shared HistMax As Integer

' Inline Prompt State (Go-To URL / Type-7 Search)
Dim Shared PromptMode As UByte
Dim Shared PromptBuf(0 To 95) As UByte
Dim Shared PromptLen As Integer
Dim Shared SearchHost(0 To 63) As UByte
Dim Shared SearchSel(0 To 127) As UByte
Dim Shared SearchPort As UShort

Dim Shared StatusMsg(0 To 127) As UByte
Dim Shared StatusAttr As UByte
Dim Shared MouseCol As Integer
Dim Shared MouseRow As Integer
Dim Shared MouseHas As UByte
Dim Shared PrevButtons As UInteger
Dim Shared NeedsRedraw As UByte
Dim Shared AppQuit As UByte

' ============================================================================
' INT 0x80 Wrappers
' ============================================================================
Sub SysExit(ByVal code As Integer)
    hxp_syscall3(SYS_EXIT, CUInt(code), 0, 0)
End Sub

Function SysGetTicks() As UInteger
    Return CUInt(hxp_syscall3(SYS_GET_TICKS, 0, 0, 0))
End Function

Function SysGetKey() As UByte
    Return CUByte(hxp_syscall3(SYS_GET_KEY, 0, 0, 0) And &hFF)
End Function

Sub SysYield()
    hxp_syscall3(SYS_YIELD, 0, 0, 0)
End Sub

Function SysGetArgs(ByVal dst As UByte Ptr, ByVal maxLen As UInteger) As Integer
    Return hxp_syscall3(SYS_GET_ARGS, Cast(UInteger, dst), maxLen, 0)
End Function

Sub SysSetCursor(ByVal row As Integer, ByVal col As Integer)
    hxp_syscall3(SYS_SET_CURSOR, CUInt(row), CUInt(col), 0)
End Sub

Sub SysBlitScreen(ByVal buf As UShort Ptr, ByVal cells As UInteger)
    hxp_syscall3(SYS_BLIT_SCREEN, Cast(UInteger, buf), cells, 0)
End Sub

Function SysGetConsoleInfo() As UInteger
    Return CUInt(hxp_syscall3(SYS_GET_CONSOLE_INFO, 0, 0, 0))
End Function

Function SysDnsResolve(ByVal host As ZString Ptr) As UInteger
    Return CUInt(hxp_syscall3(SYS_DNS_RESOLVE, Cast(UInteger, host), 0, 0))
End Function

Function SysTcpOpen(ByVal ip As UInteger, ByVal port As UInteger) As Integer
    Return hxp_syscall3(SYS_TCP_OPEN, ip, port, 0)
End Function

Function SysTcpSend(ByVal sock As Integer, ByVal buf As UByte Ptr, ByVal byteLen As UInteger) As Integer
    Return hxp_syscall3(SYS_TCP_SEND, CUInt(sock), Cast(UInteger, buf), byteLen)
End Function

Function SysTcpRecv(ByVal sock As Integer, ByVal buf As UByte Ptr, ByVal maxLen As UInteger) As Integer
    Return hxp_syscall3(SYS_TCP_RECV, CUInt(sock), Cast(UInteger, buf), maxLen)
End Function

Sub SysTcpClose(ByVal sock As Integer)
    hxp_syscall3(SYS_TCP_CLOSE, CUInt(sock), 0, 0)
End Sub

Function SysFileOpen(ByVal path As ZString Ptr, ByVal mode As UInteger, ByVal prealloc As UInteger) As Integer
    Return hxp_syscall3(SYS_FILE_OPEN, Cast(UInteger, path), mode, prealloc)
End Function

Function SysFileWrite(ByVal fd As Integer, ByVal src As UByte Ptr, ByVal byteLen As UInteger) As Integer
    Return hxp_syscall3(SYS_FILE_WRITE, CUInt(fd), Cast(UInteger, src), byteLen)
End Function

Sub SysFileClose(ByVal fd As Integer)
    hxp_syscall3(SYS_FILE_CLOSE, CUInt(fd), 0, 0)
End Sub

Function SysGetMouse(ByVal ms As HxpMouseState Ptr) As Integer
    Return hxp_syscall3(SYS_GET_MOUSE, Cast(UInteger, ms), 0, 0)
End Function

' ============================================================================
' Freestanding String & Screen Helpers
' ============================================================================
Function StrLenZ(ByVal s As UByte Ptr) As Integer
    Dim n As Integer = 0
    While s[n] <> 0 : n += 1 : Wend
    Return n
End Function

Sub StrCopyZ(ByVal dst As UByte Ptr, ByVal src As ZString Ptr, ByVal maxLen As Integer)
    Dim sp As UByte Ptr = Cast(UByte Ptr, src)
    Dim i As Integer = 0
    While i < (maxLen - 1) And sp[i] <> 0
        dst[i] = sp[i]
        i += 1
    Wend
    dst[i] = 0
End Sub

Sub StrCopySlice(ByVal dst As UByte Ptr, ByVal src As UByte Ptr, ByVal srcLen As Integer, ByVal maxLen As Integer)
    Dim n As Integer = srcLen
    If n > (maxLen - 1) Then n = maxLen - 1
    For i As Integer = 0 To n - 1
        dst[i] = src[i]
    Next
    dst[n] = 0
End Sub

Sub StrAppendZ(ByVal dst As UByte Ptr, ByVal src As ZString Ptr, ByVal maxLen As Integer)
    Dim dLen As Integer = StrLenZ(dst)
    Dim sp As UByte Ptr = Cast(UByte Ptr, src)
    Dim i As Integer = 0
    While (dLen + i) < (maxLen - 1) And sp[i] <> 0
        dst[dLen + i] = sp[i]
        i += 1
    Wend
    dst[dLen + i] = 0
End Sub

Sub StrAppendChar(ByVal dst As UByte Ptr, ByVal ch As UByte, ByVal maxLen As Integer)
    Dim dLen As Integer = StrLenZ(dst)
    If dLen < (maxLen - 1) Then
        dst[dLen] = ch
        dst[dLen + 1] = 0
    End If
End Sub

Sub StrAppendUInt(ByVal dst As UByte Ptr, ByVal v As UInteger, ByVal maxLen As Integer)
    Dim tmp(0 To 15) As UByte
    Dim n As Integer = 0
    If v = 0 Then
        StrAppendChar(dst, 48, maxLen)
        Exit Sub
    End If
    While v > 0 And n < 12
        tmp(n) = CUByte((v Mod 10) + 48)
        v = v \ 10
        n += 1
    Wend
    For i As Integer = n - 1 To 0 Step -1
        StrAppendChar(dst, tmp(i), maxLen)
    Next
End Sub

Function ParseUShort(ByVal s As UByte Ptr, ByVal sLen As Integer, ByVal defVal As UShort) As UShort
    Dim acc As UInteger = 0
    Dim hasDigit As Integer = 0
    For i As Integer = 0 To sLen - 1
        If s[i] >= 48 And s[i] <= 57 Then
            acc = (acc * 10) + CUInt(s[i] - 48)
            hasDigit = 1
        ElseIf hasDigit <> 0 Then
            Exit For
        End If
    Next
    If hasDigit = 0 Or acc = 0 Or acc > 65535 Then Return defVal
    Return CUShort(acc)
End Function

Function CharUpper(ByVal c As UByte) As UByte
    If c >= 97 And c <= 122 Then Return c - 32
    Return c
End Function

Sub SetStatus(ByVal msg As ZString Ptr, ByVal attr As UByte)
    StrCopyZ(@StatusMsg(0), msg, 128)
    StatusAttr = attr
End Sub

Sub ScrPutCh(ByVal r As Integer, ByVal c As Integer, ByVal ch As UByte, ByVal attr As UByte)
    If r < 0 Or r >= ConRows Or c < 0 Or c >= ConCols Then Exit Sub
    ScreenBuf((r * ConCols) + c) = (CUShort(attr) Shl 8) Or ch
End Sub

Sub ScrFillRow(ByVal r As Integer, ByVal ch As UByte, ByVal attr As UByte)
    If r < 0 Or r >= ConRows Then Exit Sub
    Dim cell As UShort = (CUShort(attr) Shl 8) Or ch
    Dim baseOff As Integer = r * ConCols
    For c As Integer = 0 To ConCols - 1
        ScreenBuf(baseOff + c) = cell
    Next
End Sub

Sub ScrWriteAt(ByVal r As Integer, ByVal c As Integer, ByVal text As ZString Ptr, ByVal attr As UByte)
    If r < 0 Or r >= ConRows Then Exit Sub
    Dim p As UByte Ptr = Cast(UByte Ptr, text)
    Dim i As Integer = 0
    While p[i] <> 0 And (c + i) < ConCols
        ScrPutCh(r, c + i, p[i], attr)
        i += 1
    Wend
End Sub

Sub ScrWriteSlice(ByVal r As Integer, ByVal c As Integer, ByVal p As UByte Ptr, ByVal pLen As Integer, ByVal attr As UByte)
    If r < 0 Or r >= ConRows Then Exit Sub
    For i As Integer = 0 To pLen - 1
        If (c + i) >= ConCols Then Exit For
        Dim ch As UByte = p[i]
        If ch < 32 Or ch > 126 Then ch = 32
        ScrPutCh(r, c + i, ch, attr)
    Next
End Sub

' ============================================================================
' RFC 1436 Menu & Plain-Text Parsers (Zero-Copy Index into RawBuf)
' ============================================================================
Function IsSelectableType(ByVal t As UByte) As Integer
    If t = 0 Or t = 105 Or t = 51 Then Return 0 ' NUL, 'i' info, '3' error
    Return 1
End Function

Sub ParseGopherMenu()
    LineCount = 0
    PageMode = PAGE_MENU
    Dim posIdx As Integer = 0
    While posIdx < RawLen And LineCount < MAX_LINES
        Dim lineStart As Integer = posIdx
        While posIdx < RawLen And RawBuf(posIdx) <> 10
            posIdx += 1
        Wend
        Dim lineEnd As Integer = posIdx
        If posIdx < RawLen And RawBuf(posIdx) = 10 Then posIdx += 1
        If lineEnd > lineStart And RawBuf(lineEnd - 1) = 13 Then lineEnd -= 1

        ' RFC 1436 terminating "." line
        If (lineEnd - lineStart) = 1 And RawBuf(lineStart) = 46 Then Exit While
        If lineEnd <= lineStart Then Continue While

        Dim itemT As UByte = RawBuf(lineStart)
        Dim p As Integer = lineStart + 1

        ' Field 1: Display string (up to TAB)
        Dim dOff As Integer = p
        While p < lineEnd And RawBuf(p) <> 9 : p += 1 : Wend
        Dim dLen As Integer = p - dOff
        If p < lineEnd And RawBuf(p) = 9 Then p += 1

        ' Field 2: Selector
        Dim sOff As Integer = p
        While p < lineEnd And RawBuf(p) <> 9 : p += 1 : Wend
        Dim sLen As Integer = p - sOff
        If p < lineEnd And RawBuf(p) = 9 Then p += 1

        ' Field 3: Host
        Dim hOff As Integer = p
        While p < lineEnd And RawBuf(p) <> 9 : p += 1 : Wend
        Dim hLen As Integer = p - hOff
        If p < lineEnd And RawBuf(p) = 9 Then p += 1

        ' Field 4: Port
        Dim prt As UShort = ParseUShort(@RawBuf(p), lineEnd - p, 70)

        Lines(LineCount).ItemType = itemT
        Lines(LineCount).Port     = prt
        Lines(LineCount).DispOff  = dOff
        Lines(LineCount).DispLen  = dLen
        Lines(LineCount).SelOff   = sOff
        Lines(LineCount).SelLen   = sLen
        Lines(LineCount).HostOff  = hOff
        Lines(LineCount).HostLen  = hLen
        LineCount += 1
    Wend

    TopLine = 0
    CurLine = 0
    ' Auto-focus first selectable link if near top
    For i As Integer = 0 To LineCount - 1
        If i >= ViewRows Then Exit For
        If IsSelectableType(Lines(i).ItemType) <> 0 Then
            CurLine = i
            Exit For
        End If
    Next
End Sub

Sub ParseTextDocument()
    LineCount = 0
    PageMode = PAGE_TEXT
    Dim wrapW As Integer = ConCols - 2
    If wrapW < 40 Then wrapW = 40

    Dim posIdx As Integer = 0
    While posIdx < RawLen And LineCount < MAX_LINES
        Dim lineStart As Integer = posIdx
        While posIdx < RawLen And RawBuf(posIdx) <> 10
            posIdx += 1
        Wend
        Dim lineEnd As Integer = posIdx
        If posIdx < RawLen And RawBuf(posIdx) = 10 Then posIdx += 1
        If lineEnd > lineStart And RawBuf(lineEnd - 1) = 13 Then lineEnd -= 1

        ' RFC 1436 terminating "." line
        If (lineEnd - lineStart) = 1 And RawBuf(lineStart) = 46 And posIdx >= RawLen - 2 Then Exit While

        If lineEnd = lineStart Then
            Lines(LineCount).ItemType = 105
            Lines(LineCount).DispOff  = lineStart
            Lines(LineCount).DispLen  = 0
            LineCount += 1
        Else
            Dim seg As Integer = lineStart
            While seg < lineEnd And LineCount < MAX_LINES
                Dim take As Integer = lineEnd - seg
                If take > wrapW Then
                    take = wrapW
                    For k As Integer = seg + take - 1 To seg + 16 Step -1
                        If RawBuf(k) = 32 Then
                            take = k - seg + 1
                            Exit For
                        End If
                    Next
                End If
                Lines(LineCount).ItemType = 105
                Lines(LineCount).DispOff  = seg
                Lines(LineCount).DispLen  = take
                LineCount += 1
                seg += take
            Wend
        End If
    Wend

    TopLine = 0
    CurLine = 0
End Sub

' ============================================================================
' Built-In Home Gopher Portal (Zero-Network Start Page)
' ============================================================================
Sub AppendRawZ(ByVal s As ZString Ptr)
    Dim sp As UByte Ptr = Cast(UByte Ptr, s)
    Dim i As Integer = 0
    While sp[i] <> 0 And RawLen < (RAW_BUF_MAX - 1)
        RawBuf(RawLen) = sp[i]
        RawLen += 1
        i += 1
    Wend
End Sub

Sub LoadHomePortal(ByVal pushHist As Integer)
    RawLen = 0
    AppendRawZ(@!"i====================================================================\t\tnull.host\t1\r\n")
    AppendRawZ(@!"i   HOME GOPHER BROWSER (UTILITY:GOPHER.HXP)  -  RFC 1436 Client\t\tnull.host\t1\r\n")
    AppendRawZ(@!"i====================================================================\t\tnull.host\t1\r\n")
    AppendRawZ(@!"i\t\tnull.host\t1\r\n")
    AppendRawZ(@!"iSelect a Gopherhole below (Enter or Click), or press [G] for any URL:\t\tnull.host\t1\r\n")
    AppendRawZ(@!"i\t\tnull.host\t1\r\n")
    AppendRawZ(@!"1Floodgap Systems (Classic Gopher Portal & News)\t\tgopher.floodgap.com\t70\r\n")
    AppendRawZ(@!"7Search Gopherspace via Veronica-2 (Floodgap)\t/v2/vs\tgopher.floodgap.com\t70\r\n")
    AppendRawZ(@!"1SDF Public Access UNIX System Gopherspace\t\tsdf.org\t70\r\n")
    AppendRawZ(@!"1Gopherpedia (Wikipedia over Gopher)\t\tgopherpedia.com\t70\r\n")
    AppendRawZ(@!"7Search Gopherpedia Articles\t/lookup\tgopherpedia.com\t70\r\n")
    AppendRawZ(@!"1Quux.org Gopher Archive\t\tgopher.quux.org\t70\r\n")
    AppendRawZ(@!"1Tilde.club Community Gopherhole\t\ttilde.club\t70\r\n")
    AppendRawZ(@!"i\t\tnull.host\t1\r\n")
    AppendRawZ(@!"i--------------------------------------------------------------------\t\tnull.host\t1\r\n")
    AppendRawZ(@!"iControls: Up/Dn Scroll | Tab Next Link | Enter/Click Open | B Back\t\tnull.host\t1\r\n")
    AppendRawZ(@!"i          G Go-To URL | H Home Portal | R Reload | S Save | Q Quit\t\tnull.host\t1\r\n")
    AppendRawZ(@!"iNote: Binary/Image downloads save safely into ENTRY: quarantine.\t\tnull.host\t1\r\n")
    AppendRawZ(@!".\r\n")

    StrCopyZ(@CurHost(0), @"HOME:PORTAL", 64)
    CurSel(0) = 0
    CurPort = 70
    CurItemType = 49 ' '1'
    CurIsPortal = 1
    ParseGopherMenu()

    If pushHist <> 0 Then
        If HistPos + 1 < MAX_HISTORY Then
            HistPos += 1
            HistMax = HistPos
        End If
        StrCopyZ(@Hist(HistPos).Host(0), @"HOME:PORTAL", 64)
        Hist(HistPos).Sel(0) = 0
        Hist(HistPos).Port = 70
        Hist(HistPos).ItemType = 49
        Hist(HistPos).IsPortal = 1
        Hist(HistPos).ScrollTop = 0
        Hist(HistPos).CurRow = CurLine
    End If

    SetStatus(@"Home Gopher Portal ready. Select a link or press [G] to browse.", MKATTR(COL_LGREEN, COL_BLACK))
    NeedsRedraw = 1
End Sub

' ============================================================================
' Gopher Network Fetch & Streaming Quarantine Download (ENTRY:)
' ============================================================================
Declare Sub RenderScreen()

Sub ShowBusyStatus(ByVal msg As ZString Ptr)
    SetStatus(msg, MKATTR(COL_LCYAN, COL_BLACK))
    RenderScreen()
End Sub

Sub MakeSafeEntryFilename(ByVal sel As UByte Ptr, ByVal itemT As UByte, ByVal outPath As UByte Ptr)
    ' Extract basename after last '/'
    Dim sLen As Integer = StrLenZ(sel)
    Dim lastSlash As Integer = -1
    For i As Integer = 0 To sLen - 1
        If sel[i] = 47 Then lastSlash = i
    Next
    Dim baseStart As Integer = lastSlash + 1
    StrCopyZ(outPath, @"ENTRY:", 64)

    Dim nameLen As Integer = 0
    For i As Integer = baseStart To sLen - 1
        Dim c As UByte = CharUpper(sel[i])
        If (c >= 65 And c <= 90) Or (c >= 48 And c <= 57) Or c = 46 Or c = 95 Or c = 45 Then
            If nameLen < 20 Then
                StrAppendChar(outPath, c, 64)
                nameLen += 1
            End If
        End If
    Next
    If nameLen = 0 Then
        If itemT = 48 Then
            StrAppendZ(outPath, @"GOPHER.TXT", 64)
        ElseIf itemT = 103 Then
            StrAppendZ(outPath, @"GOPHER.GIF", 64)
        Else
            StrAppendZ(outPath, @"GOPHER.BIN", 64)
        End If
    End If
End Sub

Sub DownloadToEntry(ByVal host As UByte Ptr, ByVal port As UShort, ByVal sel As UByte Ptr, ByVal itemT As UByte)
    Dim outPath(0 To 63) As UByte
    MakeSafeEntryFilename(sel, itemT, @outPath(0))

    Dim msg(0 To 127) As UByte
    msg(0) = 0
    StrAppendZ(@msg(0), @"Downloading to ", 128)
    StrAppendZ(@msg(0), Cast(ZString Ptr, @outPath(0)), 128)
    StrAppendZ(@msg(0), @"...", 128)
    ShowBusyStatus(Cast(ZString Ptr, @msg(0)))

    Dim ip As UInteger = SysDnsResolve(Cast(ZString Ptr, host))
    If ip = 0 Then
        SetStatus(@"DNS resolution failed.", MKATTR(COL_LRED, COL_BLACK))
        NeedsRedraw = 1
        Exit Sub
    End If

    Dim sock As Integer = SysTcpOpen(ip, CUInt(port))
    If sock < 0 Then
        SetStatus(@"TCP connection failed.", MKATTR(COL_LRED, COL_BLACK))
        NeedsRedraw = 1
        Exit Sub
    End If

    SendBuf(0) = 0
    StrAppendZ(@SendBuf(0), Cast(ZString Ptr, sel), 250)
    StrAppendZ(@SendBuf(0), @!"\r\n", 256)
    If SysTcpSend(sock, @SendBuf(0), CUInt(StrLenZ(@SendBuf(0)))) <= 0 Then
        SysTcpClose(sock)
        SetStatus(@"Failed sending Gopher selector.", MKATTR(COL_LRED, COL_BLACK))
        NeedsRedraw = 1
        Exit Sub
    End If

    Dim fd As Integer = SysFileOpen(Cast(ZString Ptr, @outPath(0)), 2, 0) ' Mode 2 = Write
    If fd < 0 Then
        SysTcpClose(sock)
        SetStatus(@"Cannot open ENTRY: file for download.", MKATTR(COL_LRED, COL_BLACK))
        NeedsRedraw = 1
        Exit Sub
    End If

    Dim totalBytes As UInteger = 0
    Dim startT As UInteger = SysGetTicks()
    Do
        Dim r As Integer = SysTcpRecv(sock, @RxChunk(0), 1024)
        If r > 0 Then
            If SysFileWrite(fd, @RxChunk(0), CUInt(r)) < 0 Then
                SysFileClose(fd)
                SysTcpClose(sock)
                SetStatus(@"Disk write error saving to ENTRY: (Floor full?).", MKATTR(COL_LRED, COL_BLACK))
                NeedsRedraw = 1
                Exit Sub
            End If
            totalBytes += CUInt(r)
            startT = SysGetTicks()
        ElseIf r < 0 Then
            Exit Do
        Else
            If (SysGetTicks() - startT) > 800 Then Exit Do
            SysYield()
        End If
    Loop

    SysFileClose(fd)
    SysTcpClose(sock)

    msg(0) = 0
    StrAppendZ(@msg(0), @"Saved ", 128)
    StrAppendUInt(@msg(0), totalBytes, 128)
    StrAppendZ(@msg(0), @" bytes into ", 128)
    StrAppendZ(@msg(0), Cast(ZString Ptr, @outPath(0)), 128)
    StrAppendZ(@msg(0), @" (quarantined).", 128)
    SetStatus(Cast(ZString Ptr, @msg(0)), MKATTR(COL_LGREEN, COL_BLACK))
    NeedsRedraw = 1
End Sub

Sub SaveCurrentTextToEntry()
    If PageMode <> PAGE_TEXT Or RawLen <= 0 Then
        SetStatus(@"Press [S] while viewing a text document to save it to ENTRY:.", MKATTR(COL_YELLOW, COL_BLACK))
        NeedsRedraw = 1
        Exit Sub
    End If
    Dim outPath(0 To 63) As UByte
    MakeSafeEntryFilename(@CurSel(0), 48, @outPath(0))
    Dim fd As Integer = SysFileOpen(Cast(ZString Ptr, @outPath(0)), 2, CUInt(RawLen))
    If fd < 0 Then
        SetStatus(@"Failed creating file in ENTRY:.", MKATTR(COL_LRED, COL_BLACK))
        NeedsRedraw = 1
        Exit Sub
    End If
    Dim wr As Integer = SysFileWrite(fd, @RawBuf(0), CUInt(RawLen))
    SysFileClose(fd)
    If wr < 0 Then
        SetStatus(@"Write error saving document to ENTRY:.", MKATTR(COL_LRED, COL_BLACK))
    Else
        Dim msg(0 To 127) As UByte : msg(0) = 0
        StrAppendZ(@msg(0), @"Saved document (", 128)
        StrAppendUInt(@msg(0), CUInt(RawLen), 128)
        StrAppendZ(@msg(0), @" B) to ", 128)
        StrAppendZ(@msg(0), Cast(ZString Ptr, @outPath(0)), 128)
        SetStatus(Cast(ZString Ptr, @msg(0)), MKATTR(COL_LGREEN, COL_BLACK))
    End If
    NeedsRedraw = 1
End Sub

Sub FetchGopher(ByVal host As UByte Ptr, ByVal port As UShort, ByVal sel As UByte Ptr, ByVal itemT As UByte, ByVal pushHist As Integer)
    ' Save scroll state on current history slot before leaving
    If HistPos >= 0 And HistPos < MAX_HISTORY Then
        Hist(HistPos).ScrollTop = TopLine
        Hist(HistPos).CurRow    = CurLine
    End If

    Dim msg(0 To 127) As UByte
    msg(0) = 0
    StrAppendZ(@msg(0), @"Connecting to ", 128)
    StrAppendZ(@msg(0), Cast(ZString Ptr, host), 128)
    StrAppendChar(@msg(0), 58, 128)
    StrAppendUInt(@msg(0), CUInt(port), 128)
    StrAppendZ(@msg(0), @"...", 128)
    ShowBusyStatus(Cast(ZString Ptr, @msg(0)))

    Dim ip As UInteger = SysDnsResolve(Cast(ZString Ptr, host))
    If ip = 0 Then
        SetStatus(@"DNS failed: could not resolve Gopher host.", MKATTR(COL_LRED, COL_BLACK))
        NeedsRedraw = 1
        Exit Sub
    End If

    Dim sock As Integer = SysTcpOpen(ip, CUInt(port))
    If sock < 0 Then
        SetStatus(@"TCP connect failed (host unreachable or port closed).", MKATTR(COL_LRED, COL_BLACK))
        NeedsRedraw = 1
        Exit Sub
    End If

    SendBuf(0) = 0
    StrAppendZ(@SendBuf(0), Cast(ZString Ptr, sel), 250)
    StrAppendZ(@SendBuf(0), @!"\r\n", 256)
    If SysTcpSend(sock, @SendBuf(0), CUInt(StrLenZ(@SendBuf(0)))) <= 0 Then
        SysTcpClose(sock)
        SetStatus(@"TCP send failed.", MKATTR(COL_LRED, COL_BLACK))
        NeedsRedraw = 1
        Exit Sub
    End If

    RawLen = 0
    Dim startT As UInteger = SysGetTicks()
    Do
        Dim r As Integer = SysTcpRecv(sock, @RxChunk(0), 1024)
        If r > 0 Then
            For i As Integer = 0 To r - 1
                If RawLen < (RAW_BUF_MAX - 1) Then
                    RawBuf(RawLen) = RxChunk(i)
                    RawLen += 1
                End If
            Next
            startT = SysGetTicks()
        ElseIf r < 0 Then
            Exit Do
        Else
            If (SysGetTicks() - startT) > 700 Then Exit Do
            SysYield()
        End If
    Loop
    SysTcpClose(sock)
    RawBuf(RawLen) = 0

    If RawLen = 0 Then
        SetStatus(@"Empty response from Gopher server.", MKATTR(COL_YELLOW, COL_BLACK))
        NeedsRedraw = 1
        Exit Sub
    End If

    StrCopyZ(@CurHost(0), Cast(ZString Ptr, host), 64)
    StrCopyZ(@CurSel(0), Cast(ZString Ptr, sel), 128)
    CurPort = port
    CurItemType = itemT
    CurIsPortal = 0

    If itemT = 48 Then ' '0' text file
        ParseTextDocument()
    Else
        ParseGopherMenu()
    End If

    If pushHist <> 0 Then
        If HistPos + 1 < MAX_HISTORY Then
            HistPos += 1
            HistMax = HistPos
        Else
            ' Shift history left
            For i As Integer = 0 To MAX_HISTORY - 2
                Hist(i) = Hist(i + 1)
            Next
            HistPos = MAX_HISTORY - 1
            HistMax = HistPos
        End If
        StrCopyZ(@Hist(HistPos).Host(0), Cast(ZString Ptr, host), 64)
        StrCopyZ(@Hist(HistPos).Sel(0), Cast(ZString Ptr, sel), 128)
        Hist(HistPos).Port      = port
        Hist(HistPos).ItemType  = itemT
        Hist(HistPos).IsPortal  = 0
        Hist(HistPos).ScrollTop = TopLine
        Hist(HistPos).CurRow    = CurLine
    End If

    msg(0) = 0
    StrAppendZ(@msg(0), @"Loaded ", 128)
    StrAppendUInt(@msg(0), CUInt(RawLen), 128)
    StrAppendZ(@msg(0), @" B (", 128)
    StrAppendUInt(@msg(0), CUInt(LineCount), 128)
    StrAppendZ(@msg(0), @" lines).", 128)
    If PageMode = PAGE_TEXT Then StrAppendZ(@msg(0), @" Press [S] to save to ENTRY:.", 128)
    SetStatus(Cast(ZString Ptr, @msg(0)), MKATTR(COL_LGREEN, COL_BLACK))
    NeedsRedraw = 1
End Sub

Sub NavigateHistory(ByVal delta As Integer)
    Dim target As Integer = HistPos + delta
    If target < 0 Or target > HistMax Then
        SetStatus(@"No more history in that direction.", MKATTR(COL_YELLOW, COL_BLACK))
        NeedsRedraw = 1
        Exit Sub
    End If
    Hist(HistPos).ScrollTop = TopLine
    Hist(HistPos).CurRow    = CurLine
    HistPos = target

    If Hist(HistPos).IsPortal <> 0 Then
        LoadHomePortal(0)
    Else
        FetchGopher(@Hist(HistPos).Host(0), Hist(HistPos).Port, @Hist(HistPos).Sel(0), Hist(HistPos).ItemType, 0)
    End If
    TopLine = Hist(HistPos).ScrollTop
    CurLine = Hist(HistPos).CurRow
    NeedsRedraw = 1
End Sub

Sub ParseAndGoUrl(ByVal rawUrl As UByte Ptr)
    ' Accepts: host, host:port, host/selector, or gopher://host[:port][/type/selector]
    Dim p As Integer = 0
    Dim uLen As Integer = StrLenZ(rawUrl)
    While p < uLen And rawUrl[p] = 32 : p += 1 : Wend
    If p >= uLen Then Exit Sub

    ' Strip optional "gopher://" prefix
    If (uLen - p) >= 9 Then
        If CharUpper(rawUrl[p]) = 71 And CharUpper(rawUrl[p + 1]) = 79 And rawUrl[p + 6] = 58 And rawUrl[p + 7] = 47 And rawUrl[p + 8] = 47 Then
            p += 9
        End If
    End If

    Dim hostOut(0 To 63) As UByte
    Dim hLen As Integer = 0
    While p < uLen And rawUrl[p] <> 58 And rawUrl[p] <> 47 And rawUrl[p] <> 32 And hLen < 62
        hostOut(hLen) = rawUrl[p]
        hLen += 1
        p += 1
    Wend
    hostOut(hLen) = 0
    If hLen = 0 Then Exit Sub

    Dim portOut As UShort = 70
    If p < uLen And rawUrl[p] = 58 Then ' ':'
        p += 1
        Dim pStart As Integer = p
        While p < uLen And rawUrl[p] >= 48 And rawUrl[p] <= 57 : p += 1 : Wend
        portOut = ParseUShort(@rawUrl[pStart], p - pStart, 70)
    End If

    Dim itemT As UByte = 49 ' '1'
    Dim selOut(0 To 127) As UByte
    selOut(0) = 0
    If p < uLen And rawUrl[p] = 47 Then ' '/'
        ' Check for "/0/..." or "/1/..." type prefix
        If (p + 2) < uLen And rawUrl[p + 2] = 47 And (rawUrl[p + 1] = 48 Or rawUrl[p + 1] = 49 Or rawUrl[p + 1] = 55) Then
            itemT = rawUrl[p + 1]
            p += 2
        End If
        StrCopySlice(@selOut(0), @rawUrl[p], uLen - p, 128)
    End If

    FetchGopher(@hostOut(0), portOut, @selOut(0), itemT, 1)
End Sub

Sub ActivateLine(ByVal idx As Integer)
    If PageMode <> PAGE_MENU Or idx < 0 Or idx >= LineCount Then Exit Sub
    Dim t As UByte = Lines(idx).ItemType
    If IsSelectableType(t) = 0 Then Exit Sub

    Dim hostTmp(0 To 63) As UByte
    Dim selTmp(0 To 127) As UByte
    StrCopySlice(@hostTmp(0), @RawBuf(Lines(idx).HostOff), Lines(idx).HostLen, 64)
    StrCopySlice(@selTmp(0),  @RawBuf(Lines(idx).SelOff),  Lines(idx).SelLen,  128)
    Dim prt As UShort = Lines(idx).Port

    If t = 49 Or t = 48 Then ' '1' menu or '0' text
        FetchGopher(@hostTmp(0), prt, @selTmp(0), t, 1)
    ElseIf t = 55 Then ' '7' Gopher Search
        StrCopyZ(@SearchHost(0), Cast(ZString Ptr, @hostTmp(0)), 64)
        StrCopyZ(@SearchSel(0),  Cast(ZString Ptr, @selTmp(0)), 128)
        SearchPort = prt
        PromptMode = PROMPT_SEARCH
        PromptBuf(0) = 0
        PromptLen = 0
        NeedsRedraw = 1
    ElseIf t = 104 Then ' 'h' HTML link
        Dim msg(0 To 127) As UByte : msg(0) = 0
        StrAppendZ(@msg(0), @"External web link (not Gopher): ", 128)
        StrAppendZ(@msg(0), Cast(ZString Ptr, @selTmp(0)), 128)
        SetStatus(Cast(ZString Ptr, @msg(0)), MKATTR(COL_YELLOW, COL_BLACK))
        NeedsRedraw = 1
    Else
        ' Binary / Image / Archive / Audio -> ENTRY: quarantine
        DownloadToEntry(@hostTmp(0), prt, @selTmp(0), t)
    End If
End Sub

' ============================================================================
' Viewport & Full-Screen Text Renderer
' ============================================================================
Sub EnsureVisible()
    If LineCount <= 0 Then
        TopLine = 0 : CurLine = 0 : Exit Sub
    End If
    If CurLine < 0 Then CurLine = 0
    If CurLine >= LineCount Then CurLine = LineCount - 1
    If CurLine < TopLine Then TopLine = CurLine
    If CurLine >= TopLine + ViewRows Then TopLine = CurLine - ViewRows + 1
    Dim maxTop As Integer = LineCount - ViewRows
    If maxTop < 0 Then maxTop = 0
    If TopLine > maxTop Then TopLine = maxTop
    If TopLine < 0 Then TopLine = 0
End Sub

Sub RenderScreen()
    EnsureVisible()

    Dim barAttr  As UByte = MKATTR(COL_WHITE, COL_BLUE)
    Dim bgAttr   As UByte = MKATTR(COL_LGRAY, COL_BLACK)
    Dim infoAttr As UByte = MKATTR(COL_LGRAY, COL_BLACK)
    Dim dirAttr  As UByte = MKATTR(COL_LCYAN, COL_BLACK)
    Dim txtAttr  As UByte = MKATTR(COL_LGREEN, COL_BLACK)
    Dim srchAttr As UByte = MKATTR(COL_YELLOW, COL_BLACK)
    Dim binAttr  As UByte = MKATTR(COL_MAGENTA, COL_BLACK)
    Dim errAttr  As UByte = MKATTR(COL_LRED, COL_BLACK)
    Dim selAttr  As UByte = MKATTR(COL_BLACK, COL_CYAN)
    Dim dimAttr  As UByte = MKATTR(COL_DGRAY, COL_BLACK)

    ' Row 0: Header Bar
    ScrFillRow(0, 32, barAttr)
    ScrWriteAt(0, 1, @"GOPHER | ", barAttr)
    Dim locBuf(0 To 95) As UByte : locBuf(0) = 0
    StrAppendZ(@locBuf(0), Cast(ZString Ptr, @CurHost(0)), 96)
    If CurIsPortal = 0 Then
        If CurPort <> 70 Then
            StrAppendChar(@locBuf(0), 58, 96)
            StrAppendUInt(@locBuf(0), CUInt(CurPort), 96)
        End If
        If CurSel(0) <> 0 Then
            If CurSel(0) <> 47 Then StrAppendChar(@locBuf(0), 47, 96)
            StrAppendZ(@locBuf(0), Cast(ZString Ptr, @CurSel(0)), 96)
        End If
    End If
    ScrWriteAt(0, 10, Cast(ZString Ptr, @locBuf(0)), barAttr)

    Dim posTag(0 To 23) As UByte : posTag(0) = 0
    If PageMode = PAGE_TEXT Then
        StrAppendZ(@posTag(0), @"[TXT] ", 24)
    Else
        StrAppendZ(@posTag(0), @"[DIR] ", 24)
    End If
    StrAppendUInt(@posTag(0), CUInt(CurLine + 1), 24)
    StrAppendChar(@posTag(0), 47, 24)
    StrAppendUInt(@posTag(0), CUInt(LineCount), 24)
    Dim tagLen As Integer = StrLenZ(@posTag(0))
    ScrWriteAt(0, ConCols - tagLen - 1, Cast(ZString Ptr, @posTag(0)), barAttr)

    ' Rows 1 .. ConRows - 3: Content Viewport
    For v As Integer = 0 To ViewRows - 1
        Dim sRow As Integer = 1 + v
        Dim lIdx As Integer = TopLine + v
        ScrFillRow(sRow, 32, bgAttr)
        If lIdx >= LineCount Then
            ScrPutCh(sRow, 1, 126, dimAttr)
            Continue For
        End If

        If PageMode = PAGE_TEXT Then
            ScrWriteSlice(sRow, 1, @RawBuf(Lines(lIdx).DispOff), Lines(lIdx).DispLen, infoAttr)
        Else
            Dim t As UByte = Lines(lIdx).ItemType
            Dim isCur As Integer = IIf(lIdx = CurLine, 1, 0)
            Dim rowAttr As UByte = infoAttr
            Dim badge As ZString Ptr = @"      "

            If t = 49 Then
                badge = @"[DIR] " : rowAttr = dirAttr
            ElseIf t = 48 Then
                badge = @"[TXT] " : rowAttr = txtAttr
            ElseIf t = 55 Then
                badge = @"[SRCH]" : rowAttr = srchAttr
            ElseIf t = 104 Then
                badge = @"[WEB] " : rowAttr = dimAttr
            ElseIf t = 51 Then
                badge = @"[ERR] " : rowAttr = errAttr
            ElseIf t = 105 Then
                badge = @"      " : rowAttr = infoAttr
            Else
                badge = @"[BIN] " : rowAttr = binAttr
            End If

            If isCur <> 0 Then
                ScrFillRow(sRow, 32, selAttr)
                rowAttr = selAttr
            End If
            ScrWriteAt(sRow, 1, badge, rowAttr)
            ScrWriteSlice(sRow, 8, @RawBuf(Lines(lIdx).DispOff), Lines(lIdx).DispLen, rowAttr)
        End If
    Next

    ' Row ConRows - 2: Status or Inline Prompt Bar
    Dim statRow As Integer = ConRows - 2
    If PromptMode <> PROMPT_NONE Then
        Dim pAttr As UByte = MKATTR(COL_WHITE, COL_CYAN)
        ScrFillRow(statRow, 32, pAttr)
        If PromptMode = PROMPT_GOTO Then
            ScrWriteAt(statRow, 1, @"Go to Gopher URL: ", pAttr)
            ScrWriteAt(statRow, 19, Cast(ZString Ptr, @PromptBuf(0)), MKATTR(COL_YELLOW, COL_CYAN))
            SysSetCursor(statRow, 19 + PromptLen)
        Else
            ScrWriteAt(statRow, 1, @"Search Query: ", pAttr)
            ScrWriteAt(statRow, 15, Cast(ZString Ptr, @PromptBuf(0)), MKATTR(COL_YELLOW, COL_CYAN))
            SysSetCursor(statRow, 15 + PromptLen)
        End If
    Else
        ScrFillRow(statRow, 32, MKATTR(COL_LGRAY, COL_BLACK))
        ScrWriteAt(statRow, 1, Cast(ZString Ptr, @StatusMsg(0)), StatusAttr)
        SysSetCursor(ConRows - 1, ConCols - 1)
    End If

    ' Row ConRows - 1: Bottom Action Bar
    Dim botRow As Integer = ConRows - 1
    ScrFillRow(botRow, 32, barAttr)
    ScrWriteAt(botRow, 1, @"[B]Back [F]Fwd [H]Home [G]Go [Tab]Link [R]Reload [S]Save [Q]Quit", barAttr)

    ' Subtle mouse cursor inversion in text mode
    If MouseHas <> 0 And MouseRow >= 0 And MouseRow < ConRows And MouseCol >= 0 And MouseCol < ConCols Then
        Dim off As Integer = (MouseRow * ConCols) + MouseCol
        Dim cell As UShort = ScreenBuf(off)
        Dim ch As UByte = CUByte(cell And &hFF)
        Dim at As UByte = CUByte((cell Shr 8) And &hFF)
        Dim inv As UByte = ((at And &h0F) Shl 4) Or ((at Shr 4) And &h0F)
        ScreenBuf(off) = (CUShort(inv) Shl 8) Or ch
    End If

    SysBlitScreen(@ScreenBuf(0), CUInt(ConCols * ConRows))
    NeedsRedraw = 0
End Sub

' ============================================================================
' Input Handlers (Keyboard + Mouse)
' ============================================================================
Sub JumpNextLink()
    If PageMode <> PAGE_MENU Or LineCount <= 0 Then Exit Sub
    For stepN As Integer = 1 To LineCount
        Dim idx As Integer = (CurLine + stepN) Mod LineCount
        If IsSelectableType(Lines(idx).ItemType) <> 0 Then
            CurLine = idx
            NeedsRedraw = 1
            Exit Sub
        End If
    Next
End Sub

Sub HandleMouseClick(ByVal col As Integer, ByVal row As Integer, ByVal btn As UInteger)
    If PromptMode <> PROMPT_NONE Then Exit Sub
    ' Right-click = Back
    If (btn And 2) <> 0 Then
        NavigateHistory(-1)
        Exit Sub
    End If
    ' Left-click on bottom bar buttons
    If row = ConRows - 1 Then
        If col >= 1 And col <= 7 Then NavigateHistory(-1)
        If col >= 9 And col <= 14 Then NavigateHistory(1)
        If col >= 16 And col <= 22 Then LoadHomePortal(1)
        If col >= 24 And col <= 28 Then PromptMode = PROMPT_GOTO : PromptBuf(0) = 0 : PromptLen = 0 : NeedsRedraw = 1
        If col >= 40 And col <= 48 Then
            If CurIsPortal <> 0 Then LoadHomePortal(0) Else FetchGopher(@CurHost(0), CurPort, @CurSel(0), CurItemType, 0)
        End If
        If col >= 50 And col <= 56 Then SaveCurrentTextToEntry()
        If col >= 58 And col <= 64 Then AppQuit = 1
        Exit Sub
    End If
    ' Left-click on viewport row
    If row >= 1 And row <= ViewRows Then
        Dim lIdx As Integer = TopLine + (row - 1)
        If lIdx >= 0 And lIdx < LineCount Then
            CurLine = lIdx
            NeedsRedraw = 1
            If PageMode = PAGE_MENU And IsSelectableType(Lines(lIdx).ItemType) <> 0 Then
                ActivateLine(lIdx)
            End If
        End If
    End If
End Sub

Sub HandleKey(ByVal k As UByte)
    If PromptMode <> PROMPT_NONE Then
        If k = 27 Then
            PromptMode = PROMPT_NONE : NeedsRedraw = 1
        ElseIf k = 8 Then
            If PromptLen > 0 Then
                PromptLen -= 1
                PromptBuf(PromptLen) = 0
                NeedsRedraw = 1
            End If
        ElseIf k = 10 Then
            Dim modeSaved As UByte = PromptMode
            PromptMode = PROMPT_NONE
            NeedsRedraw = 1
            If modeSaved = PROMPT_GOTO Then
                ParseAndGoUrl(@PromptBuf(0))
            ElseIf modeSaved = PROMPT_SEARCH Then
                Dim qSel(0 To 127) As UByte : qSel(0) = 0
                StrAppendZ(@qSel(0), Cast(ZString Ptr, @SearchSel(0)), 128)
                StrAppendChar(@qSel(0), 9, 128) ' TAB + query per RFC 1436
                StrAppendZ(@qSel(0), Cast(ZString Ptr, @PromptBuf(0)), 128)
                FetchGopher(@SearchHost(0), SearchPort, @qSel(0), 49, 1)
            End If
        ElseIf k >= 32 And k <= 126 And PromptLen < 90 Then
            PromptBuf(PromptLen) = k
            PromptLen += 1
            PromptBuf(PromptLen) = 0
            NeedsRedraw = 1
        End If
        Exit Sub
    End If

    If k = 113 Or k = 81 Or k = 27 Or k = 17 Then ' q/Q/Esc/Ctrl+Q
        AppQuit = 1
    ElseIf k = KEY_UP Then
        If PageMode = PAGE_TEXT Then
            If TopLine > 0 Then TopLine -= 1 : CurLine = TopLine : NeedsRedraw = 1
        Else
            If CurLine > 0 Then CurLine -= 1 : NeedsRedraw = 1
        End If
    ElseIf k = KEY_DOWN Then
        If PageMode = PAGE_TEXT Then
            If TopLine + ViewRows < LineCount Then TopLine += 1 : CurLine = TopLine : NeedsRedraw = 1
        Else
            If CurLine + 1 < LineCount Then CurLine += 1 : NeedsRedraw = 1
        End If
    ElseIf k = KEY_PGUP Then
        CurLine -= ViewRows
        If CurLine < 0 Then CurLine = 0
        TopLine -= ViewRows
        If TopLine < 0 Then TopLine = 0
        NeedsRedraw = 1
    ElseIf k = KEY_PGDN Then
        CurLine += ViewRows
        If CurLine >= LineCount Then CurLine = LineCount - 1
        TopLine += ViewRows
        NeedsRedraw = 1
    ElseIf k = KEY_HOME Then
        CurLine = 0 : TopLine = 0 : NeedsRedraw = 1
    ElseIf k = KEY_END Then
        CurLine = LineCount - 1 : NeedsRedraw = 1
    ElseIf k = 9 Then ' Tab -> jump to next selectable link
        JumpNextLink()
    ElseIf k = 10 Or k = KEY_RIGHT Then ' Enter / Right -> open
        ActivateLine(CurLine)
    ElseIf k = 8 Or k = 98 Or k = 66 Or k = KEY_LEFT Then ' Backspace / B / Left -> Back
        NavigateHistory(-1)
    ElseIf k = 102 Or k = 70 Then ' f / F -> Forward
        NavigateHistory(1)
    ElseIf k = 104 Or k = 72 Then ' h / H -> Home Portal
        LoadHomePortal(1)
    ElseIf k = 103 Or k = 71 Then ' g / G -> Go to URL
        PromptMode = PROMPT_GOTO : PromptBuf(0) = 0 : PromptLen = 0 : NeedsRedraw = 1
    ElseIf k = 114 Or k = 82 Then ' r / R -> Reload
        If CurIsPortal <> 0 Then LoadHomePortal(0) Else FetchGopher(@CurHost(0), CurPort, @CurSel(0), CurItemType, 0)
    ElseIf k = 115 Or k = 83 Then ' s / S -> Save text doc to ENTRY:
        SaveCurrentTextToEntry()
    End If
End Sub

' ============================================================================
' Entry Point
' ============================================================================
Sub hxp_main cdecl Alias "hxp_main" ()
    Dim cInfo As UInteger = SysGetConsoleInfo()
    ConCols = CInt(cInfo And &hFF)
    ConRows = CInt((cInfo Shr 8) And &hFF)
    If ConCols < 80 Or ConCols > MAX_COLS Then ConCols = 80
    If ConRows < 25 Or ConRows > MAX_ROWS Then ConRows = 25
    ViewRows = ConRows - 3

    HistPos = -1
    HistMax = -1
    PromptMode = PROMPT_NONE
    PrevButtons = 0
    MouseHas = 0
    AppQuit = 0

    Dim argLen As Integer = SysGetArgs(@ArgBuf(0), 127)
    If argLen > 0 Then
        LoadHomePortal(1)
        ParseAndGoUrl(@ArgBuf(0))
    Else
        LoadHomePortal(1)
    End If

    RenderScreen()

    Do While AppQuit = 0
        Dim ms As HxpMouseState
        If SysGetMouse(@ms) > 0 Then
            MouseHas = 1
            If ms.X <> MouseCol Or ms.Y <> MouseRow Then
                MouseCol = ms.X
                MouseRow = ms.Y
                NeedsRedraw = 1
            End If
            Dim newPress As UInteger = ms.Buttons And (Not PrevButtons)
            If (newPress And 3) <> 0 Then
                HandleMouseClick(MouseCol, MouseRow, newPress)
            End If
            PrevButtons = ms.Buttons
        End If

        Dim k As UByte = SysGetKey()
        While k <> 0
            HandleKey(k)
            If AppQuit <> 0 Then Exit While
            k = SysGetKey()
        Wend

        If NeedsRedraw <> 0 Then
            RenderScreen()
        Else
            SysYield()
        End If
    Loop

    SysExit(0)
End Sub
