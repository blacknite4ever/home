' ============================================================================
' UTILITY:CALC.HXP - Home Desktop Printing & Scientific Calculator (v1.7 ABI)
' Freestanding 32-bit FreeBASIC (Zero libc, Zero libfb, Pure INT 0x80 ABI)
' Display: SYS_GFX_SET_MODE(3)=800x600x8 / (4)=1024x768x8 + Dirty-Row Blit
' Math: Pure 32-bit limb 64-bit fixed-point (scale 1,000,000, +-9e12 range)
' ============================================================================

#define MAX_SCR_W          1024
#define MAX_SCR_H          768
#define BAR_TOP_H          24
#define BAR_BOT_H          24

' INT 0x80 Syscall Numbers (HXP Spec v1.7)
#define SYS_EXIT           0
#define SYS_PRINT          1
#define SYS_GET_TICKS      4
#define SYS_GET_KEY        5
#define SYS_YIELD          6
#define SYS_FILE_OPEN      34
#define SYS_FILE_WRITE     36
#define SYS_FILE_CLOSE     38
#define SYS_GET_MOUSE      39
#define SYS_GFX_SET_MODE   44
#define SYS_GFX_BLIT       45
#define SYS_GFX_PALETTE    46

#define HFS_MODE_WRITE     2

' Extended Navigation Keys (SYS_GET_KEY)
#define KEY_UP             &h83
#define KEY_DOWN           &h84
#define KEY_LEFT           &h85
#define KEY_RIGHT          &h86
#define KEY_DELETE         &h89

' Calculator Views
#define VIEW_PRINT         0
#define VIEW_MINIMAL       1
#define VIEW_SCIENTIFIC    2

' Menus & Modals
#define MENU_NONE          0
#define MENU_FILE          1
#define MENU_VIEW          2

#define MODAL_NONE         0
#define MODAL_HELP         1

' Pending Binary Operations
#define OP_NONE            0
#define OP_ADD             1
#define OP_SUB             2
#define OP_MUL             3
#define OP_DIV             4
#define OP_POW             5

' Button Action IDs
#define ACT_NONE           0
#define ACT_DIGIT          1
#define ACT_DOT            2
#define ACT_DBLZERO        3
#define ACT_OP             4
#define ACT_EQ             5
#define ACT_CLEAR_ALL      6
#define ACT_CLEAR_ENTRY    7
#define ACT_BACKSPACE      8
#define ACT_NEGATE         9
#define ACT_PERCENT        10
#define ACT_SUBTOTAL       11
#define ACT_FEED           12
#define ACT_TEAR           13
#define ACT_MC             14
#define ACT_MR             15
#define ACT_MPLUS          16
#define ACT_MMINUS         17
#define ACT_SIN            18
#define ACT_COS            19
#define ACT_TAN            20
#define ACT_LN             21
#define ACT_LOG10          22
#define ACT_EXP            23
#define ACT_POW10          24
#define ACT_SQR            25
#define ACT_SQRT           26
#define ACT_INV            27
#define ACT_FACT           28
#define ACT_PI             29
#define ACT_E              30
#define ACT_DEGRAD         31

' Palette Indices (0..31)
#define C_DESK             0   ' Deep slate desk
#define C_BAR              1   ' Dark top/bottom bar
#define C_PANEL            2   ' Panel / menu surface
#define C_BORDER           3   ' Chrome border
#define C_HILITE           4   ' Active blue highlight
#define C_CYAN             5   ' Home cyan accent
#define C_WHITE            6   ' Crisp white
#define C_MUTED            7   ' Muted label gray
#define C_SHADOW           8   ' Deep drop shadow
#define C_CASE_BODY        9   ' Vintage warm putty calculator case
#define C_CASE_HI          10  ' Case top/left bevel highlight
#define C_CASE_LO          11  ' Case bottom/right shadow bevel
#define C_CASE_DARK        12  ' Recessed bezel / slot
#define C_VFD_BG           13  ' Dark teal-black VFD glass
#define C_VFD_DIM          14  ' Dim unlit 7-segment ghost
#define C_VFD_ON           15  ' Glowing retro-green VFD digit
#define C_VFD_AMBER        16  ' Amber indicator / error
#define C_KEY_NUM          17  ' Charcoal digit key
#define C_KEY_NUM_HI       18  ' Digit key bevel highlight
#define C_KEY_OP           19  ' Warm slate operator key
#define C_KEY_OP_HI        20  ' Operator key highlight
#define C_KEY_CLR          21  ' Terracotta C / CE key
#define C_KEY_CLR_HI       22  ' Terracotta highlight
#define C_KEY_EQ           23  ' Deep teal-blue = / sci key
#define C_KEY_EQ_HI        24  ' Deep teal-blue highlight
#define C_KEY_CREAM        25  ' Cream print/mem key
#define C_KEY_CREAM_HI     26  ' Cream highlight
#define C_PAPER            27  ' Warm bond paper tape
#define C_PAPER_SHD        28  ' Paper roll curl shading
#define C_PAPER_CORE       29  ' Cardboard roll spindle core
#define C_INK_BLK          30  ' Classic black ribbon ink
#define C_INK_RED          31  ' Classic red ribbon ink

#define MAX_TAPE_LINES     64
#define MAX_BUTTONS        44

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

' Sign-magnitude 64-bit fixed-point value (magnitude scaled by 1,000,000)
Type FpNum Field = 1
    Sign As UByte
    Err  As UByte
    Pad  As UShort
    Lo   As UInteger
    Hi   As UInteger
End Type

Type TapeLine Field = 1
    Text(0 To 27) As UByte
    IsRed         As UByte
    IsRule        As UByte
    Pad0          As UShort
End Type

Type CalcBtn Field = 1
    X      As Short
    Y      As Short
    W      As Short
    H      As Short
    Act    As UByte
    Param  As UByte
    Style  As UByte   ' 0=Num, 1=Op, 2=Clr, 3=Eq/Sci, 4=Cream
    Pad0   As UByte
    Label(0 To 7) As UByte
End Type

