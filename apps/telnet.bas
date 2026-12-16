' ============================================================================
' UTILITY:TELNET.HXP - TrueColor ANSI/VT100 Telnet Client (80x25 & 128x48)
' Freestanding 32-bit FreeBASIC (Zero libc, Zero libfb, Pure INT 0x80 ABI)
' Usage: TELNET <host|ip> [port]  (default port 23, Ctrl+Q disconnects)
' ============================================================================

#define MAX_CON_COLS         128
#define MAX_CON_ROWS         48
#define MAX_CON_CELLS        6144

' INT 0x80 Syscall Numbers
#define SYS_EXIT             0
#define SYS_GET_TICKS        4
#define SYS_GET_KEY          5
#define SYS_YIELD            6
#define SYS_GET_ARGS         12
#define SYS_SET_CURSOR       13
#define SYS_GET_CONSOLE_INFO 17
#define SYS_TCP_OPEN         25
#define SYS_TCP_SEND         26
#define SYS_TCP_RECV         27
#define SYS_TCP_CLOSE        28
#define SYS_DNS_RESOLVE      29
#define SYS_BLIT_TRUECOLOR   33

' Extended Keyboard Tokens
#define KEY_ARROW_UP         &h83
#define KEY_ARROW_DOWN       &h84
#define KEY_ARROW_LEFT       &h85
#define KEY_ARROW_RIGHT      &h86
#define KEY_HOME             &h87
#define KEY_END              &h88
#define KEY_DELETE           &h89
#define KEY_PGUP             &h8A
#define KEY_PGDN             &h8B

' Cell Style Flags (matches kernel HxpTermCell)
#define FLG_BOLD             &h01
#define FLG_ITALIC           &h02
#define FLG_UNDERLINE        &h04
#define FLG_REVERSE          &h08

' Telnet Protocol Constants
#define TEL_IAC              255
#define TEL_DONT             254
#define TEL_DO               253
#define TEL_WONT             252
#define TEL_WILL             251
#define TEL_SB               250
#define TEL_SE               240
#define OPT_ECHO             1
#define OPT_SGA              3
#define OPT_TTYPE            24
#define OPT_NAWS             31

' Parser States
#define ST_TEXT              0
#define ST_ESC               1
#define ST_CSI               2
#define ST_OSC               3
#define ST_IAC               4
#define ST_IAC_OPT           5
#define ST_IAC_SB            6
#define ST_IAC_SB_IAC        7
#define ST_ESC_SKIP1         8
#define ST_OSC_ESC           9

#define DEF_FG_RGB           &h00AAAAAA
#define DEF_BG_RGB           &h00000000

Declare Function hxp_syscall3 cdecl Alias "hxp_syscall3" ( _
    ByVal num As UInteger, _
    ByVal a1 As UInteger, _
    ByVal a2 As UInteger, _
    ByVal a3 As UInteger _
) As Integer

Type HxpTermCell Field = 1
    Ch    As UByte
    Flags As UByte
    Pad0  As UShort
    FgRgb As UInteger
    BgRgb As UInteger
End Type

' ============================================================================
' Static Buffers (.bss — 0 bytes on disk)
' ============================================================================
Dim Shared TermCells(0 To MAX_CON_CELLS - 1) As HxpTermCell
Dim Shared ArgBuf(0 To 79) As UByte
Dim Shared HostBuf(0 To 63) As UByte
Dim Shared RxBuf(0 To 511) As UByte
Dim Shared TxBuf(0 To 63) As UByte
Dim Shared CsiParams(0 To 15) As Integer
Dim Shared SbBuf(0 To 31) As UByte

Dim Shared ConCols As Integer
Dim Shared ConRows As Integer
Dim Shared CurRow As Integer
Dim Shared CurCol As Integer
Dim Shared SavedRow As Integer
Dim Shared SavedCol As Integer

Dim Shared CurFg As UInteger
Dim Shared CurBg As UInteger
Dim Shared CurFlags As UByte
Dim Shared CurFgIdx As Integer
Dim Shared CursorHidden As UByte
Dim Shared Utf8Remain As Integer
Dim Shared Utf8Cp As UInteger
Dim Shared TermDirty As UByte

Dim Shared ParseState As Integer
Dim Shared IacCmd As UByte
Dim Shared CsiCount As Integer
Dim Shared CsiCurVal As Integer
Dim Shared CsiHasVal As Integer
Dim Shared CsiPriv As UByte
Dim Shared SbLen As Integer

Dim Shared SockId As Integer
Dim Shared RemoteEcho As UByte

' Standard 16 ANSI colors (0..7 normal, 8..15 bright)
Dim Shared Ansi16(0 To 15) As UInteger = { _
    &h00000000, &h00AA0000, &h0000AA00, &h00AA5500, _
    &h000000AA, &h00AA00AA, &h0000AAAA, &h00AAAAAA, _
    &h00555555, &h00FF5555, &h0055FF55, &h00FFFF55, _
    &h005555FF, &h00FF55FF, &h0055FFFF, &h00FFFFFF  _
}

' ============================================================================
' INT 0x80 Wrappers
' ============================================================================
Sub SysExit(ByVal code As Integer)
    hxp_syscall3(SYS_EXIT, CUInt(code), 0, 0)
End Sub

Function SysGetKey() As UByte
    Return CUByte(hxp_syscall3(SYS_GET_KEY, 0, 0, 0) And &hFF)
End Function

Sub SysYield()
    hxp_syscall3(SYS_YIELD, 0, 0, 0)
End Sub

Sub SysSetCursor(ByVal r As Integer, ByVal c As Integer)
    hxp_syscall3(SYS_SET_CURSOR, CUInt(r), CUInt(c), 0)
End Sub

Sub SysBlitTrueColor()
    SysSetCursor(CurRow, CurCol)
    hxp_syscall3(SYS_BLIT_TRUECOLOR, Cast(UInteger, @TermCells(0)), CUInt(ConCols * ConRows), CUInt(CursorHidden))
    TermDirty = 0
End Sub

Sub RefreshConsoleSize()
    Dim info As UInteger = CUInt(hxp_syscall3(SYS_GET_CONSOLE_INFO, 0, 0, 0))
    Dim c As Integer = CInt(info And &hFF)
    Dim r As Integer = CInt((info Shr 8) And &hFF)
    If c < 40 Or c > MAX_CON_COLS Then c = 80
    If r < 10 Or r > MAX_CON_ROWS Then r = 25
    ConCols = c
    ConRows = r
End Sub

Function TcpSendBytes(ByVal buf As UByte Ptr, ByVal length As Integer) As Integer
    If SockId < 0 Or length <= 0 Then Return -1
    Return hxp_syscall3(SYS_TCP_SEND, CUInt(SockId), Cast(UInteger, buf), CUInt(length))
End Function

' ============================================================================
' Color & Terminal Grid Helpers
' ============================================================================
Function Ansi256ToRgb(ByVal idx As Integer) As UInteger
    If idx < 0 Then idx = 0
    If idx > 255 Then idx = 255
    If idx < 16 Then Return Ansi16(idx)
    If idx >= 232 Then
        Dim v As UInteger = CUInt(8 + ((idx - 232) * 10))
        Return (v Shl 16) Or (v Shl 8) Or v
    End If
    Dim n As Integer = idx - 16
    Dim r6 As Integer = n \ 36
    Dim g6 As Integer = (n Mod 36) \ 6
    Dim b6 As Integer = n Mod 6
    Dim rv As UInteger = IIf(r6 = 0, 0, CUInt(55 + (r6 * 40)))
    Dim gv As UInteger = IIf(g6 = 0, 0, CUInt(55 + (g6 * 40)))
    Dim bv As UInteger = IIf(b6 = 0, 0, CUInt(55 + (b6 * 40)))
    Return (rv Shl 16) Or (gv Shl 8) Or bv
End Function

Sub Term_ClearRange(ByVal startCell As Integer, ByVal endCell As Integer)
    Dim total As Integer = ConCols * ConRows
    If startCell < 0 Then startCell = 0
    If endCell >= total Then endCell = total - 1
    For i As Integer = startCell To endCell
        TermCells(i).Ch    = 32
        TermCells(i).Flags = 0
        TermCells(i).Pad0  = 0
        TermCells(i).FgRgb = CurFg
        TermCells(i).BgRgb = CurBg
    Next
    TermDirty = 1
End Sub

Sub Term_ClearAll()
    Term_ClearRange(0, (ConCols * ConRows) - 1)
    CurRow = 0
    CurCol = 0
End Sub

Sub Term_ScrollUp()
    Dim total As Integer = ConCols * ConRows
    For i As Integer = 0 To total - ConCols - 1
        TermCells(i) = TermCells(i + ConCols)
    Next
    Term_ClearRange(total - ConCols, total - 1)
End Sub

Sub Term_NewLine()
    CurRow += 1
    If CurRow >= ConRows Then
        CurRow = ConRows - 1
        Term_ScrollUp()
    End If
    TermDirty = 1
End Sub