' ============================================================================
' Built-In 5x7 Core ASCII Bitmap Font (Chars 32..126, 95 x 7 = 665 bytes)
' ============================================================================
Dim Shared Font5x7(0 To 664) As UByte = { _
    &h00,&h00,&h00,&h00,&h00,&h00,&h00, _ ' 32 ' '
    &h04,&h04,&h04,&h04,&h04,&h00,&h04, _ ' 33 '!'
    &h0A,&h0A,&h0A,&h00,&h00,&h00,&h00, _ ' 34 '"'
    &h0A,&h0A,&h1F,&h0A,&h1F,&h0A,&h0A, _ ' 35 '#'
    &h04,&h0F,&h14,&h0E,&h05,&h1E,&h04, _ ' 36 '$'
    &h18,&h19,&h02,&h04,&h08,&h13,&h03, _ ' 37 '%'
    &h08,&h14,&h14,&h08,&h15,&h12,&h0D, _ ' 38 '&'
    &h04,&h04,&h08,&h00,&h00,&h00,&h00, _ ' 39 '''
    &h02,&h04,&h08,&h08,&h08,&h04,&h02, _ ' 40 '('
    &h08,&h04,&h02,&h02,&h02,&h04,&h08, _ ' 41 ')'
    &h00,&h04,&h15,&h0E,&h15,&h04,&h00, _ ' 42 '*'
    &h00,&h04,&h04,&h1F,&h04,&h04,&h00, _ ' 43 '+'
    &h00,&h00,&h00,&h00,&h04,&h04,&h08, _ ' 44 ','
    &h00,&h00,&h00,&h1F,&h00,&h00,&h00, _ ' 45 '-'
    &h00,&h00,&h00,&h00,&h00,&h0C,&h0C, _ ' 46 '.'
    &h01,&h01,&h02,&h04,&h08,&h10,&h10, _ ' 47 '/'
    &h0E,&h11,&h13,&h15,&h19,&h11,&h0E, _ ' 48 '0'
    &h04,&h0C,&h04,&h04,&h04,&h04,&h0E, _ ' 49 '1'
    &h0E,&h11,&h01,&h06,&h08,&h10,&h1F, _ ' 50 '2'
    &h1F,&h02,&h04,&h02,&h01,&h11,&h0E, _ ' 51 '3'
    &h02,&h06,&h0A,&h12,&h1F,&h02,&h02, _ ' 52 '4'
    &h1F,&h10,&h1E,&h01,&h01,&h11,&h0E, _ ' 53 '5'
    &h06,&h08,&h10,&h1E,&h11,&h11,&h0E, _ ' 54 '6'
    &h1F,&h01,&h02,&h04,&h08,&h08,&h08, _ ' 55 '7'
    &h0E,&h11,&h11,&h0E,&h11,&h11,&h0E, _ ' 56 '8'
    &h0E,&h11,&h11,&h0F,&h01,&h02,&h0C, _ ' 57 '9'
    &h00,&h0C,&h0C,&h00,&h0C,&h0C,&h00, _ ' 58 ':'
    &h00,&h04,&h04,&h00,&h04,&h04,&h08, _ ' 59 ';'
    &h02,&h04,&h08,&h10,&h08,&h04,&h02, _ ' 60 '<'
    &h00,&h00,&h1F,&h00,&h1F,&h00,&h00, _ ' 61 '='
    &h08,&h04,&h02,&h01,&h02,&h04,&h08, _ ' 62 '>'
    &h0E,&h11,&h01,&h02,&h04,&h00,&h04, _ ' 63 '?'
    &h0E,&h11,&h17,&h15,&h17,&h10,&h0E, _ ' 64 '@'
    &h0E,&h11,&h11,&h1F,&h11,&h11,&h11, _ ' 65 'A'
    &h1E,&h11,&h11,&h1E,&h11,&h11,&h1E, _ ' 66 'B'
    &h0E,&h11,&h10,&h10,&h10,&h11,&h0E, _ ' 67 'C'
    &h1E,&h11,&h11,&h11,&h11,&h11,&h1E, _ ' 68 'D'
    &h1F,&h10,&h10,&h1E,&h10,&h10,&h1F, _ ' 69 'E'
    &h1F,&h10,&h10,&h1E,&h10,&h10,&h10, _ ' 70 'F'
    &h0E,&h11,&h10,&h17,&h11,&h11,&h0F, _ ' 71 'G'
    &h11,&h11,&h11,&h1F,&h11,&h11,&h11, _ ' 72 'H'
    &h0E,&h04,&h04,&h04,&h04,&h04,&h0E, _ ' 73 'I'
    &h07,&h02,&h02,&h02,&h12,&h12,&h0C, _ ' 74 'J'
    &h11,&h12,&h14,&h18,&h14,&h12,&h11, _ ' 75 'K'
    &h10,&h10,&h10,&h10,&h10,&h10,&h1F, _ ' 76 'L'
    &h11,&h1B,&h15,&h15,&h11,&h11,&h11, _ ' 77 'M'
    &h11,&h19,&h15,&h13,&h11,&h11,&h11, _ ' 78 'N'
    &h0E,&h11,&h11,&h11,&h11,&h11,&h0E, _ ' 79 'O'
    &h1E,&h11,&h11,&h1E,&h10,&h10,&h10, _ ' 80 'P'
    &h0E,&h11,&h11,&h11,&h15,&h12,&h0D, _ ' 81 'Q'
    &h1E,&h11,&h11,&h1E,&h14,&h12,&h11, _ ' 82 'R'
    &h0F,&h10,&h10,&h0E,&h01,&h01,&h1E, _ ' 83 'S'
    &h1F,&h04,&h04,&h04,&h04,&h04,&h04, _ ' 84 'T'
    &h11,&h11,&h11,&h11,&h11,&h11,&h0E, _ ' 85 'U'
    &h11,&h11,&h11,&h11,&h11,&h0A,&h04, _ ' 86 'V'
    &h11,&h11,&h11,&h15,&h15,&h1B,&h11, _ ' 87 'W'
    &h11,&h11,&h0A,&h04,&h0A,&h11,&h11, _ ' 88 'X'
    &h11,&h11,&h0A,&h04,&h04,&h04,&h04, _ ' 89 'Y'
    &h1F,&h01,&h02,&h04,&h08,&h10,&h1F, _ ' 90 'Z'
    &h0E,&h08,&h08,&h08,&h08,&h08,&h0E, _ ' 91 '['
    &h10,&h10,&h08,&h04,&h02,&h01,&h01, _ ' 92 '\'
    &h0E,&h02,&h02,&h02,&h02,&h02,&h0E, _ ' 93 ']'
    &h04,&h0A,&h11,&h00,&h00,&h00,&h00, _ ' 94 '^'
    &h00,&h00,&h00,&h00,&h00,&h00,&h1F, _ ' 95 '_'
    &h08,&h04,&h02,&h00,&h00,&h00,&h00, _ ' 96 '`'
    &h00,&h00,&h0E,&h01,&h0F,&h11,&h0F, _ ' 97 'a'
    &h10,&h10,&h1E,&h11,&h11,&h11,&h1E, _ ' 98 'b'
    &h00,&h00,&h0E,&h10,&h10,&h11,&h0E, _ ' 99 'c'
    &h01,&h01,&h0F,&h11,&h11,&h11,&h0F, _ ' 100 'd'
    &h00,&h00,&h0E,&h11,&h1F,&h10,&h0E, _ ' 101 'e'
    &h06,&h08,&h1E,&h08,&h08,&h08,&h08, _ ' 102 'f'
    &h00,&h00,&h0F,&h11,&h0F,&h01,&h0E, _ ' 103 'g'
    &h10,&h10,&h1E,&h11,&h11,&h11,&h11, _ ' 104 'h'
    &h04,&h00,&h0C,&h04,&h04,&h04,&h0E, _ ' 105 'i'
    &h02,&h00,&h06,&h02,&h02,&h12,&h0C, _ ' 106 'j'
    &h10,&h10,&h12,&h14,&h18,&h14,&h12, _ ' 107 'k'
    &h0C,&h04,&h04,&h04,&h04,&h04,&h0E, _ ' 108 'l'
    &h00,&h00,&h1A,&h15,&h15,&h11,&h11, _ ' 109 'm'
    &h00,&h00,&h1E,&h11,&h11,&h11,&h11, _ ' 110 'n'
    &h00,&h00,&h0E,&h11,&h11,&h11,&h0E, _ ' 111 'o'
    &h00,&h00,&h1E,&h11,&h1E,&h10,&h10, _ ' 112 'p'
    &h00,&h00,&h0F,&h11,&h0F,&h01,&h01, _ ' 113 'q'
    &h00,&h00,&h16,&h19,&h10,&h10,&h10, _ ' 114 'r'
    &h00,&h00,&h0F,&h10,&h0E,&h01,&h1E, _ ' 115 's'
    &h08,&h08,&h1E,&h08,&h08,&h09,&h06, _ ' 116 't'
    &h00,&h00,&h11,&h11,&h11,&h13,&h0D, _ ' 117 'u'
    &h00,&h00,&h11,&h11,&h11,&h0A,&h04, _ ' 118 'v'
    &h00,&h00,&h11,&h11,&h15,&h15,&h0A, _ ' 119 'w'
    &h00,&h00,&h11,&h0A,&h04,&h0A,&h11, _ ' 120 'x'
    &h00,&h00,&h11,&h11,&h0F,&h01,&h0E, _ ' 121 'y'
    &h00,&h00,&h1F,&h02,&h04,&h08,&h1F, _ ' 122 'z'
    &h02,&h04,&h04,&h08,&h04,&h04,&h02, _ ' 123 '{'
    &h04,&h04,&h04,&h04,&h04,&h04,&h04, _ ' 124 '|'
    &h08,&h04,&h04,&h02,&h04,&h04,&h08, _ ' 125 '}'
    &h00,&h00,&h08,&h15,&h02,&h00,&h00  _ ' 126 '~'
}

' 32-Color VGA DAC Palette (packed R,G,B 0..255)
Dim Shared CalcPal(0 To 95) As UByte = { _
    &h1A,&h22,&h2D, _ ' 0  C_DESK
    &h11,&h17,&h20, _ ' 1  C_BAR
    &h1E,&h29,&h38, _ ' 2  C_PANEL
    &h36,&h45,&h59, _ ' 3  C_BORDER
    &h25,&h63,&hEB, _ ' 4  C_HILITE
    &h22,&hD3,&hEE, _ ' 5  C_CYAN
    &hF8,&hFA,&hFC, _ ' 6  C_WHITE
    &h94,&hA3,&hB8, _ ' 7  C_MUTED
    &h0B,&h0F,&h16, _ ' 8  C_SHADOW
    &hD6,&hCE,&hBE, _ ' 9  C_CASE_BODY
    &hEC,&hE6,&hD9, _ ' 10 C_CASE_HI
    &h8E,&h86,&h76, _ ' 11 C_CASE_LO
    &h4A,&h46,&h3E, _ ' 12 C_CASE_DARK
    &h10,&h22,&h1C, _ ' 13 C_VFD_BG
    &h1B,&h38,&h2E, _ ' 14 C_VFD_DIM
    &h4C,&hF2,&hAC, _ ' 15 C_VFD_ON
    &hF6,&hA6,&h23, _ ' 16 C_VFD_AMBER
    &h34,&h3A,&h44, _ ' 17 C_KEY_NUM
    &h52,&h5A,&h66, _ ' 18 C_KEY_NUM_HI
    &h58,&h5E,&h68, _ ' 19 C_KEY_OP
    &h78,&h80,&h8C, _ ' 20 C_KEY_OP_HI
    &hB8,&h4A,&h36, _ ' 21 C_KEY_CLR
    &hDC,&h6E,&h58, _ ' 22 C_KEY_CLR_HI
    &h24,&h56,&h7A, _ ' 23 C_KEY_EQ
    &h3C,&h78,&hA2, _ ' 24 C_KEY_EQ_HI
    &hE8,&hE1,&hD1, _ ' 25 C_KEY_CREAM
    &hFA,&hF6,&hEC, _ ' 26 C_KEY_CREAM_HI
    &hF7,&hF4,&hEA, _ ' 27 C_PAPER
    &hD4,&hCE,&hBE, _ ' 28 C_PAPER_SHD
    &h7A,&h68,&h55, _ ' 29 C_PAPER_CORE
    &h18,&h1C,&h24, _ ' 30 C_INK_BLK
    &hCC,&h26,&h26  _ ' 31 C_INK_RED
}

' ============================================================================
' Global Buffers (.bss - 0 bytes on disk)
' ============================================================================
Dim Shared Fb(0 To (MAX_SCR_W * MAX_SCR_H) - 1) As UByte
Dim Shared CursorBg(0 To 119) As UByte
Dim Shared CursorSaved As UByte
Dim Shared SavedCurX As Integer
Dim Shared SavedCurY As Integer

Dim Shared GfxMode As UInteger
Dim Shared ScrW As Integer
Dim Shared ScrH As Integer

' UI & Input State
Dim Shared CurView As UByte
Dim Shared ActiveMenu As UByte
Dim Shared MenuSel As Integer
Dim Shared ActiveModal As UByte
Dim Shared MouseX As Integer
Dim Shared MouseY As Integer
Dim Shared PrevButtons As UInteger
Dim Shared PressedBtn As Integer
Dim Shared PressedUntil As UInteger
Dim Shared StatusMsg(0 To 63) As UByte
Dim Shared StatusUntil As UInteger
Dim Shared NeedsRedraw As UByte
Dim Shared AppQuit As UByte

' Paper Roll Tear Animation State
Dim Shared TearAnimStep As Integer
Dim Shared TearAnimTick As UInteger
Dim Shared RollHitX As Integer
Dim Shared RollHitY As Integer
Dim Shared RollHitW As Integer
Dim Shared RollHitH As Integer

' Dynamic Button Layout Table
Dim Shared Btns(0 To MAX_BUTTONS - 1) As CalcBtn
Dim Shared BtnCount As Integer

' Calculator State
Dim Shared AccVal As FpNum
Dim Shared CurVal As FpNum
Dim Shared MemVal As FpNum
Dim Shared PendingOp As UByte
Dim Shared EnteringNew As UByte
Dim Shared HasDecimal As UByte
Dim Shared EntryBuf(0 To 23) As UByte
Dim Shared EntryLen As Integer
Dim Shared ExprLine(0 To 47) As UByte
Dim Shared UseRadians As UByte
Dim Shared CalcErr As UByte
Dim Shared LastOpSymbol As UByte

' Paper Tape History Buffer
Dim Shared Tape(0 To MAX_TAPE_LINES - 1) As TapeLine
Dim Shared TapeCount As Integer
Dim Shared ExportBuf(0 To 4095) As UByte

' ============================================================================
' INT 0x80 Syscall Wrappers
' ============================================================================
Sub SysExit(ByVal code As Integer)
    hxp_syscall3(SYS_EXIT, CUInt(code), 0, 0)
End Sub

Sub SysPrint(ByVal s As ZString Ptr)
    hxp_syscall3(SYS_PRINT, Cast(UInteger, s), 0, 0)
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

Function SysFileOpen(ByVal path As UByte Ptr, ByVal mode As UInteger, ByVal prealloc As UInteger) As Integer
    Return hxp_syscall3(SYS_FILE_OPEN, Cast(UInteger, path), mode, prealloc)
End Function

Function SysFileWrite(ByVal fd As Integer, ByVal src As UByte Ptr, ByVal byteLen As UInteger) As Integer
    Return hxp_syscall3(SYS_FILE_WRITE, CUInt(fd), Cast(UInteger, src), byteLen)
End Function

Function SysFileClose(ByVal fd As Integer) As Integer
    Return hxp_syscall3(SYS_FILE_CLOSE, CUInt(fd), 0, 0)
End Function

Function SysGetMouse(ByVal ms As HxpMouseState Ptr) As Integer
    Return hxp_syscall3(SYS_GET_MOUSE, Cast(UInteger, ms), 0, 0)
End Function

Function SysGfxSetMode(ByVal mode As UInteger) As Integer
    Return hxp_syscall3(SYS_GFX_SET_MODE, mode, 0, 0)
End Function

Sub SysGfxPalette(ByVal startIdx As UInteger, ByVal cnt As UInteger, ByVal palPtr As UByte Ptr)
    hxp_syscall3(SYS_GFX_PALETTE, startIdx, cnt, Cast(UInteger, palPtr))
End Sub

Sub SysGfxBlitFull()
    hxp_syscall3(SYS_GFX_BLIT, Cast(UInteger, @Fb(0)), 0, 0)
End Sub

Sub SysGfxBlitRows(ByVal yStart As Integer, ByVal yCount As Integer)
    If yCount <= 0 Then Exit Sub
    If yStart < 0 Then
        yCount += yStart
        yStart = 0
    End If
    If yStart >= ScrH Or yCount <= 0 Then Exit Sub
    If yStart + yCount > ScrH Then yCount = ScrH - yStart
    Dim flg As UInteger = (CUInt(yStart And &hFFF) Shl 8) Or (CUInt(yCount And &hFFF) Shl 20)
    hxp_syscall3(SYS_GFX_BLIT, Cast(UInteger, @Fb(0)), flg, 0)
End Sub

' ============================================================================
' Freestanding String Helpers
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

Sub StrAppendInt(ByVal dst As UByte Ptr, ByVal v As Integer, ByVal maxLen As Integer)
    Dim tmp(0 To 15) As UByte
    Dim n As Integer = 0
    Dim u As Integer = v
    If u < 0 Then
        StrAppendChar(dst, 45, maxLen)
        u = -u
    End If
    If u = 0 Then
        StrAppendChar(dst, 48, maxLen)
        Exit Sub
    End If
    While u > 0 And n < 12
        tmp(n) = CUByte((u Mod 10) + 48)
        u = u \ 10
        n += 1
    Wend
    For i As Integer = n - 1 To 0 Step -1
        StrAppendChar(dst, tmp(i), maxLen)
    Next
End Sub

Sub SetStatus(ByVal msg As ZString Ptr, ByVal ticks As UInteger)
    StrCopyZ(@StatusMsg(0), msg, 64)
    StatusUntil = SysGetTicks() + ticks
    NeedsRedraw = 1
End Sub

' ============================================================================
' Pure 32-Bit Limb 64-Bit Fixed-Point Math Engine (Scale = 1,000,000)
' Zero LongInt/ULongInt division, zero Double/Single, zero libfb helpers!
' ============================================================================
Function FpZero() As FpNum
    Dim r As FpNum
    r.Sign = 0 : r.Err = 0 : r.Lo = 0 : r.Hi = 0
    Return r
End Function

Function FpErr() As FpNum
    Dim r As FpNum
    r.Sign = 0 : r.Err = 1 : r.Lo = 0 : r.Hi = 0
    Return r
End Function

Function FpFromScaled(ByVal neg As UByte, ByVal hi As UInteger, ByVal lo As UInteger) As FpNum
    Dim r As FpNum
    r.Err = 0 : r.Hi = hi : r.Lo = lo
    If hi = 0 And lo = 0 Then r.Sign = 0 Else r.Sign = neg
    Return r
End Function

Function FpFromInt(ByVal v As Integer) As FpNum
    Dim neg As UByte = 0
    Dim uv As UInteger = 0
    If v < 0 Then
        neg = 1
        uv = CUInt(-v)
    Else
        uv = CUInt(v)
    End If
    ' Multiply uv by 1,000,000 (= 1000 * 1000) using 16-bit limbs
    Dim a0 As UInteger = uv And &hFFFF
    Dim a1 As UInteger = uv Shr 16
    Dim p0 As UInteger = a0 * 1000
    Dim p1 As UInteger = a1 * 1000 + (p0 Shr 16)
    p0 = p0 And &hFFFF
    Dim p2 As UInteger = p1 Shr 16
    p1 = p1 And &hFFFF

    Dim q0 As UInteger = p0 * 1000
    Dim q1 As UInteger = p1 * 1000 + (q0 Shr 16)
    q0 = q0 And &hFFFF
    Dim q2 As UInteger = p2 * 1000 + (q1 Shr 16)
    q1 = q1 And &hFFFF
    Dim q3 As UInteger = q2 Shr 16
    q2 = q2 And &hFFFF

    Return FpFromScaled(neg, q2 Or (q3 Shl 16), q0 Or (q1 Shl 16))
End Function

Function FpIsZero(ByVal a As FpNum) As Integer
    If a.Err = 0 And a.Hi = 0 And a.Lo = 0 Then Return 1
    Return 0
End Function

Function U64Cmp(ByVal aHi As UInteger, ByVal aLo As UInteger, ByVal bHi As UInteger, ByVal bLo As UInteger) As Integer
    If aHi > bHi Then Return 1
    If aHi < bHi Then Return -1
    If aLo > bLo Then Return 1
    If aLo < bLo Then Return -1
    Return 0
End Function

Sub U64Add(ByVal aHi As UInteger, ByVal aLo As UInteger, ByVal bHi As UInteger, ByVal bLo As UInteger, ByRef rHi As UInteger, ByRef rLo As UInteger)
    Dim lo As UInteger = aLo + bLo
    Dim c As UInteger = 0
    If lo < aLo Then c = 1
    rLo = lo
    rHi = aHi + bHi + c
End Sub

Sub U64Sub(ByVal aHi As UInteger, ByVal aLo As UInteger, ByVal bHi As UInteger, ByVal bLo As UInteger, ByRef rHi As UInteger, ByRef rLo As UInteger)
    Dim bw As UInteger = 0
    If aLo < bLo Then bw = 1
    rLo = aLo - bLo
    rHi = aHi - bHi - bw
End Sub

Function FpNeg(ByVal a As FpNum) As FpNum
    If a.Err <> 0 Then Return a
    If a.Hi = 0 And a.Lo = 0 Then
        a.Sign = 0
    Else
        a.Sign = a.Sign Xor 1
    End If
    Return a
End Function

Function FpAbs(ByVal a As FpNum) As FpNum
    a.Sign = 0
    Return a
End Function

Function FpCmp(ByVal a As FpNum, ByVal b As FpNum) As Integer
    If a.Sign <> b.Sign Then
        If a.Sign <> 0 Then Return -1
        Return 1
    End If
    Dim c As Integer = U64Cmp(a.Hi, a.Lo, b.Hi, b.Lo)
    If a.Sign <> 0 Then Return -c
    Return c
End Function

Function FpAdd(ByVal a As FpNum, ByVal b As FpNum) As FpNum
    If a.Err <> 0 Or b.Err <> 0 Then Return FpErr()
    Dim rHi As UInteger, rLo As UInteger
    If a.Sign = b.Sign Then
        U64Add(a.Hi, a.Lo, b.Hi, b.Lo, rHi, rLo)
        If rHi < a.Hi Or rHi >= &h7CE66C50 Then Return FpErr()
        Return FpFromScaled(a.Sign, rHi, rLo)
    Else
        Dim cmp As Integer = U64Cmp(a.Hi, a.Lo, b.Hi, b.Lo)
        If cmp = 0 Then Return FpZero()
        If cmp > 0 Then
            U64Sub(a.Hi, a.Lo, b.Hi, b.Lo, rHi, rLo)
            Return FpFromScaled(a.Sign, rHi, rLo)
        Else
            U64Sub(b.Hi, b.Lo, a.Hi, a.Lo, rHi, rLo)
            Return FpFromScaled(b.Sign, rHi, rLo)
        End If
    End If
End Function

Function FpSub(ByVal a As FpNum, ByVal b As FpNum) As FpNum
    Return FpAdd(a, FpNeg(b))
End Function

' Multiply two fixed-point numbers: (a * b + 500,000) / 1,000,000
Function FpMul(ByVal a As FpNum, ByVal b As FpNum) As FpNum
    If a.Err <> 0 Or b.Err <> 0 Then Return FpErr()
    If FpIsZero(a) <> 0 Or FpIsZero(b) <> 0 Then Return FpZero()

    Dim al(0 To 3) As UInteger
    Dim bl(0 To 3) As UInteger
    al(0) = a.Lo And &hFFFF : al(1) = a.Lo Shr 16
    al(2) = a.Hi And &hFFFF : al(3) = a.Hi Shr 16
    bl(0) = b.Lo And &hFFFF : bl(1) = b.Lo Shr 16
    bl(2) = b.Hi And &hFFFF : bl(3) = b.Hi Shr 16

    Dim p(0 To 7) As UInteger
    For i As Integer = 0 To 7 : p(i) = 0 : Next

    For i As Integer = 0 To 3
        For j As Integer = 0 To 3
            Dim prod As UInteger = al(i) * bl(j)
            Dim c As UInteger = p(i + j) + (prod And &hFFFF)
            p(i + j) = c And &hFFFF
            c = (c Shr 16) + (prod Shr 16)
            Dim k As Integer = i + j + 1
            While c > 0 And k < 8
                c += p(k)
                p(k) = c And &hFFFF
                c = c Shr 16
                k += 1
            Wend
        Next
    Next

    ' Add 500,000 (&h0007A120) for nearest rounding
    Dim rc As UInteger = p(0) + &hA120
    p(0) = rc And &hFFFF
    rc = (rc Shr 16) + &h0007
    Dim rk As Integer = 1
    While rc > 0 And rk < 8
        rc += p(rk)
        p(rk) = rc And &hFFFF
        rc = rc Shr 16
        rk += 1
    Wend

    ' Divide 128-bit product by 1,000,000 via two passes of /1000
    For pass As Integer = 0 To 1
        Dim remv As UInteger = 0
        For k As Integer = 7 To 0 Step -1
            Dim cur As UInteger = (remv Shl 16) Or p(k)
            p(k) = cur \ 1000
            remv = cur Mod 1000
        Next
    Next

    If p(4) <> 0 Or p(5) <> 0 Or p(6) <> 0 Or p(7) <> 0 Then Return FpErr()
    Dim rLo As UInteger = p(0) Or (p(1) Shl 16)
    Dim rHi As UInteger = p(2) Or (p(3) Shl 16)
    If rHi >= &h7CE66C50 Then Return FpErr()
    Return FpFromScaled(a.Sign Xor b.Sign, rHi, rLo)
End Function

' Divide two fixed-point numbers: (a * 1,000,000) / b
Function FpDiv(ByVal a As FpNum, ByVal b As FpNum) As FpNum
    If a.Err <> 0 Or b.Err <> 0 Then Return FpErr()
    If FpIsZero(b) <> 0 Then Return FpErr()
    If FpIsZero(a) <> 0 Then Return FpZero()

    ' Multiply 64-bit a by 1,000,000 into 96-bit (6 x 16-bit limbs)
    Dim m(0 To 5) As UInteger
    m(0) = a.Lo And &hFFFF : m(1) = a.Lo Shr 16
    m(2) = a.Hi And &hFFFF : m(3) = a.Hi Shr 16
    m(4) = 0 : m(5) = 0

    For pass As Integer = 0 To 1
        Dim cy As UInteger = 0
        For k As Integer = 0 To 5
            Dim v As UInteger = (m(k) * 1000) + cy
            m(k) = v And &hFFFF
            cy = v Shr 16
        Next
    Next

    Dim n0 As UInteger = m(0) Or (m(1) Shl 16)
    Dim n1 As UInteger = m(2) Or (m(3) Shl 16)
    Dim n2 As UInteger = m(4) Or (m(5) Shl 16)

    Dim remTop As UInteger = 0
    Dim remHi  As UInteger = 0
    Dim remLo  As UInteger = 0
    Dim q0 As UInteger = 0
    Dim q1 As UInteger = 0
    Dim q2 As UInteger = 0

    For bitIdx As Integer = 95 To 0 Step -1
        ' Extract next dividend bit
        Dim inBit As UInteger = 0
        If bitIdx >= 64 Then
            inBit = (n2 Shr (bitIdx - 64)) And 1
        ElseIf bitIdx >= 32 Then
            inBit = (n1 Shr (bitIdx - 32)) And 1
        Else
            inBit = (n0 Shr bitIdx) And 1
        End If

        ' Shift (remTop, remHi, remLo) left by 1
        remTop = (remTop Shl 1) Or (remHi Shr 31)
        remHi  = (remHi Shl 1) Or (remLo Shr 31)
        remLo  = (remLo Shl 1) Or inBit

        If remTop <> 0 Or U64Cmp(remHi, remLo, b.Hi, b.Lo) >= 0 Then
            Dim oldHi As UInteger = remHi
            Dim newHi As UInteger, newLo As UInteger
            U64Sub(remHi, remLo, b.Hi, b.Lo, newHi, newLo)
            If remTop <> 0 And newHi > oldHi Then remTop -= 1
            remHi = newHi : remLo = newLo
            If bitIdx >= 64 Then
                q2 = q2 Or (CUInt(1) Shl (bitIdx - 64))
            ElseIf bitIdx >= 32 Then
                q1 = q1 Or (CUInt(1) Shl (bitIdx - 32))
            Else
                q0 = q0 Or (CUInt(1) Shl bitIdx)
            End If
        End If
    Next

    ' Round to nearest if 2 * rem >= b
    Dim dTop As UInteger = remHi Shr 31
    Dim dHi  As UInteger = (remHi Shl 1) Or (remLo Shr 31)
    Dim dLo  As UInteger = remLo Shl 1
    If dTop <> 0 Or U64Cmp(dHi, dLo, b.Hi, b.Lo) >= 0 Then
        q0 += 1
        If q0 = 0 Then
            q1 += 1
            If q1 = 0 Then q2 += 1
        End If
    End If

    If q2 <> 0 Or q1 >= &h7CE66C50 Then Return FpErr()
    Return FpFromScaled(a.Sign Xor b.Sign, q1, q0)
End Function

' Parse ASCII decimal string (e.g. "-123.45") into FpNum
Function FpParse(ByVal s As UByte Ptr) As FpNum
    Dim i As Integer = 0
    Dim neg As UByte = 0
    If s[0] = 45 Then neg = 1 : i = 1
    Dim m(0 To 3) As UInteger
    m(0) = 0 : m(1) = 0 : m(2) = 0 : m(3) = 0
    Dim seenDot As Integer = 0
    Dim fracCnt As Integer = 0

    While s[i] <> 0
        Dim c As UByte = s[i]
        If c = 46 Then
            seenDot = 1
        ElseIf c >= 48 And c <= 57 Then
            If seenDot = 0 Or fracCnt < 6 Then
                Dim cy As UInteger = CUInt(c - 48)
                For k As Integer = 0 To 3
                    Dim v As UInteger = (m(k) * 10) + cy
                    m(k) = v And &hFFFF
                    cy = v Shr 16
                Next
                If cy <> 0 Then Return FpErr()
                If seenDot <> 0 Then fracCnt += 1
            End If
        End If
        i += 1
    Wend

    While fracCnt < 6
        Dim cy As UInteger = 0
        For k As Integer = 0 To 3
            Dim v As UInteger = (m(k) * 10) + cy
            m(k) = v And &hFFFF
            cy = v Shr 16
        Next
        If cy <> 0 Then Return FpErr()
        fracCnt += 1
    Wend

    Dim rLo As UInteger = m(0) Or (m(1) Shl 16)
    Dim rHi As UInteger = m(2) Or (m(3) Shl 16)
    If rHi >= &h7CE66C50 Then Return FpErr()
    Return FpFromScaled(neg, rHi, rLo)
End Function

' Format FpNum to clean decimal string (strips trailing fractional zeros)
Sub FpToStr(ByVal a As FpNum, ByVal dst As UByte Ptr, ByVal maxLen As Integer)
    If a.Err <> 0 Then
        StrCopyZ(dst, @"ERROR", maxLen)
        Exit Sub
    End If

    Dim m(0 To 3) As UInteger
    m(0) = a.Lo And &hFFFF : m(1) = a.Lo Shr 16
    m(2) = a.Hi And &hFFFF : m(3) = a.Hi Shr 16

    Dim digs(0 To 23) As UByte
    Dim nDig As Integer = 0
    Do
        Dim remv As UInteger = 0
        Dim anyNz As Integer = 0
        For k As Integer = 3 To 0 Step -1
            Dim cur As UInteger = (remv Shl 16) Or m(k)
            m(k) = cur \ 10
            remv = cur Mod 10
            If m(k) <> 0 Then anyNz = 1
        Next
        digs(nDig) = CUByte(remv + 48)
        nDig += 1
        If anyNz = 0 And nDig >= 7 Then Exit Do
    Loop While nDig < 22

    ' Trim trailing zeros in fractional part (digs 0..5)
    Dim fracStart As Integer = 0
    While fracStart < 6 And digs(fracStart) = 48
        fracStart += 1
    Wend

    Dim posIdx As Integer = 0
    If a.Sign <> 0 And (a.Hi <> 0 Or a.Lo <> 0) Then
        dst[posIdx] = 45 : posIdx += 1
    End If

    ' Integer part: digs(nDig-1 .. 6)
    For k As Integer = nDig - 1 To 6 Step -1
        If posIdx < maxLen - 1 Then
            dst[posIdx] = digs(k) : posIdx += 1
        End If
    Next

    ' Fractional part: digs(5 .. fracStart)
    If fracStart < 6 Then
        If posIdx < maxLen - 1 Then dst[posIdx] = 46 : posIdx += 1
        For k As Integer = 5 To fracStart Step -1
            If posIdx < maxLen - 1 Then
                dst[posIdx] = digs(k) : posIdx += 1
            End If
        Next
    End If
    dst[posIdx] = 0
End Sub

' ============================================================================
' Software Scientific Math Library (Built purely on FpAdd/FpSub/FpMul/FpDiv)
' ============================================================================
Function FpConstPi() As FpNum
    Return FpFromScaled(0, 0, 3141593) ' 3.141593
End Function

Function FpConstE() As FpNum
    Return FpFromScaled(0, 0, 2718282) ' 2.718282
End Function

Function FpConstLn2() As FpNum
    Return FpFromScaled(0, 0, 693147)  ' 0.693147
End Function

Function FpConstLn10() As FpNum
    Return FpFromScaled(0, 0, 2302585) ' 2.302585
End Function

Function FpSqrt(ByVal x As FpNum) As FpNum
    If x.Err <> 0 Or x.Sign <> 0 Then Return FpErr()
    If FpIsZero(x) <> 0 Then Return FpZero()

    Dim g As FpNum = x
    Dim one As FpNum = FpFromInt(1)
    Dim two As FpNum = FpFromInt(2)
    If FpCmp(g, one) < 0 Then g = one
    ' Scale initial guess closer by halving while g*g > x*4
    Dim big As FpNum = FpFromInt(1000)
    While FpCmp(g, big) > 0
        g = FpDiv(g, FpFromInt(10))
    Wend
    For i As Integer = 0 To 27
        Dim q As FpNum = FpDiv(x, g)
        If q.Err <> 0 Then Return FpErr()
        g = FpDiv(FpAdd(g, q), two)
    Next
    Return g
End Function

Function FpSinRad(ByVal x As FpNum) As FpNum
    If x.Err <> 0 Then Return FpErr()
    Dim pi As FpNum = FpConstPi()
    Dim twoPi As FpNum = FpAdd(pi, pi)
    Dim halfPi As FpNum = FpDiv(pi, FpFromInt(2))

    ' Range-reduce x into [-pi, pi]
    Dim neg As UByte = x.Sign
    Dim ax As FpNum = FpAbs(x)
    If FpCmp(ax, twoPi) >= 0 Then
        Dim k As FpNum = FpDiv(ax, twoPi)
        ' Floor(k) by truncating fractional part
        Dim remv As UInteger = 0
        Dim m(0 To 3) As UInteger
        m(0) = k.Lo And &hFFFF : m(1) = k.Lo Shr 16
        m(2) = k.Hi And &hFFFF : m(3) = k.Hi Shr 16
        For pass As Integer = 0 To 1
            remv = 0
            For j As Integer = 3 To 0 Step -1
                Dim cur As UInteger = (remv Shl 16) Or m(j)
                m(j) = cur \ 1000
                remv = cur Mod 1000
            Next
        Next
        Dim kInt As FpNum = FpFromInt(CInt(m(0) Or (m(1) Shl 16)))
        ax = FpSub(ax, FpMul(kInt, twoPi))
    End If
    If FpCmp(ax, pi) > 0 Then
        ax = FpSub(ax, pi)
        neg = neg Xor 1
    End If
    If FpCmp(ax, halfPi) > 0 Then
        ax = FpSub(pi, ax)
    End If

    ' 7-term Taylor series: x - x^3/3! + x^5/5! - ...
    Dim x2 As FpNum = FpMul(ax, ax)
    Dim term As FpNum = ax
    Dim sum As FpNum = ax
    For n As Integer = 1 To 6
        Dim d As Integer = (2 * n) * (2 * n + 1)
        term = FpDiv(FpMul(term, x2), FpFromInt(d))
        If (n And 1) <> 0 Then
            sum = FpSub(sum, term)
        Else
            sum = FpAdd(sum, term)
        End If
    Next
    If neg <> 0 Then sum = FpNeg(sum)
    Return sum
End Function

Function FpCosRad(ByVal x As FpNum) As FpNum
    Dim halfPi As FpNum = FpDiv(FpConstPi(), FpFromInt(2))
    Return FpSinRad(FpAdd(x, halfPi))
End Function

Function FpAngleToRad(ByVal x As FpNum) As FpNum
    If UseRadians <> 0 Then Return x
    Return FpDiv(FpMul(x, FpConstPi()), FpFromInt(180))
End Function

Function FpLn(ByVal x As FpNum) As FpNum
    If x.Err <> 0 Or x.Sign <> 0 Or FpIsZero(x) <> 0 Then Return FpErr()
    Dim k As Integer = 0
    Dim two As FpNum = FpFromInt(2)
    Dim hiB As FpNum = FpFromScaled(0, 0, 1500000) ' 1.5
    Dim loB As FpNum = FpFromScaled(0, 0, 750000)  ' 0.75
    Dim v As FpNum = x

    While FpCmp(v, hiB) > 0
        v = FpDiv(v, two)
        k += 1
    Wend
    While FpCmp(v, loB) < 0
        v = FpMul(v, two)
        k -= 1
    Wend

    Dim one As FpNum = FpFromInt(1)
    Dim u As FpNum = FpDiv(FpSub(v, one), FpAdd(v, one))
    Dim u2 As FpNum = FpMul(u, u)
    Dim term As FpNum = u
    Dim sum As FpNum = u
    For n As Integer = 1 To 6
        term = FpMul(term, u2)
        sum = FpAdd(sum, FpDiv(term, FpFromInt((2 * n) + 1)))
    Next
    sum = FpMul(sum, two)
    If k <> 0 Then
        sum = FpAdd(sum, FpMul(FpFromInt(k), FpConstLn2()))
    End If
    Return sum
End Function

Function FpExp(ByVal x As FpNum) As FpNum
    If x.Err <> 0 Then Return FpErr()
    Dim lim As FpNum = FpFromInt(29)
    If FpCmp(FpAbs(x), lim) > 0 Then Return FpErr()

    Dim neg As UByte = x.Sign
    Dim v As FpNum = FpAbs(x)
    Dim half As FpNum = FpFromScaled(0, 0, 500000)
    Dim two As FpNum = FpFromInt(2)
    Dim shifts As Integer = 0
    While FpCmp(v, half) > 0 And shifts < 10
        v = FpDiv(v, two)
        shifts += 1
    Wend

    Dim sum As FpNum = FpFromInt(1)
    Dim term As FpNum = FpFromInt(1)
    For n As Integer = 1 To 9
        term = FpDiv(FpMul(term, v), FpFromInt(n))
        sum = FpAdd(sum, term)
    Next
    For s As Integer = 1 To shifts
        sum = FpMul(sum, sum)
        If sum.Err <> 0 Then Return FpErr()
    Next
    If neg <> 0 Then
        Return FpDiv(FpFromInt(1), sum)
    End If
    Return sum
End Function

Function FpPow(ByVal baseVal As FpNum, ByVal expVal As FpNum) As FpNum
    If baseVal.Err <> 0 Or expVal.Err <> 0 Then Return FpErr()
    If FpIsZero(expVal) <> 0 Then Return FpFromInt(1)
    If FpIsZero(baseVal) <> 0 Then
        If expVal.Sign <> 0 Then Return FpErr()
        Return FpZero()
    End If

    ' Check if expVal is an exact small integer (|e| <= 20)
    If expVal.Hi = 0 And (expVal.Lo Mod 1000000) = 0 Then
        Dim ei As Integer = CInt(expVal.Lo \ 1000000)
        If ei <= 20 Then
            Dim res As FpNum = FpFromInt(1)
            For i As Integer = 1 To ei
                res = FpMul(res, baseVal)
                If res.Err <> 0 Then Return FpErr()
            Next
            If expVal.Sign <> 0 Then res = FpDiv(FpFromInt(1), res)
            Return res
        End If
    End If

    If baseVal.Sign <> 0 Then Return FpErr()
    Return FpExp(FpMul(expVal, FpLn(baseVal)))
End Function

Function FpFactorial(ByVal x As FpNum) As FpNum
    If x.Err <> 0 Or x.Sign <> 0 Then Return FpErr()
    If x.Hi <> 0 Or (x.Lo Mod 1000000) <> 0 Then Return FpErr()
    Dim n As Integer = CInt(x.Lo \ 1000000)
    If n > 15 Then Return FpErr()
    Dim res As FpNum = FpFromInt(1)
    For i As Integer = 2 To n
        res = FpMul(res, FpFromInt(i))
    Next
    Return res
End Function

' ============================================================================
' 8-Bit Framebuffer Drawing Primitives & 7-Segment VFD Display Renderer
' ============================================================================
Sub PutPx(ByVal x As Integer, ByVal y As Integer, ByVal col As UByte)
    If x >= 0 And x < ScrW And y >= 0 And y < ScrH Then
        Fb((y * ScrW) + x) = col
    End If
End Sub

Sub FillRect(ByVal x As Integer, ByVal y As Integer, ByVal w As Integer, ByVal h As Integer, ByVal col As UByte)
    Dim x0 As Integer = x
    Dim y0 As Integer = y
    Dim x1 As Integer = x + w - 1
    Dim y1 As Integer = y + h - 1
    If x0 < 0 Then x0 = 0
    If y0 < 0 Then y0 = 0
    If x1 >= ScrW Then x1 = ScrW - 1
    If y1 >= ScrH Then y1 = ScrH - 1
    If x0 > x1 Or y0 > y1 Then Exit Sub
    For py As Integer = y0 To y1
        Dim rowOff As Integer = py * ScrW
        For px As Integer = x0 To x1
            Fb(rowOff + px) = col
        Next
    Next
End Sub

Sub DrawRect(ByVal x As Integer, ByVal y As Integer, ByVal w As Integer, ByVal h As Integer, ByVal col As UByte)
    FillRect(x, y, w, 1, col)
    FillRect(x, y + h - 1, w, 1, col)
    FillRect(x, y, 1, h, col)
    FillRect(x + w - 1, y, 1, h, col)
End Sub

Sub DrawBevelBox(ByVal x As Integer, ByVal y As Integer, ByVal w As Integer, ByVal h As Integer, ByVal bg As UByte, ByVal hi As UByte, ByVal lo As UByte)
    FillRect(x, y, w, h, bg)
    FillRect(x, y, w, 2, hi)
    FillRect(x, y, 2, h, hi)
    FillRect(x, y + h - 2, w, 2, lo)
    FillRect(x + w - 2, y, 2, h, lo)
End Sub

Sub DrawChar5x7(ByVal px As Integer, ByVal py As Integer, ByVal ch As UByte, ByVal col As UByte, ByVal scale As Integer)
    If ch < 32 Or ch > 126 Then Exit Sub
    Dim gBase As Integer = (CInt(ch) - 32) * 7
    For gy As Integer = 0 To 6
        Dim rowBits As UByte = Font5x7(gBase + gy)
        For gx As Integer = 0 To 4
            If (rowBits And (CUByte(&h10) Shr gx)) <> 0 Then
                If scale = 1 Then
                    PutPx(px + gx, py + gy, col)
                Else
                    FillRect(px + (gx * scale), py + (gy * scale), scale, scale, col)
                End If
            End If
        Next
    Next
End Sub

Sub DrawText(ByVal x As Integer, ByVal y As Integer, ByVal s As ZString Ptr, ByVal col As UByte, ByVal scale As Integer)
    Dim p As UByte Ptr = Cast(UByte Ptr, s)
    Dim stepX As Integer = 6 * scale
    Dim cx As Integer = x
    Dim i As Integer = 0
    While p[i] <> 0
        DrawChar5x7(cx, y, p[i], col, scale)
        cx += stepX
        i += 1
    Wend
End Sub

Sub DrawTextRight(ByVal rightX As Integer, ByVal y As Integer, ByVal s As ZString Ptr, ByVal col As UByte, ByVal scale As Integer)
    Dim p As UByte Ptr = Cast(UByte Ptr, s)
    Dim w As Integer = StrLenZ(p) * (6 * scale)
    DrawText(rightX - w, y, s, col, scale)
End Sub

Sub DrawTextCenter(ByVal cx As Integer, ByVal y As Integer, ByVal s As ZString Ptr, ByVal col As UByte, ByVal scale As Integer)
    Dim p As UByte Ptr = Cast(UByte Ptr, s)
    Dim w As Integer = StrLenZ(p) * (6 * scale)
    DrawText(cx - (w \ 2), y, s, col, scale)
End Sub

' 7-Segment bitmask: bit0=a(top), bit1=b(TR), bit2=c(BR), bit3=d(bot), bit4=e(BL), bit5=f(TL), bit6=g(mid)
Function SegMaskForChar(ByVal ch As UByte) As UByte
    If ch = 48 Then Return &h3F ' 0
    If ch = 49 Then Return &h06 ' 1
    If ch = 50 Then Return &h5B ' 2
    If ch = 51 Then Return &h4F ' 3
    If ch = 52 Then Return &h66 ' 4
    If ch = 53 Then Return &h6D ' 5
    If ch = 54 Then Return &h7D ' 6
    If ch = 55 Then Return &h07 ' 7
    If ch = 56 Then Return &h7F ' 8
    If ch = 57 Then Return &h6F ' 9
    If ch = 45 Then Return &h40 ' -
    If ch = 69 Then Return &h79 ' E
    If ch = 82 Then Return &h50 ' r
    If ch = 79 Then Return &h5C ' o
    Return 0
End Function

Sub DrawVfdDigit(ByVal x As Integer, ByVal y As Integer, ByVal dw As Integer, ByVal dh As Integer, ByVal mask As UByte, ByVal hasDot As Integer, ByVal onCol As UByte)
    Dim t As Integer = 3
    If dw < 14 Then t = 2
    Dim midY As Integer = y + (dh \ 2) - (t \ 2)
    Dim halfH As Integer = (dh \ 2) - t

    ' a (top)
    FillRect(x + t, y, dw - (2 * t), t, IIf((mask And &h01) <> 0, onCol, C_VFD_DIM))
    ' b (top-right)
    FillRect(x + dw - t, y + t, t, halfH, IIf((mask And &h02) <> 0, onCol, C_VFD_DIM))
    ' c (bottom-right)
    FillRect(x + dw - t, midY + t, t, halfH, IIf((mask And &h04) <> 0, onCol, C_VFD_DIM))
    ' d (bottom)
    FillRect(x + t, y + dh - t, dw - (2 * t), t, IIf((mask And &h08) <> 0, onCol, C_VFD_DIM))
    ' e (bottom-left)
    FillRect(x, midY + t, t, halfH, IIf((mask And &h10) <> 0, onCol, C_VFD_DIM))
    ' f (top-left)
    FillRect(x, y + t, t, halfH, IIf((mask And &h20) <> 0, onCol, C_VFD_DIM))
    ' g (middle)
    FillRect(x + t, midY, dw - (2 * t), t, IIf((mask And &h40) <> 0, onCol, C_VFD_DIM))

    If hasDot <> 0 Then
        FillRect(x + dw + 2, y + dh - t, t, t, onCol)
    End If
End Sub

Sub DrawVfdNumber(ByVal x As Integer, ByVal y As Integer, ByVal w As Integer, ByVal h As Integer, ByVal numStr As UByte Ptr)
    Dim slots As Integer = 13
    Dim cellW As Integer = (w - 16) \ slots
    Dim dw As Integer = cellW - 7
    If dw > 16 Then dw = 16
    Dim dh As Integer = h - 10
    If dh > 32 Then dh = 32
    Dim topY As Integer = y + ((h - dh) \ 2)

    ' Parse characters + decimal flags into right-aligned slots
    Dim slotCh(0 To 15) As UByte
    Dim slotDot(0 To 15) As UByte
    For i As Integer = 0 To 15
        slotCh(i) = 0 : slotDot(i) = 0
    Next

    Dim sLen As Integer = StrLenZ(numStr)
    Dim posIdx As Integer = slots - 1
    Dim i As Integer = sLen - 1
    While i >= 0 And posIdx >= 0
        If numStr[i] = 46 Then
            slotDot(posIdx) = 1
        Else
            slotCh(posIdx) = numStr[i]
            posIdx -= 1
        End If
        i -= 1
    Wend

    Dim col As UByte = IIf(CalcErr <> 0, C_VFD_AMBER, C_VFD_ON)
    Dim startX As Integer = x + w - 10 - (slots * cellW)
    For s As Integer = 0 To slots - 1
        Dim mask As UByte = SegMaskForChar(slotCh(s))
        DrawVfdDigit(startX + (s * cellW), topY, dw, dh, mask, CInt(slotDot(s)), col)
    Next
End Sub

' ============================================================================
' Paper Tape Management & Export (SHELF:TAPE.TXT / GARAGE:LPT1.PRN)
' ============================================================================
Sub TapePushRaw(ByVal txt As ZString Ptr, ByVal isRed As UByte, ByVal isRule As UByte)
    If TapeCount >= MAX_TAPE_LINES Then
        For i As Integer = 0 To MAX_TAPE_LINES - 2
            Tape(i) = Tape(i + 1)
        Next
        TapeCount = MAX_TAPE_LINES - 1
    End If
    StrCopyZ(@Tape(TapeCount).Text(0), txt, 28)
    Tape(TapeCount).IsRed = isRed
    Tape(TapeCount).IsRule = isRule
    TapeCount += 1
End Sub

Sub TapePrintEntry(ByVal v As FpNum, ByVal sym As ZString Ptr, ByVal forceRed As UByte)
    Dim numBuf(0 To 23) As UByte
    FpToStr(v, @numBuf(0), 22)
    Dim lineBuf(0 To 27) As UByte
    StrCopyZ(@lineBuf(0), Cast(ZString Ptr, @numBuf(0)), 24)
    StrAppendZ(@lineBuf(0), @" ", 28)
    StrAppendZ(@lineBuf(0), sym, 28)
    Dim redFlag As UByte = forceRed
    If v.Sign <> 0 Or v.Err <> 0 Then redFlag = 1
    TapePushRaw(Cast(ZString Ptr, @lineBuf(0)), redFlag, 0)
End Sub

Sub TapeResetWithHeader()
    TapeCount = 0
    TapePushRaw(@"--- HOME CALC ---", 0, 1)
End Sub

Sub TriggerPaperTear()
    If TearAnimStep = 0 Then
        TearAnimStep = 1
        TearAnimTick = SysGetTicks()
        NeedsRedraw = 1
    End If
End Sub

Function ExportTapeToFile(ByVal path As ZString Ptr) As Integer
    Dim posIdx As Integer = 0
    For i As Integer = 0 To TapeCount - 1
        Dim s As UByte Ptr = @Tape(i).Text(0)
        Dim sLen As Integer = StrLenZ(s)
        ' Right-align to 24 columns for clean printout
        Dim pad As Integer = 24 - sLen
        If Tape(i).IsRule <> 0 Then pad = 0
        For p As Integer = 1 To pad
            If posIdx < 4090 Then ExportBuf(posIdx) = 32 : posIdx += 1
        Next
        For k As Integer = 0 To sLen - 1
            If posIdx < 4090 Then ExportBuf(posIdx) = s[k] : posIdx += 1
        Next
        If posIdx < 4090 Then ExportBuf(posIdx) = 13 : posIdx += 1
        If posIdx < 4090 Then ExportBuf(posIdx) = 10 : posIdx += 1
    Next
    If posIdx = 0 Then Return 0

    Dim fd As Integer = SysFileOpen(Cast(UByte Ptr, path), HFS_MODE_WRITE, CUInt(posIdx))
    If fd < 0 Then Return 0
    Dim w As Integer = SysFileWrite(fd, @ExportBuf(0), CUInt(posIdx))
    Dim cl As Integer = SysFileClose(fd)
    If w <> posIdx Or cl <> 0 Then Return 0
    Return 1
End Function

' ============================================================================
' Calculator Core Logic
' ============================================================================
Function OpChar(ByVal op As UByte) As ZString Ptr
    If op = OP_ADD Then Return @"+"
    If op = OP_SUB Then Return @"-"
    If op = OP_MUL Then Return @"x"
    If op = OP_DIV Then Return @"/"
    If op = OP_POW Then Return @"^"
    Return @" "
End Function

Sub SyncEntryFromVal(ByVal v As FpNum)
    FpToStr(v, @EntryBuf(0), 22)
    EntryLen = StrLenZ(@EntryBuf(0))
    HasDecimal = 0
    For i As Integer = 0 To EntryLen - 1
        If EntryBuf(i) = 46 Then HasDecimal = 1
    Next
End Sub

Sub CalcClearAll()
    AccVal = FpZero()
    CurVal = FpZero()
    PendingOp = OP_NONE
    EnteringNew = 1
    HasDecimal = 0
    CalcErr = 0
    LastOpSymbol = 0
    StrCopyZ(@EntryBuf(0), @"0", 24)
    EntryLen = 1
    ExprLine(0) = 0
    NeedsRedraw = 1
End Sub

Sub CalcClearEntry()
    CurVal = FpZero()
    EnteringNew = 1
    HasDecimal = 0
    CalcErr = 0
    StrCopyZ(@EntryBuf(0), @"0", 24)
    EntryLen = 1
    NeedsRedraw = 1
End Sub

Sub CommitEntryToCurVal()
    CurVal = FpParse(@EntryBuf(0))
    If CurVal.Err <> 0 Then CalcErr = 1
End Sub

Function ApplyBinaryOp(ByVal a As FpNum, ByVal b As FpNum, ByVal op As UByte) As FpNum
    If op = OP_ADD Then Return FpAdd(a, b)
    If op = OP_SUB Then Return FpSub(a, b)
    If op = OP_MUL Then Return FpMul(a, b)
    If op = OP_DIV Then Return FpDiv(a, b)
    If op = OP_POW Then Return FpPow(a, b)
    Return b
End Function

Sub CalcAppendDigit(ByVal d As UByte)
    If CalcErr <> 0 Then CalcClearAll()
    If EnteringNew <> 0 Then
        EntryBuf(0) = d
        EntryBuf(1) = 0
        EntryLen = 1
        EnteringNew = 0
        HasDecimal = 0
    Else
        If EntryLen = 1 And EntryBuf(0) = 48 Then
            EntryBuf(0) = d
        ElseIf EntryLen < 12 Then
            EntryBuf(EntryLen) = d
            EntryLen += 1
            EntryBuf(EntryLen) = 0
        End If
    End If
    CommitEntryToCurVal()
    NeedsRedraw = 1
End Sub

Sub CalcAppendDot()
    If CalcErr <> 0 Then CalcClearAll()
    If EnteringNew <> 0 Then
        StrCopyZ(@EntryBuf(0), @"0.", 24)
        EntryLen = 2
        EnteringNew = 0
        HasDecimal = 1
    ElseIf HasDecimal = 0 And EntryLen < 11 Then
        EntryBuf(EntryLen) = 46
        EntryLen += 1
        EntryBuf(EntryLen) = 0
        HasDecimal = 1
    End If
    CommitEntryToCurVal()
    NeedsRedraw = 1
End Sub

Sub CalcBackspace()
    If CalcErr <> 0 Then CalcClearAll() : Exit Sub
    If EnteringNew <> 0 Then Exit Sub
    If EntryLen > 1 Then
        EntryLen -= 1
        If EntryBuf(EntryLen) = 46 Then HasDecimal = 0
        EntryBuf(EntryLen) = 0
        If EntryLen = 1 And EntryBuf(0) = 45 Then
            StrCopyZ(@EntryBuf(0), @"0", 24)
            EntryLen = 1
            EnteringNew = 1
        End If
    Else
        StrCopyZ(@EntryBuf(0), @"0", 24)
        EntryLen = 1
        EnteringNew = 1
    End If
    CommitEntryToCurVal()
    NeedsRedraw = 1
End Sub

Sub CalcOperator(ByVal op As UByte)
    If CalcErr <> 0 Then Exit Sub
    CommitEntryToCurVal()

    If PendingOp = OP_NONE Then
        AccVal = CurVal
        TapePrintEntry(CurVal, OpChar(op), IIf(op = OP_SUB, 1, 0))
    ElseIf EnteringNew = 0 Then
        TapePrintEntry(CurVal, OpChar(op), IIf(op = OP_SUB, 1, 0))
        AccVal = ApplyBinaryOp(AccVal, CurVal, PendingOp)
        If AccVal.Err <> 0 Then
            CalcErr = 1
            StrCopyZ(@EntryBuf(0), @"ERROR", 24)
            PendingOp = OP_NONE
            NeedsRedraw = 1
            Exit Sub
        End If
        CurVal = AccVal
        SyncEntryFromVal(AccVal)
    End If

    PendingOp = op
    EnteringNew = 1
    HasDecimal = 0

    Dim tmp(0 To 23) As UByte
    FpToStr(AccVal, @tmp(0), 22)
    StrCopyZ(@ExprLine(0), Cast(ZString Ptr, @tmp(0)), 48)
    StrAppendZ(@ExprLine(0), @" ", 48)
    StrAppendZ(@ExprLine(0), OpChar(op), 48)
    NeedsRedraw = 1
End Sub

Sub CalcEquals()
    If CalcErr <> 0 Then Exit Sub
    CommitEntryToCurVal()
    If PendingOp <> OP_NONE Then
        TapePrintEntry(CurVal, @"=", 0)
        Dim res As FpNum = ApplyBinaryOp(AccVal, CurVal, PendingOp)
        If res.Err <> 0 Then
            CalcErr = 1
            StrCopyZ(@EntryBuf(0), @"ERROR", 24)
            TapePushRaw(@"ERROR", 1, 0)
            PendingOp = OP_NONE
            NeedsRedraw = 1
            Exit Sub
        End If

        Dim aStr(0 To 23) As UByte, bStr(0 To 23) As UByte
        FpToStr(AccVal, @aStr(0), 20)
        FpToStr(CurVal, @bStr(0), 20)
        StrCopyZ(@ExprLine(0), Cast(ZString Ptr, @aStr(0)), 48)
        StrAppendZ(@ExprLine(0), @" ", 48)
        StrAppendZ(@ExprLine(0), OpChar(PendingOp), 48)
        StrAppendZ(@ExprLine(0), @" ", 48)
        StrAppendZ(@ExprLine(0), Cast(ZString Ptr, @bStr(0)), 48)
        StrAppendZ(@ExprLine(0), @" =", 48)

        AccVal = res
        CurVal = res
        SyncEntryFromVal(res)
        TapePushRaw(@"------------------", 0, 1)
        TapePrintEntry(res, @"*", IIf(res.Sign <> 0, 1, 0))
        TapePushRaw(@"", 0, 0)
        PendingOp = OP_NONE
        EnteringNew = 1
        HasDecimal = 0
    Else
        TapePrintEntry(CurVal, @"*", IIf(CurVal.Sign <> 0, 1, 0))
        EnteringNew = 1
    End If
    NeedsRedraw = 1
End Sub

Sub CalcSubtotal()
    If CalcErr <> 0 Then Exit Sub
    CommitEntryToCurVal()
    Dim subVal As FpNum = CurVal
    If PendingOp <> OP_NONE And EnteringNew = 0 Then
        subVal = ApplyBinaryOp(AccVal, CurVal, PendingOp)
        If subVal.Err = 0 Then
            AccVal = subVal
            CurVal = subVal
            SyncEntryFromVal(subVal)
            EnteringNew = 1
        End If
    ElseIf PendingOp <> OP_NONE Then
        subVal = AccVal
    End If
    TapePushRaw(@"------------------", 0, 1)
    TapePrintEntry(subVal, @"S", 1) ' Classic red ink for subtotal
    NeedsRedraw = 1
End Sub

Sub CalcUnary(ByVal act As UByte)
    If CalcErr <> 0 And act <> ACT_PI And act <> ACT_E Then Exit Sub
    CommitEntryToCurVal()
    Dim res As FpNum = CurVal
    Dim tag As ZString Ptr = @""

    If act = ACT_NEGATE Then
        res = FpNeg(CurVal)
        CurVal = res
        SyncEntryFromVal(res)
        NeedsRedraw = 1
        Exit Sub
    ElseIf act = ACT_PERCENT Then
        res = FpDiv(CurVal, FpFromInt(100))
        If PendingOp = OP_ADD Or PendingOp = OP_SUB Then
            res = FpMul(AccVal, res)
        End If
        tag = @"%"
    ElseIf act = ACT_SIN Then
        res = FpSinRad(FpAngleToRad(CurVal)) : tag = @"SIN"
    ElseIf act = ACT_COS Then
        res = FpCosRad(FpAngleToRad(CurVal)) : tag = @"COS"
    ElseIf act = ACT_TAN Then
        Dim rAngle As FpNum = FpAngleToRad(CurVal)
        Dim cVal As FpNum = FpCosRad(rAngle)
        If FpIsZero(cVal) <> 0 Then res = FpErr() Else res = FpDiv(FpSinRad(rAngle), cVal)
        tag = @"TAN"
    ElseIf act = ACT_LN Then
        res = FpLn(CurVal) : tag = @"LN"
    ElseIf act = ACT_LOG10 Then
        res = FpDiv(FpLn(CurVal), FpConstLn10()) : tag = @"LOG"
    ElseIf act = ACT_EXP Then
        res = FpExp(CurVal) : tag = @"e^x"
    ElseIf act = ACT_POW10 Then
        res = FpExp(FpMul(CurVal, FpConstLn10())) : tag = @"10^x"
    ElseIf act = ACT_SQR Then
        res = FpMul(CurVal, CurVal) : tag = @"x^2"
    ElseIf act = ACT_SQRT Then
        res = FpSqrt(CurVal) : tag = @"SQRT"
    ElseIf act = ACT_INV Then
        res = FpDiv(FpFromInt(1), CurVal) : tag = @"1/x"
    ElseIf act = ACT_FACT Then
        res = FpFactorial(CurVal) : tag = @"n!"
    ElseIf act = ACT_PI Then
        CalcErr = 0 : res = FpConstPi() : tag = @"PI"
    ElseIf act = ACT_E Then
        CalcErr = 0 : res = FpConstE() : tag = @"e"
    End If

    If res.Err <> 0 Then
        CalcErr = 1
        StrCopyZ(@EntryBuf(0), @"ERROR", 24)
        TapePushRaw(@"ERROR", 1, 0)
    Else
        Dim argStr(0 To 23) As UByte
        FpToStr(CurVal, @argStr(0), 20)
        If act = ACT_PI Or act = ACT_E Then
            StrCopyZ(@ExprLine(0), tag, 48)
        Else
            StrCopyZ(@ExprLine(0), tag, 48)
            StrAppendZ(@ExprLine(0), @"(", 48)
            StrAppendZ(@ExprLine(0), Cast(ZString Ptr, @argStr(0)), 48)
            StrAppendZ(@ExprLine(0), @")", 48)
        End If
        CurVal = res
        SyncEntryFromVal(res)
        EnteringNew = 1
        If CurView = VIEW_PRINT Then
            TapePrintEntry(res, tag, IIf(res.Sign <> 0, 1, 0))
        End If
    End If
    NeedsRedraw = 1
End Sub

Sub ExecuteAction(ByVal act As UByte, ByVal param As UByte)
    If act = ACT_DIGIT Then
        CalcAppendDigit(param)
    ElseIf act = ACT_DBLZERO Then
        CalcAppendDigit(48) : CalcAppendDigit(48)
    ElseIf act = ACT_DOT Then
        CalcAppendDot()
    ElseIf act = ACT_OP Then
        CalcOperator(param)
    ElseIf act = ACT_EQ Then
        CalcEquals()
    ElseIf act = ACT_CLEAR_ALL Then
        CalcClearAll()
        SetStatus(@"Cleared calculation", 120)
    ElseIf act = ACT_CLEAR_ENTRY Then
        CalcClearEntry()
    ElseIf act = ACT_BACKSPACE Then
        CalcBackspace()
    ElseIf act = ACT_SUBTOTAL Then
        CalcSubtotal()
    ElseIf act = ACT_FEED Then
        TapePushRaw(@"", 0, 0)
        NeedsRedraw = 1
    ElseIf act = ACT_TEAR Then
        TriggerPaperTear()
    ElseIf act = ACT_MC Then
        MemVal = FpZero()
        SetStatus(@"Memory cleared", 120)
    ElseIf act = ACT_MR Then
        CalcErr = 0
        CurVal = MemVal
        SyncEntryFromVal(MemVal)
        EnteringNew = 1
        NeedsRedraw = 1
    ElseIf act = ACT_MPLUS Then
        If CalcErr = 0 Then
            CommitEntryToCurVal()
            MemVal = FpAdd(MemVal, CurVal)
            TapePrintEntry(CurVal, @"M+", 0)
            EnteringNew = 1
            SetStatus(@"Added to memory", 120)
        End If
    ElseIf act = ACT_MMINUS Then
        If CalcErr = 0 Then
            CommitEntryToCurVal()
            MemVal = FpSub(MemVal, CurVal)
            TapePrintEntry(CurVal, @"M-", 1)
            EnteringNew = 1
            SetStatus(@"Subtracted from memory", 120)
        End If
    ElseIf act = ACT_DEGRAD Then
        UseRadians = UseRadians Xor 1
        SetStatus(IIf(UseRadians <> 0, @"Angle mode: RADIANS", @"Angle mode: DEGREES"), 140)
    Else
        CalcUnary(act)
    End If
End Sub

' ============================================================================
' Dynamic View Layout Builder (Print, Minimal, Scientific)
' ============================================================================
Sub AddBtn(ByVal x As Integer, ByVal y As Integer, ByVal w As Integer, ByVal h As Integer, ByVal act As UByte, ByVal param As UByte, ByVal style As UByte, ByVal lbl As ZString Ptr)
    If BtnCount >= MAX_BUTTONS Then Exit Sub
    Btns(BtnCount).X     = CShort(x)
    Btns(BtnCount).Y     = CShort(y)
    Btns(BtnCount).W     = CShort(w)
    Btns(BtnCount).H     = CShort(h)
    Btns(BtnCount).Act   = act
    Btns(BtnCount).Param = param
    Btns(BtnCount).Style = style
    StrCopyZ(@Btns(BtnCount).Label(0), lbl, 8)
    BtnCount += 1
End Sub

Sub GetChassisRect(ByRef cx As Integer, ByRef cy As Integer, ByRef cw As Integer, ByRef ch As Integer)
    Dim deskH As Integer = ScrH - BAR_TOP_H - BAR_BOT_H
    If CurView = VIEW_PRINT Then
        cw = 404
        ch = 338
        cx = (ScrW - cw) \ 2
        ' Leave ~190 px above chassis for the visible paper roll + rising tape
        Dim totalH As Integer = ch + 186
        cy = BAR_TOP_H + ((deskH - totalH) \ 2) + 186
    ElseIf CurView = VIEW_MINIMAL Then
        cw = 328
        ch = 392
        cx = (ScrW - cw) \ 2
        cy = BAR_TOP_H + ((deskH - ch) \ 2)
    Else
        cw = 620
        ch = 398
        cx = (ScrW - cw) \ 2
        cy = BAR_TOP_H + ((deskH - ch) \ 2)
    End If
End Sub

Sub RebuildButtons()
    BtnCount = 0
    Dim cx As Integer, cy As Integer, cw As Integer, ch As Integer
    GetChassisRect(cx, cy, cw, ch)

    If CurView = VIEW_PRINT Then
        ' Top utility row (6 buttons)
        Dim ux As Integer = cx + 18
        Dim uy As Integer = cy + 92
        Dim uw As Integer = 58
        Dim ug As Integer = 4
        AddBtn(ux + (0 * (uw + ug)), uy, uw, 28, ACT_FEED,     0, 4, @"FEED")
        AddBtn(ux + (1 * (uw + ug)), uy, uw, 28, ACT_SUBTOTAL, 0, 4, @"SUB")
        AddBtn(ux + (2 * (uw + ug)), uy, uw, 28, ACT_MC,       0, 4, @"MC")
        AddBtn(ux + (3 * (uw + ug)), uy, uw, 28, ACT_MR,       0, 4, @"MR")
        AddBtn(ux + (4 * (uw + ug)), uy, uw, 28, ACT_MPLUS,    0, 4, @"M+")
        AddBtn(ux + (5 * (uw + ug)), uy, uw, 28, ACT_MMINUS,   0, 4, @"M-")

        ' Main 5x4 printing keypad
        Dim kx As Integer = cx + 18
        Dim ky As Integer = cy + 130
        Dim kw As Integer = 68
        Dim kh As Integer = 42
        Dim kg As Integer = 7

        ' Row 0: 7 8 9 / C
        AddBtn(kx + (0 * (kw + kg)), ky + (0 * (kh + kg)), kw, kh, ACT_DIGIT,     55,     0, @"7")
        AddBtn(kx + (1 * (kw + kg)), ky + (0 * (kh + kg)), kw, kh, ACT_DIGIT,     56,     0, @"8")
        AddBtn(kx + (2 * (kw + kg)), ky + (0 * (kh + kg)), kw, kh, ACT_DIGIT,     57,     0, @"9")
        AddBtn(kx + (3 * (kw + kg)), ky + (0 * (kh + kg)), kw, kh, ACT_OP,        OP_DIV, 1, @"/")
        AddBtn(kx + (4 * (kw + kg)), ky + (0 * (kh + kg)), kw, kh, ACT_CLEAR_ALL, 0,      2, @"AC")

        ' Row 1: 4 5 6 * CE
        AddBtn(kx + (0 * (kw + kg)), ky + (1 * (kh + kg)), kw, kh, ACT_DIGIT,       52,     0, @"4")
        AddBtn(kx + (1 * (kw + kg)), ky + (1 * (kh + kg)), kw, kh, ACT_DIGIT,       53,     0, @"5")
        AddBtn(kx + (2 * (kw + kg)), ky + (1 * (kh + kg)), kw, kh, ACT_DIGIT,       54,     0, @"6")
        AddBtn(kx + (3 * (kw + kg)), ky + (1 * (kh + kg)), kw, kh, ACT_OP,          OP_MUL, 1, @"x")
        AddBtn(kx + (4 * (kw + kg)), ky + (1 * (kh + kg)), kw, kh, ACT_CLEAR_ENTRY, 0,      2, @"CE")

        ' Row 2: 1 2 3 - +/-
        AddBtn(kx + (0 * (kw + kg)), ky + (2 * (kh + kg)), kw, kh, ACT_DIGIT,  49,     0, @"1")
        AddBtn(kx + (1 * (kw + kg)), ky + (2 * (kh + kg)), kw, kh, ACT_DIGIT,  50,     0, @"2")
        AddBtn(kx + (2 * (kw + kg)), ky + (2 * (kh + kg)), kw, kh, ACT_DIGIT,  51,     0, @"3")
        AddBtn(kx + (3 * (kw + kg)), ky + (2 * (kh + kg)), kw, kh, ACT_OP,     OP_SUB, 1, @"-")
        AddBtn(kx + (4 * (kw + kg)), ky + (2 * (kh + kg)), kw, kh, ACT_NEGATE, 0,      1, @"+/-")

        ' Row 3: 0 00 . + =
        AddBtn(kx + (0 * (kw + kg)), ky + (3 * (kh + kg)), kw, kh, ACT_DIGIT,   48,     0, @"0")
        AddBtn(kx + (1 * (kw + kg)), ky + (3 * (kh + kg)), kw, kh, ACT_DBLZERO, 0,      0, @"00")
        AddBtn(kx + (2 * (kw + kg)), ky + (3 * (kh + kg)), kw, kh, ACT_DOT,     0,      0, @".")
        AddBtn(kx + (3 * (kw + kg)), ky + (3 * (kh + kg)), kw, kh, ACT_OP,      OP_ADD, 1, @"+")
        AddBtn(kx + (4 * (kw + kg)), ky + (3 * (kh + kg)), kw, kh, ACT_EQ,      0,      3, @"=")

    ElseIf CurView = VIEW_MINIMAL Then
        Dim kx As Integer = cx + 18
        Dim ky As Integer = cy + 96
        Dim kw As Integer = 68
        Dim kh As Integer = 42
        Dim kg As Integer = 7

        ' Row 0: C CE % /
        AddBtn(kx + (0 * (kw + kg)), ky + (0 * (kh + kg)), kw, kh, ACT_CLEAR_ALL,   0,      2, @"AC")
        AddBtn(kx + (1 * (kw + kg)), ky + (0 * (kh + kg)), kw, kh, ACT_CLEAR_ENTRY, 0,      2, @"CE")
        AddBtn(kx + (2 * (kw + kg)), ky + (0 * (kh + kg)), kw, kh, ACT_PERCENT,     0,      1, @"%")
        AddBtn(kx + (3 * (kw + kg)), ky + (0 * (kh + kg)), kw, kh, ACT_OP,          OP_DIV, 1, @"/")

        ' Row 1: 7 8 9 *
        AddBtn(kx + (0 * (kw + kg)), ky + (1 * (kh + kg)), kw, kh, ACT_DIGIT, 55,     0, @"7")
        AddBtn(kx + (1 * (kw + kg)), ky + (1 * (kh + kg)), kw, kh, ACT_DIGIT, 56,     0, @"8")
        AddBtn(kx + (2 * (kw + kg)), ky + (1 * (kh + kg)), kw, kh, ACT_DIGIT, 57,     0, @"9")
        AddBtn(kx + (3 * (kw + kg)), ky + (1 * (kh + kg)), kw, kh, ACT_OP,    OP_MUL, 1, @"x")

        ' Row 2: 4 5 6 -
        AddBtn(kx + (0 * (kw + kg)), ky + (2 * (kh + kg)), kw, kh, ACT_DIGIT, 52,     0, @"4")
        AddBtn(kx + (1 * (kw + kg)), ky + (2 * (kh + kg)), kw, kh, ACT_DIGIT, 53,     0, @"5")
        AddBtn(kx + (2 * (kw + kg)), ky + (2 * (kh + kg)), kw, kh, ACT_DIGIT, 54,     0, @"6")
        AddBtn(kx + (3 * (kw + kg)), ky + (2 * (kh + kg)), kw, kh, ACT_OP,    OP_SUB, 1, @"-")

        ' Row 3: 1 2 3 +
        AddBtn(kx + (0 * (kw + kg)), ky + (3 * (kh + kg)), kw, kh, ACT_DIGIT, 49,     0, @"1")
        AddBtn(kx + (1 * (kw + kg)), ky + (3 * (kh + kg)), kw, kh, ACT_DIGIT, 50,     0, @"2")
        AddBtn(kx + (2 * (kw + kg)), ky + (3 * (kh + kg)), kw, kh, ACT_DIGIT, 51,     0, @"3")
        AddBtn(kx + (3 * (kw + kg)), ky + (3 * (kh + kg)), kw, kh, ACT_OP,    OP_ADD, 1, @"+")

        ' Row 4: +/- 0 . =
        AddBtn(kx + (0 * (kw + kg)), ky + (4 * (kh + kg)), kw, kh, ACT_NEGATE, 0,  1, @"+/-")
        AddBtn(kx + (1 * (kw + kg)), ky + (4 * (kh + kg)), kw, kh, ACT_DIGIT,  48, 0, @"0")
        AddBtn(kx + (2 * (kw + kg)), ky + (4 * (kh + kg)), kw, kh, ACT_DOT,    0,  0, @".")
        AddBtn(kx + (3 * (kw + kg)), ky + (4 * (kh + kg)), kw, kh, ACT_EQ,     0,  3, @"=")

    Else
        ' Scientific Calculator: Left 4x5 sci bank + Right 5x5 standard bank
        Dim sx As Integer = cx + 18
        Dim sy As Integer = cy + 114
        Dim sw As Integer = 60
        Dim sh As Integer = 46
        Dim sg As Integer = 6

        ' Sci Row 0
        AddBtn(sx + (0 * (sw + sg)), sy + (0 * (sh + sg)), sw, sh, ACT_DEGRAD, 0, 4, IIf(UseRadians <> 0, @"RAD", @"DEG"))
        AddBtn(sx + (1 * (sw + sg)), sy + (0 * (sh + sg)), sw, sh, ACT_PI,     0, 3, @"PI")
        AddBtn(sx + (2 * (sw + sg)), sy + (0 * (sh + sg)), sw, sh, ACT_E,      0, 3, @"e")
        AddBtn(sx + (3 * (sw + sg)), sy + (0 * (sh + sg)), sw, sh, ACT_FACT,   0, 3, @"n!")

        ' Sci Row 1
        AddBtn(sx + (0 * (sw + sg)), sy + (1 * (sh + sg)), sw, sh, ACT_SIN, 0, 3, @"SIN")
        AddBtn(sx + (1 * (sw + sg)), sy + (1 * (sh + sg)), sw, sh, ACT_COS, 0, 3, @"COS")
        AddBtn(sx + (2 * (sw + sg)), sy + (1 * (sh + sg)), sw, sh, ACT_TAN, 0, 3, @"TAN")
        AddBtn(sx + (3 * (sw + sg)), sy + (1 * (sh + sg)), sw, sh, ACT_INV, 0, 3, @"1/x")

        ' Sci Row 2
        AddBtn(sx + (0 * (sw + sg)), sy + (2 * (sh + sg)), sw, sh, ACT_LN,    0, 3, @"LN")
        AddBtn(sx + (1 * (sw + sg)), sy + (2 * (sh + sg)), sw, sh, ACT_LOG10, 0, 3, @"LOG")
        AddBtn(sx + (2 * (sw + sg)), sy + (2 * (sh + sg)), sw, sh, ACT_EXP,   0, 3, @"e^x")
        AddBtn(sx + (3 * (sw + sg)), sy + (2 * (sh + sg)), sw, sh, ACT_POW10, 0, 3, @"10^x")

        ' Sci Row 3
        AddBtn(sx + (0 * (sw + sg)), sy + (3 * (sh + sg)), sw, sh, ACT_SQR,     0,      3, @"x^2")
        AddBtn(sx + (1 * (sw + sg)), sy + (3 * (sh + sg)), sw, sh, ACT_SQRT,    0,      3, @"SQRT")
        AddBtn(sx + (2 * (sw + sg)), sy + (3 * (sh + sg)), sw, sh, ACT_OP,      OP_POW, 3, @"x^y")
        AddBtn(sx + (3 * (sw + sg)), sy + (3 * (sh + sg)), sw, sh, ACT_PERCENT, 0,      3, @"%")

        ' Sci Row 4 (Memory)
        AddBtn(sx + (0 * (sw + sg)), sy + (4 * (sh + sg)), sw, sh, ACT_MC,     0, 4, @"MC")
        AddBtn(sx + (1 * (sw + sg)), sy + (4 * (sh + sg)), sw, sh, ACT_MR,     0, 4, @"MR")
        AddBtn(sx + (2 * (sw + sg)), sy + (4 * (sh + sg)), sw, sh, ACT_MPLUS,  0, 4, @"M+")
        AddBtn(sx + (3 * (sw + sg)), sy + (4 * (sh + sg)), sw, sh, ACT_MMINUS, 0, 4, @"M-")

        ' Right Numeric & Operator Bank
        Dim rx As Integer = cx + 294
        Dim rw As Integer = 56
        Dim rg As Integer = 6

        ' Row 0: 7 8 9 / AC
        AddBtn(rx + (0 * (rw + rg)), sy + (0 * (sh + sg)), rw, sh, ACT_DIGIT,     55,     0, @"7")
        AddBtn(rx + (1 * (rw + rg)), sy + (0 * (sh + sg)), rw, sh, ACT_DIGIT,     56,     0, @"8")
        AddBtn(rx + (2 * (rw + rg)), sy + (0 * (sh + sg)), rw, sh, ACT_DIGIT,     57,     0, @"9")
        AddBtn(rx + (3 * (rw + rg)), sy + (0 * (sh + sg)), rw, sh, ACT_OP,        OP_DIV, 1, @"/")
        AddBtn(rx + (4 * (rw + rg)), sy + (0 * (sh + sg)), rw, sh, ACT_CLEAR_ALL, 0,      2, @"AC")

        ' Row 1: 4 5 6 x CE
        AddBtn(rx + (0 * (rw + rg)), sy + (1 * (sh + sg)), rw, sh, ACT_DIGIT,       52,     0, @"4")
        AddBtn(rx + (1 * (rw + rg)), sy + (1 * (sh + sg)), rw, sh, ACT_DIGIT,       53,     0, @"5")
        AddBtn(rx + (2 * (rw + rg)), sy + (1 * (sh + sg)), rw, sh, ACT_DIGIT,       54,     0, @"6")
        AddBtn(rx + (3 * (rw + rg)), sy + (1 * (sh + sg)), rw, sh, ACT_OP,          OP_MUL, 1, @"x")
        AddBtn(rx + (4 * (rw + rg)), sy + (1 * (sh + sg)), rw, sh, ACT_CLEAR_ENTRY, 0,      2, @"CE")

        ' Row 2: 1 2 3 - BKSP
        AddBtn(rx + (0 * (rw + rg)), sy + (2 * (sh + sg)), rw, sh, ACT_DIGIT,     49,     0, @"1")
        AddBtn(rx + (1 * (rw + rg)), sy + (2 * (sh + sg)), rw, sh, ACT_DIGIT,     50,     0, @"2")
        AddBtn(rx + (2 * (rw + rg)), sy + (2 * (sh + sg)), rw, sh, ACT_DIGIT,     51,     0, @"3")
        AddBtn(rx + (3 * (rw + rg)), sy + (2 * (sh + sg)), rw, sh, ACT_OP,        OP_SUB, 1, @"-")
        AddBtn(rx + (4 * (rw + rg)), sy + (2 * (sh + sg)), rw, sh, ACT_BACKSPACE, 0,      1, @"DEL")

        ' Row 3: 0 . +/- + =
        AddBtn(rx + (0 * (rw + rg)), sy + (3 * (sh + sg)), rw, sh, ACT_DIGIT,  48,     0, @"0")
        AddBtn(rx + (1 * (rw + rg)), sy + (3 * (sh + sg)), rw, sh, ACT_DOT,    0,      0, @".")
        AddBtn(rx + (2 * (rw + rg)), sy + (3 * (sh + sg)), rw, sh, ACT_NEGATE, 0,      1, @"+/-")
        AddBtn(rx + (3 * (rw + rg)), sy + (3 * (sh + sg)), rw, sh, ACT_OP,     OP_ADD, 1, @"+")
        AddBtn(rx + (4 * (rw + rg)), sy + (3 * (sh + sg)), rw, (sh * 2) + sg, ACT_EQ, 0, 3, @"=")

        ' Row 4: Wide 00 / Ans helper
        AddBtn(rx + (0 * (rw + rg)), sy + (4 * (sh + sg)), (rw * 2) + rg, sh, ACT_DBLZERO, 0, 0, @"00")
        AddBtn(rx + (2 * (rw + rg)), sy + (4 * (sh + sg)), (rw * 2) + rg, sh, ACT_SUBTOTAL, 0, 4, @"PRINT")
    End If
End Sub

' ============================================================================
' Rendering: Chrome, Paper Roll + Tape, Calculator Chassis, Modals, Mouse
' ============================================================================
Sub DrawChromeBtn(ByVal x As Integer, ByVal y As Integer, ByVal w As Integer, ByVal label As ZString Ptr, ByVal active As Integer)
    Dim bg As UByte = IIf(active <> 0, C_HILITE, C_PANEL)
    FillRect(x, y, w, 18, bg)
    DrawRect(x, y, w, 18, C_BORDER)
    DrawText(x + 6, y + 6, label, C_WHITE, 1)
End Sub

Sub RenderTopBar()
    FillRect(0, 0, ScrW, BAR_TOP_H, C_BAR)
    FillRect(0, BAR_TOP_H - 1, ScrW, 1, C_BORDER)

    DrawChromeBtn(4,   3, 76, @"PRINTING",   IIf(CurView = VIEW_PRINT, 1, 0))
    DrawChromeBtn(84,  3, 68, @"MINIMAL",    IIf(CurView = VIEW_MINIMAL, 1, 0))
    DrawChromeBtn(156, 3, 82, @"SCIENTIFIC", IIf(CurView = VIEW_SCIENTIFIC, 1, 0))

    If CurView = VIEW_PRINT Then
        DrawChromeBtn(250, 3, 86, @"TEAR TAPE", 0)
    End If
    If CurView = VIEW_SCIENTIFIC Then
        DrawChromeBtn(250, 3, 62, IIf(UseRadians <> 0, @"RAD", @"DEG"), 1)
    End If
    DrawChromeBtn(344, 3, 52, @"HELP", IIf(ActiveModal = MODAL_HELP, 1, 0))

    DrawTextRight(ScrW - 10, 8, @"HOME CALC", C_CYAN, 1)
End Sub

Sub RenderPaperRollAndTape(ByVal cx As Integer, ByVal cy As Integer, ByVal cw As Integer)
    Dim tapeW As Integer = 224
    Dim tapeX As Integer = cx + ((cw - tapeW) \ 2)
    Dim slotY As Integer = cy
    Dim rollH As Integer = 48
    Dim rollY As Integer = slotY - 174
    Dim paperTopY As Integer = rollY + 26
    Dim paperH As Integer = slotY - paperTopY

    ' Save clickable tear-off region (paper roll + visible paper strip)
    RollHitX = tapeX - 18
    RollHitY = rollY - 6
    RollHitW = tapeW + 36
    RollHitH = (slotY - rollY) + 12

    ' 1. Rear Paper Roll Holder Brackets & Cylindrical Paper Roll
    FillRect(tapeX - 16, rollY + 12, 16, 46, C_CASE_DARK)
    FillRect(tapeX + tapeW, rollY + 12, 16, 46, C_CASE_DARK)
    FillRect(tapeX - 14, rollY + 14, 12, 42, C_CASE_LO)
    FillRect(tapeX + tapeW + 2, rollY + 14, 12, 42, C_CASE_LO)

    ' Cylindrical shading of coiled paper roll
    FillRect(tapeX, rollY,      tapeW, 8,  C_PAPER_SHD)
    FillRect(tapeX, rollY + 8,  tapeW, 18, C_PAPER)
    FillRect(tapeX, rollY + 26, tapeW, 14, C_PAPER_SHD)
    FillRect(tapeX, rollY + 40, tapeW, 8,  C_CASE_LO)
    DrawRect(tapeX, rollY, tapeW, rollH, C_CASE_DARK)

    ' Cardboard spindle ends visible on left/right edges of roll
    FillRect(tapeX - 6, rollY + 16, 6, 16, C_PAPER_CORE)
    FillRect(tapeX + tapeW, rollY + 16, 6, 16, C_PAPER_CORE)

    ' 2. Rising Paper Strip (with tear-off animation offset when tearing)
    Dim tearLift As Integer = TearAnimStep * 22
    Dim drawTop As Integer = paperTopY - tearLift
    Dim drawH As Integer = paperH
    If drawTop < BAR_TOP_H + 2 Then
        drawH -= ((BAR_TOP_H + 2) - drawTop)
        drawTop = BAR_TOP_H + 2
    End If

    If drawH > 8 Then
        ' Drop shadow behind paper strip
        FillRect(tapeX + 6, drawTop + 4, tapeW, drawH, C_SHADOW)
        FillRect(tapeX, drawTop, tapeW, drawH, C_PAPER)
        ' Subtle side borders
        FillRect(tapeX, drawTop, 1, drawH, C_PAPER_SHD)
        FillRect(tapeX + tapeW - 1, drawTop, 1, drawH, C_PAPER_SHD)

        ' Serrated torn top edge on the paper strip
        For tx As Integer = 0 To tapeW - 4 Step 6
            FillRect(tapeX + tx, drawTop - 2, 3, 2, C_PAPER)
        Next

        ' If tearing, show serrated rip gap right above the metallic tear bar!
        If TearAnimStep > 0 Then
            Dim ripY As Integer = drawTop + drawH
            For tx As Integer = 0 To tapeW - 4 Step 6
                FillRect(tapeX + tx, ripY, 3, 3, C_PAPER)
            Next
        End If

        ' Print visible tape lines from bottom upward
        Dim lineH As Integer = 13
        Dim maxVis As Integer = (drawH - 12) \ lineH
        If maxVis > 10 Then maxVis = 10
        Dim startIdx As Integer = TapeCount - maxVis
        If startIdx < 0 Then startIdx = 0

        Dim baseY As Integer = drawTop + drawH - 16
        For i As Integer = TapeCount - 1 To startIdx Step -1
            If baseY >= drawTop + 4 Then
                Dim col As UByte = IIf(Tape(i).IsRed <> 0, C_INK_RED, C_INK_BLK)
                If Tape(i).IsRule <> 0 Then
                    DrawTextCenter(tapeX + (tapeW \ 2), baseY, Cast(ZString Ptr, @Tape(i).Text(0)), C_CASE_LO, 1)
                Else
                    DrawTextRight(tapeX + tapeW - 10, baseY, Cast(ZString Ptr, @Tape(i).Text(0)), col, 1)
                End If
            End If
            baseY -= lineH
        Next
    End If

    ' 3. Metallic Serrated Tear-Off Bar & Paper Slot on Top of Calculator
    FillRect(tapeX - 10, slotY - 4, tapeW + 20, 8, C_CASE_DARK)
    FillRect(tapeX - 6,  slotY - 2, tapeW + 12, 3, C_KEY_OP_HI)
    For tx As Integer = 0 To tapeW - 4 Step 6
        PutPx(tapeX + tx + 1, slotY - 3, C_WHITE)
    Next

    ' Subtle clickable hint beside roll
    DrawText(tapeX + tapeW + 22, rollY + 18, @"CLICK ROLL", C_MUTED, 1)
    DrawText(tapeX + tapeW + 22, rollY + 29, @"TO TEAR [T]", C_CYAN, 1)
End Sub

Sub RenderCalculator()
    Dim cx As Integer, cy As Integer, cw As Integer, ch As Integer
    GetChassisRect(cx, cy, cw, ch)

    ' Paper roll sits behind the top edge in Printing view
    If CurView = VIEW_PRINT Then
        RenderPaperRollAndTape(cx, cy, cw)
    Else
        RollHitW = 0 : RollHitH = 0
    End If

    ' Chassis drop shadow + warm vintage beveled body
    FillRect(cx + 8, cy + 8, cw, ch, C_SHADOW)
    DrawBevelBox(cx, cy, cw, ch, C_CASE_BODY, C_CASE_HI, C_CASE_LO)
    DrawRect(cx, cy, cw, ch, C_CASE_DARK)

    ' Recessed VFD / LCD Display Well
    Dim dispX As Integer = cx + 18
    Dim dispY As Integer = cy + 18
    Dim dispW As Integer = cw - 36
    Dim dispH As Integer = IIf(CurView = VIEW_SCIENTIFIC, 78, 58)

    DrawBevelBox(dispX - 3, dispY - 3, dispW + 6, dispH + 6, C_CASE_DARK, C_CASE_LO, C_CASE_HI)
    FillRect(dispX, dispY, dispW, dispH, C_VFD_BG)

    ' Top status strip inside VFD glass (M, DEG/RAD, pending op, expression)
    Dim indX As Integer = dispX + 8
    If FpIsZero(MemVal) = 0 Then
        DrawText(indX, dispY + 6, @"M", C_VFD_AMBER, 1)
    Else
        DrawText(indX, dispY + 6, @"M", C_VFD_DIM, 1)
    End If
    If CurView = VIEW_SCIENTIFIC Then
        DrawText(indX + 18, dispY + 6, IIf(UseRadians <> 0, @"RAD", @"DEG"), C_CYAN, 1)
    Else
        DrawText(indX + 18, dispY + 6, IIf(CurView = VIEW_PRINT, @"PRT", @"STD"), C_VFD_DIM, 1)
    End If
    If PendingOp <> OP_NONE Then
        DrawText(indX + 46, dispY + 6, OpChar(PendingOp), C_VFD_AMBER, 1)
    End If
    If ExprLine(0) <> 0 Then
        DrawTextRight(dispX + dispW - 8, dispY + 6, Cast(ZString Ptr, @ExprLine(0)), C_MUTED, 1)
    End If

    ' Main 7-Segment Glowing VFD Number
    Dim numY As Integer = dispY + IIf(CurView = VIEW_SCIENTIFIC, 24, 16)
    Dim numH As Integer = dispH - IIf(CurView = VIEW_SCIENTIFIC, 28, 18)
    DrawVfdNumber(dispX, numY, dispW, numH, @EntryBuf(0))

    ' Render Tactile Keypad Buttons
    Dim nowT As UInteger = SysGetTicks()
    For i As Integer = 0 To BtnCount - 1
        Dim bx As Integer = Btns(i).X
        Dim by As Integer = Btns(i).Y
        Dim bw As Integer = Btns(i).W
        Dim bh As Integer = Btns(i).H
        Dim st As UByte = Btns(i).Style

        Dim bg As UByte = C_KEY_NUM
        Dim hi As UByte = C_KEY_NUM_HI
        Dim fg As UByte = C_WHITE
        If st = 1 Then bg = C_KEY_OP    : hi = C_KEY_OP_HI
        If st = 2 Then bg = C_KEY_CLR   : hi = C_KEY_CLR_HI
        If st = 3 Then bg = C_KEY_EQ    : hi = C_KEY_EQ_HI
        If st = 4 Then bg = C_KEY_CREAM : hi = C_KEY_CREAM_HI : fg = C_INK_BLK

        Dim isDown As Integer = 0
        If i = PressedBtn And nowT < PressedUntil Then isDown = 1

        If isDown <> 0 Then
            DrawBevelBox(bx, by, bw, bh, bg, C_CASE_DARK, hi)
        Else
            DrawBevelBox(bx, by, bw, bh, bg, hi, C_CASE_DARK)
        End If
        DrawRect(bx, by, bw, bh, C_CASE_DARK)

        Dim scale As Integer = IIf(StrLenZ(@Btns(i).Label(0)) <= 2 And bh >= 38, 2, 1)
        Dim ty As Integer = by + ((bh - (7 * scale)) \ 2) + isDown
        DrawTextCenter(bx + (bw \ 2) + isDown, ty, Cast(ZString Ptr, @Btns(i).Label(0)), fg, scale)
    Next
End Sub

Sub RenderBottomBar()
    Dim by As Integer = ScrH - BAR_BOT_H
    FillRect(0, by, ScrW, BAR_BOT_H, C_BAR)
    FillRect(0, by, ScrW, 1, C_BORDER)

    ' Bottom-left upward menu triggers (Home UI Standard)
    DrawChromeBtn(4,  by + 3, 44, @"FILE", IIf(ActiveMenu = MENU_FILE, 1, 0))
    DrawChromeBtn(52, by + 3, 44, @"VIEW", IIf(ActiveMenu = MENU_VIEW, 1, 0))

    ' Bottom Anchor Bar Quick View Switcher
    FillRect(104, by + 4, 1, 16, C_BORDER)
    DrawChromeBtn(112, by + 3, 52, @"PRINT",   IIf(CurView = VIEW_PRINT, 1, 0))
    DrawChromeBtn(168, by + 3, 60, @"MINIMAL", IIf(CurView = VIEW_MINIMAL, 1, 0))
    DrawChromeBtn(232, by + 3, 40, @"SCI",     IIf(CurView = VIEW_SCIENTIFIC, 1, 0))

    ' Bottom-right contextual status
    If SysGetTicks() < StatusUntil And StatusMsg(0) <> 0 Then
        DrawTextRight(ScrW - 10, by + 8, Cast(ZString Ptr, @StatusMsg(0)), C_CYAN, 1)
    Else
        Dim st(0 To 63) As UByte
        If CurView = VIEW_PRINT Then
            StrCopyZ(@st(0), @"Tape: ", 64)
            StrAppendInt(@st(0), TapeCount, 64)
            StrAppendZ(@st(0), @" lines | Tab:View | T:Tear | Esc:Menu", 64)
        ElseIf CurView = VIEW_SCIENTIFIC Then
            StrCopyZ(@st(0), IIf(UseRadians <> 0, @"RAD | ", @"DEG | "), 64)
            StrAppendZ(@st(0), @"Tab:View | R:Deg/Rad | Esc:Menu", 64)
        Else
            StrCopyZ(@st(0), @"Minimal | Tab:View | Esc:Menu | Ctrl+Q:Quit", 64)
        End If
        DrawTextRight(ScrW - 10, by + 8, Cast(ZString Ptr, @st(0)), C_MUTED, 1)
    End If
End Sub

Function MenuItemCount(ByVal m As UByte) As Integer
    If m = MENU_FILE Then Return 4
    If m = MENU_VIEW Then Return 5
    Return 0
End Function

Function MenuItemLabel(ByVal m As UByte, ByVal idx As Integer) As ZString Ptr
    If m = MENU_FILE Then
        If idx = 0 Then Return @"Tear / Clear Tape    [T]"
        If idx = 1 Then Return @"Save SHELF:TAPE.TXT"
        If idx = 2 Then Return @"Spool GARAGE:LPT1.PRN"
        If idx = 3 Then Return @"Quit             Ctrl+Q"
    ElseIf m = MENU_VIEW Then
        If idx = 0 Then Return @"Printing Calculator"
        If idx = 1 Then Return @"Minimal Calculator"
        If idx = 2 Then Return @"Scientific Calculator"
        If idx = 3 Then Return IIf(GfxMode = 3, @"Switch to 1024x768", @"Switch to 800x600")
        If idx = 4 Then Return @"Keyboard Help        [?]"
    End If
    Return @""
End Function

Sub RenderUpwardMenu()
    If ActiveMenu = MENU_NONE Then Exit Sub
    Dim cnt As Integer = MenuItemCount(ActiveMenu)
    Dim mw As Integer = 178
    Dim itemH As Integer = 20
    Dim mh As Integer = (cnt * itemH) + 8
    Dim mx As Integer = IIf(ActiveMenu = MENU_FILE, 4, 52)
    Dim my As Integer = ScrH - BAR_BOT_H - mh - 2

    FillRect(mx + 4, my + 4, mw, mh, C_SHADOW)
    FillRect(mx, my, mw, mh, C_PANEL)
    DrawRect(mx, my, mw, mh, C_CYAN)

    For i As Integer = 0 To cnt - 1
        Dim iy As Integer = my + 4 + (i * itemH)
        If i = MenuSel Then FillRect(mx + 3, iy, mw - 6, itemH, C_HILITE)
        DrawText(mx + 10, iy + 6, MenuItemLabel(ActiveMenu, i), C_WHITE, 1)
    Next
End Sub

Sub RenderModal()
    If ActiveModal <> MODAL_HELP Then Exit Sub
    Dim mw As Integer = 376
    Dim mh As Integer = 220
    Dim mx As Integer = (ScrW - mw) \ 2
    Dim my As Integer = (ScrH - BAR_BOT_H - mh) \ 2

    FillRect(mx + 6, my + 6, mw, mh, C_SHADOW)
    FillRect(mx, my, mw, mh, C_PANEL)
    DrawRect(mx, my, mw, mh, C_CYAN)
    FillRect(mx + 1, my + 1, mw - 2, 22, C_BAR)

    DrawText(mx + 10, my + 8, @"HOME CALC - KEYBOARD SHORTCUTS", C_CYAN, 1)
    DrawText(mx + 14, my + 34, @"0-9, .          Enter numbers & decimals", C_WHITE, 1)
    DrawText(mx + 14, my + 50, @"+ - * / ^ %     Operators & percent", C_WHITE, 1)
    DrawText(mx + 14, my + 66, @"Enter or =      Calculate & print total", C_WHITE, 1)
    DrawText(mx + 14, my + 82, @"Bksp / Del / C  Digit del / CE / All Clear", C_WHITE, 1)
    DrawText(mx + 14, my + 98, @"N / S / F       Toggle +/- / Subtotal / Feed", C_WHITE, 1)
    DrawText(mx + 14, my + 114, @"T (or click)    Tear off & clear paper tape", C_CYAN, 1)
    DrawText(mx + 14, my + 130, @"Tab or V        Cycle Print/Minimal/Sci view", C_WHITE, 1)
    DrawText(mx + 14, my + 146, @"R / P / Q / !   Deg-Rad / PI / SQRT / n!", C_WHITE, 1)
    DrawText(mx + 14, my + 162, @"Esc / Ctrl+Q    Bottom menus / Quit", C_WHITE, 1)
    DrawChromeBtn(mx + 14, my + mh - 28, 84, @"CLOSE", 1)
End Sub

' ============================================================================
' Fast Saved-Background Mouse Cursor + Dirty-Row Blit
' ============================================================================
Sub RestoreMouseBg()
    If CursorSaved = 0 Then Exit Sub
    For dy As Integer = 0 To 11
        Dim py As Integer = SavedCurY + dy
        If py >= 0 And py < ScrH Then
            Dim rowOff As Integer = py * ScrW
            For dx As Integer = 0 To 9
                Dim px As Integer = SavedCurX + dx
                If px >= 0 And px < ScrW Then
                    Fb(rowOff + px) = CursorBg((dy * 10) + dx)
                End If
            Next
        End If
    Next
    CursorSaved = 0
End Sub

Sub RenderMouseCursor()
    SavedCurX = MouseX
    SavedCurY = MouseY
    For dy As Integer = 0 To 11
        Dim py As Integer = SavedCurY + dy
        If py >= 0 And py < ScrH Then
            Dim rowOff As Integer = py * ScrW
            For dx As Integer = 0 To 9
                Dim px As Integer = SavedCurX + dx
                If px >= 0 And px < ScrW Then
                    CursorBg((dy * 10) + dx) = Fb(rowOff + px)
                End If
            Next
        End If
    Next
    CursorSaved = 1

    For dy As Integer = 0 To 10
        For dx As Integer = 0 To dy
            If dx <= 7 Then
                Dim col As UByte = C_WHITE
                If dx = 0 Or dx = dy Or dy = 10 Then col = C_BAR
                PutPx(MouseX + dx, MouseY + dy, col)
            End If
        Next
    Next
End Sub

Sub RenderFrame()
    CursorSaved = 0
    FillRect(0, BAR_TOP_H, ScrW, ScrH - BAR_TOP_H - BAR_BOT_H, C_DESK)
    RenderCalculator()
    RenderTopBar()
    RenderBottomBar()
    RenderUpwardMenu()
    RenderModal()
    RenderMouseCursor()
    SysGfxBlitFull()
    NeedsRedraw = 0
End Sub

' ============================================================================
' View & Resolution Switching + Menu Dispatch
' ============================================================================
Sub SwitchView(ByVal newView As UByte)
    CurView = newView
    RebuildButtons()
    NeedsRedraw = 1
End Sub

Sub SwitchResolution(ByVal targetMode As UInteger)
    If targetMode = GfxMode Then Exit Sub
    If SysGfxSetMode(targetMode) = 0 Then
        GfxMode = targetMode
        If targetMode = 4 Then
            ScrW = 1024 : ScrH = 768
        Else
            ScrW = 800 : ScrH = 600
        End If
        SysGfxPalette(0, 32, @CalcPal(0))
        If MouseX >= ScrW Then MouseX = ScrW - 1
        If MouseY >= ScrH Then MouseY = ScrH - 1
        RebuildButtons()
        SetStatus(IIf(GfxMode = 4, @"Switched to 1024x768x8", @"Switched to 800x600x8"), 180)
    Else
        SetStatus(@"Mode unsupported on this adapter", 200)
    End If
End Sub

Sub ExecuteMenuChoice(ByVal m As UByte, ByVal idx As Integer)
    ActiveMenu = MENU_NONE
    If m = MENU_FILE Then
        If idx = 0 Then
            TriggerPaperTear()
        ElseIf idx = 1 Then
            If ExportTapeToFile(@"SHELF:TAPE.TXT") <> 0 Then
                SetStatus(@"Saved tape -> SHELF:TAPE.TXT", 200)
            Else
                SetStatus(@"Save failed (check SHELF:)", 200)
            End If
        ElseIf idx = 2 Then
            If ExportTapeToFile(@"GARAGE:LPT1.PRN") <> 0 Then
                SetStatus(@"Spooled tape -> GARAGE:LPT1.PRN", 200)
            Else
                SetStatus(@"Spool failed", 200)
            End If
        ElseIf idx = 3 Then
            AppQuit = 1
        End If
    ElseIf m = MENU_VIEW Then
        If idx = 0 Then SwitchView(VIEW_PRINT)
        If idx = 1 Then SwitchView(VIEW_MINIMAL)
        If idx = 2 Then SwitchView(VIEW_SCIENTIFIC)
        If idx = 3 Then SwitchResolution(IIf(GfxMode = 3, 4, 3))
        If idx = 4 Then ActiveModal = MODAL_HELP
    End If
    NeedsRedraw = 1
End Sub

' ============================================================================
' Mouse & Keyboard Handlers
' ============================================================================
Function HitRect(ByVal px As Integer, ByVal py As Integer, ByVal x As Integer, ByVal y As Integer, ByVal w As Integer, ByVal h As Integer) As Integer
    If px >= x And px < (x + w) And py >= y And py < (y + h) Then Return 1
    Return 0
End Function

Sub HandleLeftClick(ByVal px As Integer, ByVal py As Integer)
    If ActiveModal <> MODAL_NONE Then
        ActiveModal = MODAL_NONE
        NeedsRedraw = 1
        Exit Sub
    End If

    ' 1. Upward menu clicks
    If ActiveMenu <> MENU_NONE Then
        Dim cnt As Integer = MenuItemCount(ActiveMenu)
        Dim mw As Integer = 178
        Dim itemH As Integer = 20
        Dim mh As Integer = (cnt * itemH) + 8
        Dim mx As Integer = IIf(ActiveMenu = MENU_FILE, 4, 52)
        Dim my As Integer = ScrH - BAR_BOT_H - mh - 2
        If HitRect(px, py, mx, my, mw, mh) <> 0 Then
            Dim sel As Integer = (py - (my + 4)) \ itemH
            If sel >= 0 And sel < cnt Then
                ExecuteMenuChoice(ActiveMenu, sel)
                Exit Sub
            End If
        End If
        ActiveMenu = MENU_NONE
        NeedsRedraw = 1
    End If

    ' 2. Bottom Anchor Bar
    Dim by As Integer = ScrH - BAR_BOT_H
    If py >= by Then
        If HitRect(px, py, 4,   by + 3, 44, 18) <> 0 Then ActiveMenu = MENU_FILE : MenuSel = 0 : NeedsRedraw = 1 : Exit Sub
        If HitRect(px, py, 52,  by + 3, 44, 18) <> 0 Then ActiveMenu = MENU_VIEW : MenuSel = 0 : NeedsRedraw = 1 : Exit Sub
        If HitRect(px, py, 112, by + 3, 52, 18) <> 0 Then SwitchView(VIEW_PRINT) : Exit Sub
        If HitRect(px, py, 168, by + 3, 60, 18) <> 0 Then SwitchView(VIEW_MINIMAL) : Exit Sub
        If HitRect(px, py, 232, by + 3, 40, 18) <> 0 Then SwitchView(VIEW_SCIENTIFIC) : Exit Sub
        Exit Sub
    End If

    ' 3. Top Tool Strip
    If py < BAR_TOP_H Then
        If HitRect(px, py, 4,   3, 76, 18) <> 0 Then SwitchView(VIEW_PRINT) : Exit Sub
        If HitRect(px, py, 84,  3, 68, 18) <> 0 Then SwitchView(VIEW_MINIMAL) : Exit Sub
        If HitRect(px, py, 156, 3, 82, 18) <> 0 Then SwitchView(VIEW_SCIENTIFIC) : Exit Sub
        If CurView = VIEW_PRINT And HitRect(px, py, 250, 3, 86, 18) <> 0 Then TriggerPaperTear() : Exit Sub
        If CurView = VIEW_SCIENTIFIC And HitRect(px, py, 250, 3, 62, 18) <> 0 Then ExecuteAction(ACT_DEGRAD, 0) : RebuildButtons() : Exit Sub
        If HitRect(px, py, 344, 3, 52, 18) <> 0 Then ActiveModal = MODAL_HELP : NeedsRedraw = 1 : Exit Sub
        Exit Sub
    End If

    ' 4. Click Paper Roll / Tape to Tear Off & Clear History
    If CurView = VIEW_PRINT And RollHitW > 0 Then
        If HitRect(px, py, RollHitX, RollHitY, RollHitW, RollHitH) <> 0 Then
            TriggerPaperTear()
            Exit Sub
        End If
    End If

    ' 5. Calculator Keypad Buttons
    For i As Integer = 0 To BtnCount - 1
        If HitRect(px, py, Btns(i).X, Btns(i).Y, Btns(i).W, Btns(i).H) <> 0 Then
            PressedBtn = i
            PressedUntil = SysGetTicks() + 8
            ExecuteAction(Btns(i).Act, Btns(i).Param)
            If Btns(i).Act = ACT_DEGRAD Then RebuildButtons()
            NeedsRedraw = 1
            Exit Sub
        End If
    Next
End Sub

Sub HandleKey(ByVal k As UByte)
    If ActiveModal <> MODAL_NONE Then
        ActiveModal = MODAL_NONE
        NeedsRedraw = 1
        Exit Sub
    End If

    If ActiveMenu <> MENU_NONE Then
        Dim cnt As Integer = MenuItemCount(ActiveMenu)
        If k = 27 Then
            ActiveMenu = MENU_NONE : NeedsRedraw = 1
        ElseIf k = KEY_UP Then
            MenuSel = (MenuSel + cnt - 1) Mod cnt : NeedsRedraw = 1
        ElseIf k = KEY_DOWN Then
            MenuSel = (MenuSel + 1) Mod cnt : NeedsRedraw = 1
        ElseIf k = KEY_LEFT Or k = KEY_RIGHT Then
            ActiveMenu = IIf(ActiveMenu = MENU_FILE, MENU_VIEW, MENU_FILE)
            MenuSel = 0 : NeedsRedraw = 1
        ElseIf k = 10 Then
            ExecuteMenuChoice(ActiveMenu, MenuSel)
        End If
        Exit Sub
    End If

    If k = 27 Then ' Esc opens bottom-left menu
        ActiveMenu = MENU_FILE : MenuSel = 0 : NeedsRedraw = 1
    ElseIf k = 17 Then ' Ctrl+Q
        AppQuit = 1
    ElseIf k >= 48 And k <= 57 Then
        ExecuteAction(ACT_DIGIT, k)
    ElseIf k = 46 Then
        ExecuteAction(ACT_DOT, 0)
    ElseIf k = 43 Then
        ExecuteAction(ACT_OP, OP_ADD)
    ElseIf k = 45 Then
        ExecuteAction(ACT_OP, OP_SUB)
    ElseIf k = 42 Or k = 120 Or k = 88 Then
        ExecuteAction(ACT_OP, OP_MUL)
    ElseIf k = 47 Then
        ExecuteAction(ACT_OP, OP_DIV)
    ElseIf k = 94 Then
        ExecuteAction(ACT_OP, OP_POW)
    ElseIf k = 10 Or k = 61 Then
        ExecuteAction(ACT_EQ, 0)
    ElseIf k = 8 Then
        ExecuteAction(ACT_BACKSPACE, 0)
    ElseIf k = KEY_DELETE Then
        ExecuteAction(ACT_CLEAR_ENTRY, 0)
    ElseIf k = 99 Or k = 67 Then
        ExecuteAction(ACT_CLEAR_ALL, 0)
    ElseIf k = 37 Then
        ExecuteAction(ACT_PERCENT, 0)
    ElseIf k = 110 Or k = 78 Then
        ExecuteAction(ACT_NEGATE, 0)
    ElseIf k = 115 Or k = 83 Then
        ExecuteAction(ACT_SUBTOTAL, 0)
    ElseIf k = 102 Or k = 70 Then
        ExecuteAction(ACT_FEED, 0)
    ElseIf k = 116 Or k = 84 Then
        TriggerPaperTear()
    ElseIf k = 9 Or k = 118 Or k = 86 Then ' Tab or V cycles view
        SwitchView((CurView + 1) Mod 3)
    ElseIf k = 114 Or k = 82 Then ' R toggles DEG/RAD
        ExecuteAction(ACT_DEGRAD, 0)
        RebuildButtons()
    ElseIf k = 112 Or k = 80 Then ' P = PI
        ExecuteAction(ACT_PI, 0)
    ElseIf k = 113 Or k = 81 Then ' Q = SQRT
        ExecuteAction(ACT_SQRT, 0)
    ElseIf k = 33 Then ' ! = Factorial
        ExecuteAction(ACT_FACT, 0)
    ElseIf k = 63 Or k = 104 Or k = 72 Then ' ? or H = Help
        ActiveModal = MODAL_HELP : NeedsRedraw = 1
    End If
End Sub

' ============================================================================
' Entry Point
' ============================================================================
Sub hxp_main cdecl Alias "hxp_main" ()
    ' Auto-select 800x600x8 (Mode 3) first, fallback to 1024x768x8 (Mode 4)
    If SysGfxSetMode(3) = 0 Then
        GfxMode = 3 : ScrW = 800 : ScrH = 600
    ElseIf SysGfxSetMode(4) = 0 Then
        GfxMode = 4 : ScrW = 1024 : ScrH = 768
    Else
        SysPrint(@"CALC requires VBE 800x600x8 or 1024x768x8.")
        SysExit(1)
    End If

    SysGfxPalette(0, 32, @CalcPal(0))

    MouseX = ScrW \ 2
    MouseY = ScrH \ 2
    PrevButtons = 0
    CurView = VIEW_PRINT
    ActiveMenu = MENU_NONE
    ActiveModal = MODAL_NONE
    PressedBtn = -1
    UseRadians = 0
    MemVal = FpZero()

    CalcClearAll()
    TapeResetWithHeader()
    RebuildButtons()
    NeedsRedraw = 1
    AppQuit = 0

    Do While AppQuit = 0
        Dim didWork As Integer = 0
        Dim mouseMoved As Integer = 0
        Dim oldMx As Integer = MouseX
        Dim oldMy As Integer = MouseY

        ' 1. Poll unified mouse
        Dim ms As HxpMouseState
        If SysGetMouse(@ms) > 0 Then
            If ms.DX <> 0 Or ms.DY <> 0 Then
                MouseX += ms.DX
                MouseY += ms.DY
                If MouseX < 0 Then MouseX = 0
                If MouseX >= ScrW Then MouseX = ScrW - 1
                If MouseY < 0 Then MouseY = 0
                If MouseY >= ScrH Then MouseY = ScrH - 1
                If MouseX <> oldMx Or MouseY <> oldMy Then
                    mouseMoved = 1
                    didWork = 1
                End If
            End If
            If (ms.Buttons And 1) <> 0 And (PrevButtons And 1) = 0 Then
                HandleLeftClick(MouseX, MouseY)
                didWork = 1
            End If
            PrevButtons = ms.Buttons
        End If

        ' 2. Drain keyboard queue
        Dim k As UByte = SysGetKey()
        While k <> 0
            HandleKey(k)
            didWork = 1
            If AppQuit <> 0 Then Exit While
            k = SysGetKey()
        Wend

        ' 3. Button press release visual & paper tear-off animation
        Dim nowT As UInteger = SysGetTicks()
        If PressedBtn >= 0 And nowT >= PressedUntil Then
            PressedBtn = -1
            NeedsRedraw = 1
        End If
        If TearAnimStep > 0 And (nowT - TearAnimTick) >= 5 Then
            TearAnimTick = nowT
            TearAnimStep += 1
            If TearAnimStep > 5 Then
                TearAnimStep = 0
                TapeResetWithHeader()
                SetStatus(@"Tore off paper tape", 160)
            End If
            NeedsRedraw = 1
            didWork = 1
        End If

        ' 4. Render full frame or fast dirty-row mouse move
        If NeedsRedraw <> 0 Then
            RenderFrame()
        ElseIf mouseMoved <> 0 Then
            RestoreMouseBg()
            RenderMouseCursor()
            Dim yMin As Integer = IIf(oldMy < MouseY, oldMy, MouseY)
            Dim yMax As Integer = IIf(oldMy > MouseY, oldMy, MouseY) + 12
            SysGfxBlitRows(yMin, (yMax - yMin) + 1)
        End If

        If didWork = 0 Then SysYield()
    Loop

    SysGfxSetMode(0)
    SysExit(0)
End Sub