Sub Term_PutChar(ByVal ch As UByte)
    If ch = 13 Then
        CurCol = 0
        TermDirty = 1
        Exit Sub
    ElseIf ch = 10 Then
        Term_NewLine()
        Exit Sub
    ElseIf ch = 8 Then
        If CurCol > 0 Then CurCol -= 1
        TermDirty = 1
        Exit Sub
    ElseIf ch = 9 Then
        Dim nextTab As Integer = ((CurCol \ 8) + 1) * 8
        If nextTab >= ConCols Then nextTab = ConCols - 1
        While CurCol < nextTab
            Dim idx As Integer = (CurRow * ConCols) + CurCol
            TermCells(idx).Ch    = 32
            TermCells(idx).Flags = CurFlags
            TermCells(idx).FgRgb = CurFg
            TermCells(idx).BgRgb = CurBg
            CurCol += 1
        Wend
        TermDirty = 1
        Exit Sub
    ElseIf ch < 32 Then
        Exit Sub
    End If

    If CurCol >= ConCols Then
        CurCol = 0
        Term_NewLine()
    End If

    Dim idx As Integer = (CurRow * ConCols) + CurCol
    TermCells(idx).Ch    = ch
    TermCells(idx).Flags = CurFlags
    TermCells(idx).Pad0  = 0
    TermCells(idx).FgRgb = CurFg
    TermCells(idx).BgRgb = CurBg

    CurCol += 1
    If CurCol >= ConCols Then
        CurCol = 0
        Term_NewLine()
    End If
    TermDirty = 1
End Sub

Sub Term_Print(ByVal s As ZString Ptr)
    Dim p As UByte Ptr = Cast(UByte Ptr, s)
    Dim i As Integer = 0
    While p[i] <> 0
        If p[i] = 10 Then CurCol = 0
        Term_PutChar(p[i])
        i += 1
    Wend
End Sub

Sub Term_PrintUInt(ByVal num As UInteger)
    Dim digits(0 To 11) As UByte
    Dim cnt As Integer = 0
    If num = 0 Then
        digits(0) = 48 : cnt = 1
    Else
        While num > 0
            digits(cnt) = CUByte((num Mod 10) + 48)
            num = num \ 10
            cnt += 1
        Wend
    End If
    For i As Integer = cnt - 1 To 0 Step -1
        Term_PutChar(digits(i))
    Next
End Sub

' ============================================================================
' ANSI / VT100 SGR & CSI Handler
' ============================================================================

Function UnicodeToCp437(ByVal cp As UInteger) As UByte
    If cp < 128 Then Return CUByte(cp)
    Select Case cp
        Case &h00A0 : Return 32
        Case &h00B7, &h2022 : Return &hFA
        Case &h2013, &h2014 : Return 45
        Case &h2018, &h2019 : Return 39
        Case &h201C, &h201D : Return 34
        Case &h2190 : Return &h1B
        Case &h2191 : Return &h18
        Case &h2192 : Return &h1A
        Case &h2193 : Return &h19
        Case &h2194 : Return &h1D
        ' Box Drawing (single, heavy, double, mixed)
        Case &h2500, &h2501 : Return &hC4
        Case &h2502, &h2503 : Return &hB3
        Case &h250C, &h250F : Return &hDA
        Case &h2510, &h2513 : Return &hBF
        Case &h2514, &h2517 : Return &hC0
        Case &h2518, &h251B : Return &hD9
        Case &h251C, &h2523 : Return &hC3
        Case &h2524, &h252B : Return &hB4
        Case &h252C, &h2533 : Return &hC2
        Case &h2534, &h253B : Return &hC1
        Case &h253C, &h254B : Return &hC5
        Case &h2550 : Return &hCD
        Case &h2551 : Return &hBA
        Case &h2552 : Return &hD5
        Case &h2553 : Return &hD6
        Case &h2554 : Return &hC9
        Case &h2555 : Return &hB8
        Case &h2556 : Return &hB7
        Case &h2557 : Return &hBB
        Case &h2558 : Return &hD4
        Case &h2559 : Return &hD3
        Case &h255A : Return &hC8
        Case &h255B : Return &hBE
        Case &h255C : Return &hBD
        Case &h255D : Return &hBC
        Case &h255E : Return &hC6
        Case &h255F : Return &hC7
        Case &h2560 : Return &hCC
        Case &h2561 : Return &hB5
        Case &h2562 : Return &hB6
        Case &h2563 : Return &hB9
        Case &h2564 : Return &hD1
        Case &h2565 : Return &hD2
        Case &h2566 : Return &hCB
        Case &h2567 : Return &hCF
        Case &h2568 : Return &hD0
        Case &h2569 : Return &hCA
        Case &h256A : Return &hD8
        Case &h256B : Return &hD7
        Case &h256C : Return &hCE
        ' Block Elements & Shades
        Case &h2580 : Return &hDF
        Case &h2581 To &h2585 : Return &hDC
        Case &h2586 To &h2588 : Return &hDB
        Case &h2589 To &h258F : Return &hDD
        Case &h2590 : Return &hDE
        Case &h2591 : Return &hB0
        Case &h2592 : Return &hB1
        Case &h2593 : Return &hB2
        Case &h25A0, &h25AA : Return &hFE
        Case Else : Return 63
    End Select
End Function

Sub Term_ApplySgr()
    If CsiCount = 0 Then
        CurFg = DEF_FG_RGB
        CurBg = DEF_BG_RGB
        CurFlags = 0
        CurFgIdx = -1
        Exit Sub
    End If

    Dim i As Integer = 0
    While i < CsiCount
        Dim p As Integer = CsiParams(i)
        If p = 0 Then
            CurFg = DEF_FG_RGB
            CurBg = DEF_BG_RGB
            CurFlags = 0
            CurFgIdx = -1
        ElseIf p = 1 Then
            CurFlags = CurFlags Or FLG_BOLD
            If CurFgIdx >= 0 And CurFgIdx <= 7 Then CurFg = Ansi16(CurFgIdx + 8)
        ElseIf p = 3 Then
            CurFlags = CurFlags Or FLG_ITALIC
        ElseIf p = 4 Then
            CurFlags = CurFlags Or FLG_UNDERLINE
        ElseIf p = 7 Then
            CurFlags = CurFlags Or FLG_REVERSE
        ElseIf p = 22 Then
            CurFlags = CurFlags And (Not FLG_BOLD)
            If CurFgIdx >= 0 And CurFgIdx <= 7 Then CurFg = Ansi16(CurFgIdx)
        ElseIf p = 23 Then
            CurFlags = CurFlags And (Not FLG_ITALIC)
        ElseIf p = 24 Then
            CurFlags = CurFlags And (Not FLG_UNDERLINE)
        ElseIf p = 27 Then
            CurFlags = CurFlags And (Not FLG_REVERSE)
        ElseIf p >= 30 And p <= 37 Then
            CurFgIdx = p - 30
            Dim cIdx As Integer = CurFgIdx
            If (CurFlags And FLG_BOLD) <> 0 Then cIdx += 8
            CurFg = Ansi16(cIdx)
        ElseIf p = 39 Then
            CurFg = DEF_FG_RGB
            CurFgIdx = -1
        ElseIf p >= 40 And p <= 47 Then
            CurBg = Ansi16(p - 40)
        ElseIf p = 49 Then
            CurBg = DEF_BG_RGB
        ElseIf p >= 90 And p <= 97 Then
            CurFgIdx = -1
            CurFg = Ansi16(8 + (p - 90))
        ElseIf p >= 100 And p <= 107 Then
            CurBg = Ansi16(8 + (p - 100))
        ElseIf p = 38 Or p = 48 Then
            If i + 2 < CsiCount And CsiParams(i + 1) = 5 Then
                Dim colVal As UInteger = Ansi256ToRgb(CsiParams(i + 2))
                If p = 38 Then
                    CurFg = colVal : CurFgIdx = -1
                Else
                    CurBg = colVal
                End If
                i += 2
            ElseIf i + 4 < CsiCount And CsiParams(i + 1) = 2 Then
                Dim r As UInteger = CUInt(CsiParams(i + 2) And &hFF)
                Dim g As UInteger = CUInt(CsiParams(i + 3) And &hFF)
                Dim b As UInteger = CUInt(CsiParams(i + 4) And &hFF)
                Dim colVal As UInteger = (r Shl 16) Or (g Shl 8) Or b
                If p = 38 Then
                    CurFg = colVal : CurFgIdx = -1
                Else
                    CurBg = colVal
                End If
                i += 4
            End If
        End If
        i += 1
    Wend
End Sub

Function CsiParamOr(ByVal idx As Integer, ByVal defVal As Integer) As Integer
    If idx < CsiCount And CsiParams(idx) > 0 Then Return CsiParams(idx)
    Return defVal
End Function

Sub Term_ExecCsi(ByVal cmd As UByte)
    If CsiPriv = 63 Then ' '?' DEC Private Modes
        If CsiCount > 0 And CsiParams(0) = 25 Then
            If cmd = 108 Then ' 'l' Hide cursor
                CursorHidden = 1 : TermDirty = 1
            ElseIf cmd = 104 Then ' 'h' Show cursor
                CursorHidden = 0 : TermDirty = 1
            End If
        End If
        Exit Sub
    End If
    If CsiPriv <> 0 Then Exit Sub

    If cmd = 109 Then ' 'm' SGR
        Term_ApplySgr()
    ElseIf cmd = 72 Or cmd = 102 Then ' 'H' / 'f' CUP
        Dim r As Integer = CsiParamOr(0, 1) - 1
        Dim c As Integer = CsiParamOr(1, 1) - 1
        If r < 0 Then r = 0
        If r >= ConRows Then r = ConRows - 1
        If c < 0 Then c = 0
        If c >= ConCols Then c = ConCols - 1
        CurRow = r : CurCol = c : TermDirty = 1
    ElseIf cmd = 65 Then ' 'A' CUU
        CurRow -= CsiParamOr(0, 1)
        If CurRow < 0 Then CurRow = 0
        TermDirty = 1
    ElseIf cmd = 66 Then ' 'B' CUD
        CurRow += CsiParamOr(0, 1)
        If CurRow >= ConRows Then CurRow = ConRows - 1
        TermDirty = 1
    ElseIf cmd = 67 Then ' 'C' CUF
        CurCol += CsiParamOr(0, 1)
        If CurCol >= ConCols Then CurCol = ConCols - 1
        TermDirty = 1
    ElseIf cmd = 68 Then ' 'D' CUB
        CurCol -= CsiParamOr(0, 1)
        If CurCol < 0 Then CurCol = 0
        TermDirty = 1
    ElseIf cmd = 71 Then ' 'G' CHA
        Dim c As Integer = CsiParamOr(0, 1) - 1
        If c < 0 Then c = 0
        If c >= ConCols Then c = ConCols - 1
        CurCol = c : TermDirty = 1
    ElseIf cmd = 100 Then ' 'd' VPA
        Dim r As Integer = CsiParamOr(0, 1) - 1
        If r < 0 Then r = 0
        If r >= ConRows Then r = ConRows - 1
        CurRow = r : TermDirty = 1
    ElseIf cmd = 74 Then ' 'J' ED
        Dim mode As Integer = 0
        If CsiCount > 0 Then mode = CsiParams(0)
        Dim curIdx As Integer = (CurRow * ConCols) + CurCol
        If mode = 0 Then
            Term_ClearRange(curIdx, (ConCols * ConRows) - 1)
        ElseIf mode = 1 Then
            Term_ClearRange(0, curIdx)
        ElseIf mode = 2 Or mode = 3 Then
            Term_ClearRange(0, (ConCols * ConRows) - 1)
        End If
    ElseIf cmd = 75 Then ' 'K' EL
        Dim mode As Integer = 0
        If CsiCount > 0 Then mode = CsiParams(0)
        Dim rowStart As Integer = CurRow * ConCols
        Dim curIdx As Integer = rowStart + CurCol
        If mode = 0 Then
            Term_ClearRange(curIdx, rowStart + ConCols - 1)
        ElseIf mode = 1 Then
            Term_ClearRange(rowStart, curIdx)
        ElseIf mode = 2 Then
            Term_ClearRange(rowStart, rowStart + ConCols - 1)
        End If
    ElseIf cmd = 115 Then ' 's' SCP
        SavedRow = CurRow : SavedCol = CurCol
    ElseIf cmd = 117 Then ' 'u' RCP
        CurRow = SavedRow : CurCol = SavedCol : TermDirty = 1
    End If
End Sub

' ============================================================================
' Telnet IAC Option Negotiation (NAWS, TTYPE, ECHO, SGA)
' ============================================================================
Sub Tel_SendOpt(ByVal verb As UByte, ByVal opt As UByte)
    TxBuf(0) = TEL_IAC : TxBuf(1) = verb : TxBuf(2) = opt
    TcpSendBytes(@TxBuf(0), 3)
End Sub

Sub Tel_SendNaws()
    TxBuf(0) = TEL_IAC : TxBuf(1) = TEL_SB : TxBuf(2) = OPT_NAWS
    TxBuf(3) = CUByte((ConCols Shr 8) And &hFF)
    TxBuf(4) = CUByte(ConCols And &hFF)
    TxBuf(5) = CUByte((ConRows Shr 8) And &hFF)
    TxBuf(6) = CUByte(ConRows And &hFF)
    TxBuf(7) = TEL_IAC : TxBuf(8) = TEL_SE
    TcpSendBytes(@TxBuf(0), 9)
End Sub

Sub Tel_SendTtype()
    ' IAC SB TTYPE IS "xterm-256color" IAC SE
    Dim nm As UByte Ptr = Cast(UByte Ptr, @"xterm-256color")
    TxBuf(0) = TEL_IAC : TxBuf(1) = TEL_SB : TxBuf(2) = OPT_TTYPE : TxBuf(3) = 0
    Dim k As Integer = 0
    While nm[k] <> 0
        TxBuf(4 + k) = nm[k]
        k += 1
    Wend
    TxBuf(4 + k) = TEL_IAC
    TxBuf(5 + k) = TEL_SE
    TcpSendBytes(@TxBuf(0), 6 + k)
End Sub

Sub Tel_HandleOption(ByVal verb As UByte, ByVal opt As UByte)
    If verb = TEL_DO Then
        If opt = OPT_NAWS Then
            Tel_SendOpt(TEL_WILL, OPT_NAWS)
            Tel_SendNaws()
        ElseIf opt = OPT_TTYPE Then
            Tel_SendOpt(TEL_WILL, OPT_TTYPE)
        ElseIf opt = OPT_SGA Then
            Tel_SendOpt(TEL_WILL, OPT_SGA)
        Else
            Tel_SendOpt(TEL_WONT, opt)
        End If
    ElseIf verb = TEL_WILL Then
        If opt = OPT_ECHO Then
            RemoteEcho = 1
            Tel_SendOpt(TEL_DO, OPT_ECHO)
        ElseIf opt = OPT_SGA Then
            Tel_SendOpt(TEL_DO, OPT_SGA)
        Else
            Tel_SendOpt(TEL_DONT, opt)
        End If
    ElseIf verb = TEL_WONT Then
        If opt = OPT_ECHO Then RemoteEcho = 0
    End If
End Sub

Sub Tel_FeedByte(ByVal b As UByte)
    If ParseState = ST_IAC Then
        If b = TEL_IAC Then
            ParseState = ST_TEXT
            Term_PutChar(255)
        ElseIf b = TEL_DO Or b = TEL_DONT Or b = TEL_WILL Or b = TEL_WONT Then
            IacCmd = b
            ParseState = ST_IAC_OPT
        ElseIf b = TEL_SB Then
            SbLen = 0
            ParseState = ST_IAC_SB
        Else
            ParseState = ST_TEXT
        End If
        Exit Sub
    ElseIf ParseState = ST_IAC_OPT Then
        Tel_HandleOption(IacCmd, b)
        ParseState = ST_TEXT
        Exit Sub
    ElseIf ParseState = ST_IAC_SB Then
        If b = TEL_IAC Then
            ParseState = ST_IAC_SB_IAC
        ElseIf SbLen < 32 Then
            SbBuf(SbLen) = b
            SbLen += 1
        End If
        Exit Sub
    ElseIf ParseState = ST_IAC_SB_IAC Then
        If b = TEL_SE Then
            If SbLen >= 2 And SbBuf(0) = OPT_TTYPE And SbBuf(1) = 1 Then
                Tel_SendTtype()
            End If
            ParseState = ST_TEXT
        Else
            ParseState = ST_IAC_SB
        End If
        Exit Sub
    End If

    If b = TEL_IAC Then
        ParseState = ST_IAC
        Exit Sub
    End If

    If ParseState = ST_ESC Then
        If b = 91 Then ' '[' CSI
            ParseState = ST_CSI
            CsiCount = 0 : CsiCurVal = 0 : CsiHasVal = 0 : CsiPriv = 0
        ElseIf b = 93 Then ' ']' OSC
            ParseState = ST_OSC
        ElseIf b = 40 Or b = 41 Or b = 42 Or b = 43 Then ' '(', ')', '*', '+' charset
            ParseState = ST_ESC_SKIP1
        ElseIf b = 55 Then ' '7' DECSC
            SavedRow = CurRow : SavedCol = CurCol : ParseState = ST_TEXT
        ElseIf b = 56 Then ' '8' DECRC
            CurRow = SavedRow : CurCol = SavedCol : TermDirty = 1 : ParseState = ST_TEXT
        Else
            ParseState = ST_TEXT
        End If
        Exit Sub
    ElseIf ParseState = ST_ESC_SKIP1 Then
        ParseState = ST_TEXT
        Exit Sub
    ElseIf ParseState = ST_OSC Then
        If b = 7 Then
            ParseState = ST_TEXT
        ElseIf b = 27 Then
            ParseState = ST_OSC_ESC
        End If
        Exit Sub
    ElseIf ParseState = ST_OSC_ESC Then
        ParseState = ST_TEXT
        Exit Sub
    ElseIf ParseState = ST_CSI Then
        If b >= 48 And b <= 57 Then
            CsiCurVal = (CsiCurVal * 10) + CInt(b - 48)
            CsiHasVal = 1
        ElseIf b = 59 Then ' ';'
            If CsiCount < 16 Then
                CsiParams(CsiCount) = CsiCurVal
                CsiCount += 1
            End If
            CsiCurVal = 0 : CsiHasVal = 0
        ElseIf b = 63 Or b = 62 Then ' '?' / '>'
            CsiPriv = b
        ElseIf b >= 64 And b <= 126 Then
            If (CsiHasVal <> 0 Or CsiCount > 0) And CsiCount < 16 Then
                CsiParams(CsiCount) = CsiCurVal
                CsiCount += 1
            End If
            Term_ExecCsi(b)
            ParseState = ST_TEXT
        Else
            ParseState = ST_TEXT
        End If
        Exit Sub
    End If

    If b = 27 Then
        Utf8Remain = 0
        ParseState = ST_ESC
        Exit Sub
    End If

    If Utf8Remain > 0 Then
        If (b And &hC0) = &h80 Then
            Utf8Cp = (Utf8Cp Shl 6) Or CUInt(b And &h3F)
            Utf8Remain -= 1
            If Utf8Remain = 0 Then Term_PutChar(UnicodeToCp437(Utf8Cp))
            Exit Sub
        Else
            Utf8Remain = 0
        End If
    End If

    If (b And &hE0) = &hC0 Then
        Utf8Cp = CUInt(b And &h1F) : Utf8Remain = 1
    ElseIf (b And &hF0) = &hE0 Then
        Utf8Cp = CUInt(b And &h0F) : Utf8Remain = 2
    ElseIf (b And &hF8) = &hF0 Then
        Utf8Cp = CUInt(b And &h07) : Utf8Remain = 3
    Else
        Term_PutChar(b)
    End If
End Sub

' ============================================================================
' Outbound Keyboard Translation (VT100 Arrows & Navigation)
' ============================================================================
Sub Tel_SendKey(ByVal k As UByte)
    If k = 10 Then
        TxBuf(0) = 13 : TxBuf(1) = 10
        TcpSendBytes(@TxBuf(0), 2)
        If RemoteEcho = 0 Then
            Term_PutChar(13) : Term_PutChar(10)
        End If
    ElseIf k = KEY_ARROW_UP Then
        TxBuf(0) = 27 : TxBuf(1) = 91 : TxBuf(2) = 65 : TcpSendBytes(@TxBuf(0), 3)
    ElseIf k = KEY_ARROW_DOWN Then
        TxBuf(0) = 27 : TxBuf(1) = 91 : TxBuf(2) = 66 : TcpSendBytes(@TxBuf(0), 3)
    ElseIf k = KEY_ARROW_RIGHT Then
        TxBuf(0) = 27 : TxBuf(1) = 91 : TxBuf(2) = 67 : TcpSendBytes(@TxBuf(0), 3)
    ElseIf k = KEY_ARROW_LEFT Then
        TxBuf(0) = 27 : TxBuf(1) = 91 : TxBuf(2) = 68 : TcpSendBytes(@TxBuf(0), 3)
    ElseIf k = KEY_HOME Then
        TxBuf(0) = 27 : TxBuf(1) = 91 : TxBuf(2) = 72 : TcpSendBytes(@TxBuf(0), 3)
    ElseIf k = KEY_END Then
        TxBuf(0) = 27 : TxBuf(1) = 91 : TxBuf(2) = 70 : TcpSendBytes(@TxBuf(0), 3)
    ElseIf k = KEY_DELETE Then
        TxBuf(0) = 27 : TxBuf(1) = 91 : TxBuf(2) = 51 : TxBuf(3) = 126 : TcpSendBytes(@TxBuf(0), 4)
    ElseIf k = KEY_PGUP Then
        TxBuf(0) = 27 : TxBuf(1) = 91 : TxBuf(2) = 53 : TxBuf(3) = 126 : TcpSendBytes(@TxBuf(0), 4)
    ElseIf k = KEY_PGDN Then
        TxBuf(0) = 27 : TxBuf(1) = 91 : TxBuf(2) = 54 : TxBuf(3) = 126 : TcpSendBytes(@TxBuf(0), 4)
    Else
        TxBuf(0) = k
        TcpSendBytes(@TxBuf(0), 1)
        If RemoteEcho = 0 And k >= 32 And k <= 126 Then Term_PutChar(k)
    End If
End Sub

Sub WaitKeyAndExit(ByVal code As Integer)
    Term_Print(@!"\nPress any key to close...")
    SysBlitTrueColor()
    Do
        If SysGetKey() <> 0 Then Exit Do
        SysYield()
    Loop
    SysExit(code)
End Sub

' ============================================================================
' Entry Point
' ============================================================================
Sub hxp_main cdecl Alias "hxp_main" ()
    RefreshConsoleSize()
    CurFg = DEF_FG_RGB
    CurBg = DEF_BG_RGB
    CurFlags = 0
    CurFgIdx = -1
    CursorHidden = 0
    Utf8Remain = 0
    ParseState = ST_TEXT
    RemoteEcho = 0
    SockId = -1
    Term_ClearAll()

    Dim aLen As Integer = hxp_syscall3(SYS_GET_ARGS, Cast(UInteger, @ArgBuf(0)), 79, 0)
    If aLen <= 0 Then
        Term_Print(@!"=== Home TELNET (ANSI/VT100 + TrueColor) ===\n")
        Term_Print(@!"Usage: TELNET <host|ip> [port]  (default port 23, Ctrl+Q quits)\n")
        WaitKeyAndExit(0)
    End If

    ' Parse <host> [port]
    Dim idx As Integer = 0
    While ArgBuf(idx) = 32 Or ArgBuf(idx) = 9 : idx += 1 : Wend
    Dim hLen As Integer = 0
    While ArgBuf(idx) <> 0 And ArgBuf(idx) <> 32 And ArgBuf(idx) <> 9 And hLen < 62
        HostBuf(hLen) = ArgBuf(idx)
        hLen += 1 : idx += 1
    Wend
    HostBuf(hLen) = 0

    Dim port As UInteger = 23
    While ArgBuf(idx) = 32 Or ArgBuf(idx) = 9 : idx += 1 : Wend
    If ArgBuf(idx) >= 48 And ArgBuf(idx) <= 57 Then
        port = 0
        While ArgBuf(idx) >= 48 And ArgBuf(idx) <= 57
            port = (port * 10) + CUInt(ArgBuf(idx) - 48)
            idx += 1
        Wend
        If port = 0 Or port > 65535 Then port = 23
    End If

    Term_Print(@"Resolving ")
    Term_Print(Cast(ZString Ptr, @HostBuf(0)))
    Term_Print(@!"...\n")
    SysBlitTrueColor()

    Dim ip As UInteger = CUInt(hxp_syscall3(SYS_DNS_RESOLVE, Cast(UInteger, @HostBuf(0)), 0, 0))
    If ip = 0 Then
        Term_Print(@!"DNS resolution failed.\n")
        WaitKeyAndExit(1)
    End If

    Term_Print(@"Connecting to ")
    Term_Print(Cast(ZString Ptr, @HostBuf(0)))
    Term_Print(@":")
    Term_PrintUInt(port)
    Term_Print(@" (")
    Term_PrintUInt(CUInt(ConCols))
    Term_Print(@"x")
    Term_PrintUInt(CUInt(ConRows))
    Term_Print(@!" ANSI/TrueColor, Ctrl+Q to quit)...\n")
    SysBlitTrueColor()

    SockId = hxp_syscall3(SYS_TCP_OPEN, ip, port, 0)
    If SockId < 0 Then
        Term_Print(@!"Connection failed.\n")
        WaitKeyAndExit(1)
    End If

    Term_Print(@!"Connected!\n")
    SysBlitTrueColor()

    Do
        Dim didWork As Integer = 0

        Dim rxClosed As Integer = 0
        For burst As Integer = 1 To 4
            Dim nRx As Integer = hxp_syscall3(SYS_TCP_RECV, CUInt(SockId), Cast(UInteger, @RxBuf(0)), 512)
            If nRx > 0 Then
                For i As Integer = 0 To nRx - 1
                    Tel_FeedByte(RxBuf(i))
                Next
                didWork = 1
            ElseIf nRx < 0 Then
                rxClosed = 1
                Exit For
            Else
                Exit For
            End If
        Next
        If rxClosed <> 0 Then
            Term_Print(@!"\n[Connection closed by remote host]\n")
            SysBlitTrueColor()
            Exit Do
        End If

        Dim k As UByte = SysGetKey()
        If k <> 0 Then
            If k = 17 Then ' Ctrl+Q
                Term_Print(@!"\n[Disconnected]\n")
                SysBlitTrueColor()
                Exit Do
            End If
            Tel_SendKey(k)
            didWork = 1
        End If

        If TermDirty <> 0 Then SysBlitTrueColor()
        If didWork = 0 Then SysYield()
    Loop

    hxp_syscall3(SYS_TCP_CLOSE, CUInt(SockId), 0, 0)
    WaitKeyAndExit(0)
End Sub
