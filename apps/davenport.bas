' ============================================================================
' UTILITY:DAVENPORT.HXP - Home Hi-Res Word Processor (v1.6 ABI)
' Freestanding 32-bit FreeBASIC (Zero libc, Zero libfb, Pure INT 0x80 ABI)
' Display: SYS_GFX_SET_MODE(2) -> VBE 640x480x32
' Formats: .DVP (Native), .RTF (MS Word / Google Docs), .TXT (Plain Text)
' Printer: Classic Epson ESC/P spooler -> GARAGE:LPT1.PRN (LPT1: hook ready)
' ============================================================================

#define MAX_ScrW          1024
#define MAX_ScrH          768
#define BAR_TOP_H          24
#define BAR_BOT_H          24
#define DOCK_W             144
#define RULER_H            16

' INT 0x80 Syscall Numbers (HXP Spec v1.6+)
#define SYS_EXIT           0
#define SYS_PRINT          1
#define SYS_GET_TICKS      4
#define SYS_GET_KEY        5
#define SYS_YIELD          6
#define SYS_LIST_ROOM      11
#define SYS_GET_ARGS       12
#define SYS_FILE_OPEN      34
#define SYS_FILE_READ      35
#define SYS_FILE_WRITE     36
#define SYS_FILE_CLOSE     38
#define SYS_GET_MOUSE      39
#define SYS_GFX_SET_MODE   44
#define SYS_GFX_BLIT       45
#define SYS_GFX_PALETTE    46

#define GFX_MODE_800X600   3
#define GFX_MODE_1024X768  4

#define HFS_MODE_READ      1
#define HFS_MODE_WRITE     2

' Extended Navigation Keys (SYS_GET_KEY)
#define KEY_UP             &h83
#define KEY_DOWN           &h84
#define KEY_LEFT           &h85
#define KEY_RIGHT          &h86
#define KEY_HOME           &h87
#define KEY_END            &h88
#define KEY_DELETE         &h89
#define KEY_PGUP           &h8A
#define KEY_PGDN           &h8B

' Document Capacity
#define DOC_MAX_LEN        32768
#define IO_BUF_MAX         65536
#define MAX_LAYOUT_LINES   2048
#define MAX_PICK_FILES     32

' Character Attribute Bitmask (1 byte per char)
'   bits 0..1 : Font  (0=Sans, 1=Serif, 2=Mono)
'   bit  2    : Bold
'   bit  3    : Italic
'   bit  4    : Underline
'   bit  5    : Heading (H1, 2x scale)
'   bits 6..7 : Align (0=Left, 1=Center, 2=Right, 3=Justify)
#define FONT_SANS          0
#define FONT_SERIF         1
#define FONT_MONO          2
#define ATTR_FONT_MASK     &h03
#define ATTR_BOLD          &h04
#define ATTR_ITALIC        &h08
#define ATTR_UNDER         &h10
#define ATTR_HEADING       &h20
#define ATTR_ALIGN_SHIFT   6
#define ATTR_ALIGN_MASK    &hC0

#define ALIGN_LEFT         0
#define ALIGN_CENTER       1
#define ALIGN_RIGHT        2
#define ALIGN_JUSTIFY      3

' Menus & Modals
#define MENU_NONE          0
#define MENU_FILE          1
#define MENU_EDIT          2
#define MENU_FORMAT        3
#define MENU_LAYOUT        4
#define MENU_VIEW          5
#define MENU_PRINT         6

#define MODAL_NONE         0
#define MODAL_OPEN         1
#define MODAL_SAVE         2
#define MODAL_PRINT        3
#define MODAL_CONFIRM      4
#define MODAL_HELP         5
#define MODAL_HEADER       6

#define CONFIRM_NEW        1
#define CONFIRM_OPEN       2
#define CONFIRM_QUIT       3

' Home 8-bit Indexed Palette (0..15 Doc, 16..23 UI Chrome per v1.6 Spec)
#define COL_INK            0
#define COL_PAPER          15
#define COL_RULE           7
#define COL_PAPER_SHD      8
#define COL_WARN           14
#define COL_OK             10
#define COL_DESK           16
#define COL_BAR            17
#define COL_PANEL          18
#define COL_BORDER         19
#define COL_HILITE         20
#define COL_CYAN           21
#define COL_WHITE          22
#define COL_MUTED          23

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

Type HxpDirEntry Field = 1
    NameBuf(0 To 31) As UByte
    ByteSize         As UInteger
    Flags            As UInteger
End Type

Type DvpHeader Field = 1
    Magic(0 To 3)     As UByte      ' "DVP1"
    Version           As UShort     ' 1
    PaperSize         As UByte      ' 0=Letter, 1=A4
    MarginPreset      As UByte      ' 0=Narrow, 1=Normal, 2=Wide
    LineSpacing       As UByte      ' 0=1.0x, 1=1.5x, 2=2.0x
    ShowPageNums      As UByte      ' 0=Off, 1=On
    Reserved          As UShort
    TextLen           As UInteger
    HeaderText(0 To 31) As UByte
End Type

Type LayoutLine Field = 1
    StartIdx As Integer
    CharLen  As Integer
    PageNum  As UShort
    LineY    As UShort              ' Y offset inside page
    LineH    As UByte
    Align    As UByte
    IsParaEnd As UByte
    Pad0     As UByte
End Type

' ============================================================================
' Built-In 5x7 Core ASCII Bitmap Font (Chars 32..126, 95 x 7 = 665 bytes)
' Bits 4..0 represent columns left..right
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

' ============================================================================
' Global Buffers (.bss - 0 bytes on disk)
' ============================================================================
Dim Shared PalRgb(0 To 71) As UByte = { _
    17,  24,  39,    0,   0, 170,    0, 170,   0,    0, 170, 170, _
   170,   0,   0,  170,   0, 170,  170,  85,   0,  203, 213, 225, _
    13,  17,  23,   85,  85, 255,   34, 197,  94,   85, 255, 255, _
   255,  85,  85,  255,  85, 255,  245, 158,  11,  250, 250, 250, _
    27,  34,  44,   18,  24,  33,   31,  41,  55,   51,  65,  85, _
    37,  99, 235,   34, 211, 238,  248, 250, 252,  148, 163, 184  _
}

Dim Shared ScrW As Integer
Dim Shared ScrH As Integer
Dim Shared ActiveGfxMode As UByte
Dim Shared Fb(0 To (MAX_ScrW * MAX_ScrH) - 1) As UByte
Dim Shared CursorBg(0 To 119) As UByte
Dim Shared CursorSaved As UByte
Dim Shared SavedCurX As Integer
Dim Shared SavedCurY As Integer

Dim Shared DocText(0 To DOC_MAX_LEN - 1) As UByte
Dim Shared DocAttr(0 To DOC_MAX_LEN - 1) As UByte
Dim Shared DocLen As Integer
Dim Shared CursorPos As Integer
Dim Shared CurAttr As UByte
Dim Shared DocDirty As UByte
Dim Shared DocPath(0 To 63) As UByte
Dim Shared DocHeaderText(0 To 31) As UByte

' Undo Snapshot (1-level full document undo)
Dim Shared UndoText(0 To DOC_MAX_LEN - 1) As UByte
Dim Shared UndoAttr(0 To DOC_MAX_LEN - 1) As UByte
Dim Shared UndoLen As Integer
Dim Shared UndoCur As Integer
Dim Shared UndoAvail As UByte

' Page Layout Settings
Dim Shared PaperSize As UByte       ' 0=Letter (8.5x11), 1=A4 (8.3x11.7)
Dim Shared MarginPreset As UByte    ' 0=Narrow (28px), 1=Normal (44px), 2=Wide (64px)
Dim Shared LineSpacing As UByte     ' 0=Single, 1=1.5x, 2=Double
Dim Shared ShowPageNums As UByte    ' 1=On, 0=Off
Dim Shared PreviewMode As UByte     ' 0=Edit, 1=Full-Page Preview
Dim Shared PreviewPage As Integer   ' 0-based page in preview
Dim Shared DockVisible As UByte     ' 1=Shown, 0=Hidden
Dim Shared DockOnLeft As UByte      ' 0=Right (default), 1=Left
Dim Shared ScrollY As Integer       ' Vertical pixel scroll in Edit mode

' Layout Cache
Dim Shared Lines(0 To MAX_LAYOUT_LINES - 1) As LayoutLine
Dim Shared LineCount As Integer
Dim Shared TotalPages As Integer
Dim Shared LayoutDirty As UByte
Dim Shared WordCount As Integer

' UI / Mouse / Menu / Modal State
Dim Shared MouseX As Integer
Dim Shared MouseY As Integer
Dim Shared PrevButtons As UInteger
Dim Shared ActiveMenu As UByte
Dim Shared MenuSel As Integer
Dim Shared ActiveModal As UByte
Dim Shared ConfirmAction As UByte
Dim Shared ModalRoomId As Integer
Dim Shared PickFiles(0 To MAX_PICK_FILES - 1) As HxpDirEntry
Dim Shared PickCount As Integer
Dim Shared PickSel As Integer
Dim Shared SaveNameBuf(0 To 47) As UByte
Dim Shared SaveNameLen As Integer
Dim Shared SaveFmt As UByte         ' 0=.DVP, 1=.RTF, 2=.TXT
Dim Shared HeaderEditBuf(0 To 31) As UByte
Dim Shared HeaderEditLen As Integer
Dim Shared PrintScope As UByte      ' 0=All Pages, 1=Current Page
Dim Shared PrintCopies As UByte     ' 1..9
Dim Shared PrintDraft As UByte      ' 0=ESC/P Formatted, 1=Draft Plain
Dim Shared StatusMsg(0 To 63) As UByte
Dim Shared StatusUntil As UInteger
Dim Shared NeedsRedraw As UByte
Dim Shared AppQuit As UByte
Dim Shared LastBlink As UInteger
Dim Shared CaretVis As UByte

' Streaming File & Spool Scratch Buffer
Dim Shared IoBuf(0 To IO_BUF_MAX - 1) As UByte
Dim Shared ArgBuf(0 To 79) As UByte

' ============================================================================
' INT 0x80 Syscall Wrappers
' ============================================================================
Sub SysExit(ByVal code As Integer)
    hxp_syscall3(SYS_EXIT, CUInt(code), 0, 0)
End Sub

Sub SysPrint(ByVal s As ZString Ptr)
    hxp_syscall3(SYS_PRINT, Cast(UInteger, s), 0, 0)
End Sub

Sub SysGfxPalette(ByVal startIdx As UInteger, ByVal count As UInteger, ByVal rgbPtr As UByte Ptr)
    hxp_syscall3(SYS_GFX_PALETTE, startIdx, count, Cast(UInteger, rgbPtr))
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

Function SysListRoom(ByVal rId As Integer, ByVal idx As UInteger, ByVal outPtr As HxpDirEntry Ptr) As Integer
    Return hxp_syscall3(SYS_LIST_ROOM, CUInt(rId), idx, Cast(UInteger, outPtr))
End Function

Function SysGetArgs(ByVal dst As UByte Ptr, ByVal maxLen As UInteger) As Integer
    Return hxp_syscall3(SYS_GET_ARGS, Cast(UInteger, dst), maxLen, 0)
End Function

Function SysFileOpen(ByVal path As UByte Ptr, ByVal mode As UInteger, ByVal prealloc As UInteger) As Integer
    Return hxp_syscall3(SYS_FILE_OPEN, Cast(UInteger, path), mode, prealloc)
End Function

Function SysFileRead(ByVal fd As Integer, ByVal dst As UByte Ptr, ByVal maxLen As UInteger) As Integer
    Return hxp_syscall3(SYS_FILE_READ, CUInt(fd), Cast(UInteger, dst), maxLen)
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

Sub SysGfxBlit(ByVal vsync As UInteger)
    hxp_syscall3(SYS_GFX_BLIT, Cast(UInteger, @Fb(0)), vsync, 0)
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
' Freestanding String & Memory Helpers
' ============================================================================
Function CharUp(ByVal c As UByte) As UByte
    If c >= 97 And c <= 122 Then Return c - 32
    Return c
End Function

Sub MemCopy(ByVal dst As UByte Ptr, ByVal src As UByte Ptr, ByVal n As Integer)
    For i As Integer = 0 To n - 1
        dst[i] = src[i]
    Next
End Sub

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

Sub StrAppendInt(ByVal dst As UByte Ptr, ByVal v As Integer, ByVal maxLen As Integer)
    Dim tmp(0 To 15) As UByte
    Dim n As Integer = 0
    Dim u As Integer = v
    If u < 0 Then
        StrAppendZ(dst, @"-", maxLen)
        u = -u
    End If
    If u = 0 Then
        StrAppendZ(dst, @"0", maxLen)
        Exit Sub
    End If
    While u > 0 And n < 12
        tmp(n) = CUByte((u Mod 10) + 48)
        u = u \ 10
        n += 1
    Wend
    Dim dLen As Integer = StrLenZ(dst)
    For i As Integer = n - 1 To 0 Step -1
        If dLen < (maxLen - 1) Then
            dst[dLen] = tmp(i)
            dLen += 1
        End If
    Next
    dst[dLen] = 0
End Sub

Function StrEndsWithI(ByVal s As UByte Ptr, ByVal suffix As ZString Ptr) As Integer
    Dim sLen As Integer = StrLenZ(s)
    Dim suf As UByte Ptr = Cast(UByte Ptr, suffix)
    Dim fLen As Integer = StrLenZ(suf)
    If fLen > sLen Then Return 0
    For i As Integer = 0 To fLen - 1
        If CharUp(s[sLen - fLen + i]) <> CharUp(suf[i]) Then Return 0
    Next
    Return 1
End Function

Sub SetStatus(ByVal msg As ZString Ptr, ByVal ticks As UInteger)
    StrCopyZ(@StatusMsg(0), msg, 64)
    StatusUntil = SysGetTicks() + ticks
    NeedsRedraw = 1
End Sub

Function RoomPrefix(ByVal rId As Integer) As ZString Ptr
    If rId = 2 Then Return @"SHELF:"
    If rId = 3 Then Return @"DRAWER:"
    If rId = 5 Then Return @"ATTIC:"
    If rId = 6 Then Return @"ENTRY:"
    If rId = 7 Then Return @"GARAGE:"
    Return @"SHELF:"
End Function

' ============================================================================
' 32-bit TrueColor Framebuffer Primitives (640x480)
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

' ============================================================================
' Typographic Font Renderer (Sans, Serif, Mono + Bold, Italic, Underline, H1)
' ============================================================================
Function GlyphAdvance(ByVal ch As UByte, ByVal attr As UByte) As Integer
    Dim fontId As UByte = attr And ATTR_FONT_MASK
    Dim scale As Integer = 1
    If (attr And ATTR_HEADING) <> 0 Then scale = 2
    Dim adv As Integer = 7
    If fontId = FONT_MONO Then
        adv = 7
    Else
        ' Proportional metrics for Sans & Serif
        If ch = 32 Then
            adv = 5
        ElseIf ch = 105 Or ch = 108 Or ch = 33 Or ch = 46 Or ch = 44 Or ch = 58 Or ch = 59 Or ch = 39 Or ch = 124 Then
            adv = 4
        ElseIf ch = 102 Or ch = 106 Or ch = 114 Or ch = 116 Or ch = 73 Or ch = 40 Or ch = 41 Then
            adv = 5
        ElseIf ch = 109 Or ch = 119 Or ch = 77 Or ch = 87 Then
            adv = 8
        Else
            adv = 7
        End If
        If fontId = FONT_SERIF And ch <> 32 Then adv += 1
    End If
    If (attr And ATTR_BOLD) <> 0 Then adv += 1
    Return adv * scale
End Function

Function DrawStyledChar(ByVal px As Integer, ByVal py As Integer, ByVal ch As UByte, ByVal attr As UByte, ByVal col As UByte, ByVal clipTop As Integer, ByVal clipBot As Integer) As Integer
    Dim adv As Integer = GlyphAdvance(ch, attr)
    If ch < 32 Or ch > 126 Then Return adv

    Dim fontId As UByte = attr And ATTR_FONT_MASK
    Dim isBold As Integer = 0
    If (attr And ATTR_BOLD) <> 0 Or (attr And ATTR_HEADING) <> 0 Then isBold = 1
    Dim isItal As Integer = 0
    If (attr And ATTR_ITALIC) <> 0 Then isItal = 1
    Dim scale As Integer = 1
    If (attr And ATTR_HEADING) <> 0 Then scale = 2

    Dim gBase As Integer = (CInt(ch) - 32) * 7
    For gy As Integer = 0 To 6
        Dim rowBits As UByte = Font5x7(gBase + gy)
        Dim slant As Integer = 0
        If isItal <> 0 And gy < 3 Then slant = 1
        If isItal <> 0 And gy > 4 Then slant = -1

        For gx As Integer = 0 To 4
            If (rowBits And (CUByte(&h10) Shr gx)) <> 0 Then
                Dim dx As Integer = px + ((gx + slant) * scale)
                Dim dy As Integer = py + (gy * scale)
                If dy >= clipTop And dy < clipBot Then
                    FillRect(dx, dy, scale, scale, col)
                    If isBold <> 0 Then FillRect(dx + scale, dy, scale, scale, col)
                    ' Serif foot/cap embellishment on baseline & cap-line
                    If fontId = FONT_SERIF And (gy = 0 Or gy = 6) Then
                        If dx - 1 >= 0 Then PutPx(dx - 1, dy, col)
                        PutPx(dx + scale, dy, col)
                    End If
                End If
            End If
        Next
    Next

    If (attr And ATTR_UNDER) <> 0 Then
        Dim uy As Integer = py + (8 * scale)
        If uy >= clipTop And uy < clipBot Then
            FillRect(px, uy, adv - scale, scale, col)
        End If
    End If

    Return adv
End Function

Sub DrawUiText(ByVal x As Integer, ByVal y As Integer, ByVal s As ZString Ptr, ByVal col As UByte)
    Dim p As UByte Ptr = Cast(UByte Ptr, s)
    Dim cx As Integer = x
    Dim i As Integer = 0
    While p[i] <> 0
        cx += DrawStyledChar(cx, y, p[i], FONT_MONO, col, 0, ScrH)
        i += 1
    Wend
End Sub

' ============================================================================
' Page Metrics & Automatic Word-Wrap / Pagination Engine
' ============================================================================
Function GetPageW() As Integer
    If ScrW >= 1024 Then
        If PaperSize = 1 Then Return 596 ' A4 (1:1 72 DPI)
        Return 612                       ' US Letter (8.5in x 72 DPI)
    End If
    If PaperSize = 1 Then Return 528
    Return 544
End Function

Function GetPageH() As Integer
    If ScrW >= 1024 Then
        If PaperSize = 1 Then Return 842 ' A4
        Return 792                       ' US Letter (11in x 72 DPI)
    End If
    If PaperSize = 1 Then Return 746
    Return 704
End Function

Function GetMarginPx() As Integer
    If MarginPreset = 0 Then Return 28 ' Narrow
    If MarginPreset = 2 Then Return 60 ' Wide
    Return 44                          ' Normal
End Function

Function GetLineStep(ByVal isH1 As Integer) As Integer
    Dim baseH As Integer = 11
    If isH1 <> 0 Then baseH = 20
    If LineSpacing = 1 Then Return (baseH * 3) \ 2
    If LineSpacing = 2 Then Return baseH * 2
    Return baseH
End Function

Sub RecalcLayout()
    Dim pageW As Integer = GetPageW()
    Dim pageH As Integer = GetPageH()
    Dim mPx As Integer = GetMarginPx()
    Dim maxTextW As Integer = pageW - (mPx * 2)
    Dim topY As Integer = mPx + 14
    Dim botY As Integer = pageH - mPx - 14

    LineCount = 0
    WordCount = 0
    Dim inWord As Integer = 0
    For i As Integer = 0 To DocLen - 1
        Dim c As UByte = DocText(i)
        If c > 32 Then
            If inWord = 0 Then
                WordCount += 1
                inWord = 1
            End If
        Else
            inWord = 0
        End If
    Next

    Dim curPage As Integer = 0
    Dim curY As Integer = topY
    Dim idx As Integer = 0

    Do
        If LineCount >= MAX_LAYOUT_LINES Then Exit Do
        Dim lineStart As Integer = idx
        Dim curW As Integer = 0
        Dim lastSpace As Integer = -1
        Dim isH1 As Integer = 0
        Dim pAlign As UByte = (CurAttr And ATTR_ALIGN_MASK) Shr ATTR_ALIGN_SHIFT
        If idx < DocLen Then
            pAlign = (DocAttr(idx) And ATTR_ALIGN_MASK) Shr ATTR_ALIGN_SHIFT
        End If

        Dim hitNewline As Integer = 0
        While idx < DocLen
            Dim ch As UByte = DocText(idx)
            Dim at As UByte = DocAttr(idx)
            If ch = 10 Then
                hitNewline = 1
                Exit While
            End If
            If (at And ATTR_HEADING) <> 0 Then isH1 = 1
            Dim cw As Integer = GlyphAdvance(ch, at)
            If curW + cw > maxTextW And idx > lineStart Then
                If lastSpace > lineStart Then
                    idx = lastSpace + 1
                End If
                Exit While
            End If
            If ch = 32 Then lastSpace = idx
            curW += cw
            idx += 1
        Wend

        Dim lh As Integer = GetLineStep(isH1)
        If curY + lh > botY And curY > topY Then
            curPage += 1
            curY = topY
        End If

        Lines(LineCount).StartIdx  = lineStart
        Lines(LineCount).CharLen   = idx - lineStart
        Lines(LineCount).PageNum   = CUShort(curPage)
        Lines(LineCount).LineY     = CUShort(curY)
        Lines(LineCount).LineH     = CUByte(lh)
        Lines(LineCount).Align     = pAlign
        Lines(LineCount).IsParaEnd = IIf(hitNewline <> 0 Or idx >= DocLen, 1, 0)
        LineCount += 1

        curY += lh
        If hitNewline <> 0 Then
            idx += 1
            If idx = DocLen Then
                ' Trailing empty line after final newline
                If LineCount < MAX_LAYOUT_LINES Then
                    If curY + GetLineStep(0) > botY Then
                        curPage += 1
                        curY = topY
                    End If
                    Lines(LineCount).StartIdx  = idx
                    Lines(LineCount).CharLen   = 0
                    Lines(LineCount).PageNum   = CUShort(curPage)
                    Lines(LineCount).LineY     = CUShort(curY)
                    Lines(LineCount).LineH     = CUByte(GetLineStep(0))
                    Lines(LineCount).Align     = (CurAttr And ATTR_ALIGN_MASK) Shr ATTR_ALIGN_SHIFT
                    Lines(LineCount).IsParaEnd = 1
                    LineCount += 1
                End If
                Exit Do
            End If
        ElseIf idx >= DocLen Then
            Exit Do
        End If
    Loop

    If LineCount = 0 Then
        Lines(0).StartIdx  = 0
        Lines(0).CharLen   = 0
        Lines(0).PageNum   = 0
        Lines(0).LineY     = CUShort(topY)
        Lines(0).LineH     = CUByte(GetLineStep(0))
        Lines(0).Align     = ALIGN_LEFT
        Lines(0).IsParaEnd = 1
        LineCount = 1
    End If

    TotalPages = CInt(Lines(LineCount - 1).PageNum) + 1
    If PreviewPage >= TotalPages Then PreviewPage = TotalPages - 1
    If PreviewPage < 0 Then PreviewPage = 0
    LayoutDirty = 0
End Sub

Function FindCursorLine() As Integer
    For i As Integer = 0 To LineCount - 1
        Dim s As Integer = Lines(i).StartIdx
        Dim e As Integer = s + Lines(i).CharLen
        If CursorPos >= s And CursorPos <= e Then
            If CursorPos = e And i + 1 < LineCount Then
                If Lines(i + 1).StartIdx = CursorPos And Lines(i).IsParaEnd = 0 Then
                    Continue For
                End If
            End If
            Return i
        End If
    Next
    Return LineCount - 1
End Function

Sub EnsureCursorVisible()
    If LayoutDirty <> 0 Then RecalcLayout()
    Dim ln As Integer = FindCursorLine()
    Dim pageH As Integer = GetPageH()
    Dim pageGap As Integer = 18
    Dim docY As Integer = (CInt(Lines(ln).PageNum) * (pageH + pageGap)) + CInt(Lines(ln).LineY)
    Dim viewH As Integer = ScrH - BAR_TOP_H - BAR_BOT_H - RULER_H - 12
    If docY < ScrollY + 16 Then
        ScrollY = docY - 24
        If ScrollY < 0 Then ScrollY = 0
    ElseIf docY + CInt(Lines(ln).LineH) > ScrollY + viewH - 16 Then
        ScrollY = docY + CInt(Lines(ln).LineH) - viewH + 24
    End If
End Sub

' ============================================================================
' Undo & Document Editing Operations
' ============================================================================
Sub SaveUndo()
    If DocLen > 0 Then
        MemCopy(@UndoText(0), @DocText(0), DocLen)
        MemCopy(@UndoAttr(0), @DocAttr(0), DocLen)
    End If
    UndoLen = DocLen
    UndoCur = CursorPos
    UndoAvail = 1
End Sub

Sub DoUndo()
    If UndoAvail = 0 Then
        SetStatus(@"Nothing to undo", 150)
        Exit Sub
    End If
    If UndoLen > 0 Then
        MemCopy(@DocText(0), @UndoText(0), UndoLen)
        MemCopy(@DocAttr(0), @UndoAttr(0), UndoLen)
    End If
    DocLen = UndoLen
    CursorPos = UndoCur
    If CursorPos > DocLen Then CursorPos = DocLen
    UndoAvail = 0
    DocDirty = 1
    LayoutDirty = 1
    NeedsRedraw = 1
    SetStatus(@"Undid last change", 150)
End Sub

Sub DocInsertChar(ByVal ch As UByte)
    If DocLen >= DOC_MAX_LEN - 1 Then
        SetStatus(@"Document buffer full (32 KB)", 200)
        Exit Sub
    End If
    SaveUndo()
    For i As Integer = DocLen To CursorPos + 1 Step -1
        DocText(i) = DocText(i - 1)
        DocAttr(i) = DocAttr(i - 1)
    Next
    DocText(CursorPos) = ch
    DocAttr(CursorPos) = CurAttr
    DocLen += 1
    CursorPos += 1
    DocDirty = 1
    LayoutDirty = 1
    EnsureCursorVisible()
    NeedsRedraw = 1
End Sub

Sub DocBackspace()
    If CursorPos <= 0 Then Exit Sub
    SaveUndo()
    For i As Integer = CursorPos - 1 To DocLen - 2
        DocText(i) = DocText(i + 1)
        DocAttr(i) = DocAttr(i + 1)
    Next
    DocLen -= 1
    CursorPos -= 1
    DocDirty = 1
    LayoutDirty = 1
    EnsureCursorVisible()
    NeedsRedraw = 1
End Sub

Sub DocDelete()
    If CursorPos >= DocLen Then Exit Sub
    SaveUndo()
    For i As Integer = CursorPos To DocLen - 2
        DocText(i) = DocText(i + 1)
        DocAttr(i) = DocAttr(i + 1)
    Next
    DocLen -= 1
    DocDirty = 1
    LayoutDirty = 1
    EnsureCursorVisible()
    NeedsRedraw = 1
End Sub

' Apply alignment to the entire current paragraph
Sub ApplyParagraphAlign(ByVal newAlign As UByte)
    CurAttr = (CurAttr And (Not ATTR_ALIGN_MASK)) Or ((newAlign And 3) Shl ATTR_ALIGN_SHIFT)
    Dim pStart As Integer = CursorPos
    While pStart > 0 And DocText(pStart - 1) <> 10
        pStart -= 1
    Wend
    Dim pEnd As Integer = CursorPos
    While pEnd < DocLen And DocText(pEnd) <> 10
        pEnd += 1
    Wend
    For i As Integer = pStart To pEnd - 1
        DocAttr(i) = (DocAttr(i) And (Not ATTR_ALIGN_MASK)) Or ((newAlign And 3) Shl ATTR_ALIGN_SHIFT)
    Next
    DocDirty = 1
    LayoutDirty = 1
    NeedsRedraw = 1
End Sub

Function GetParaStart(ByVal posIdx As Integer) As Integer
    Dim pStart As Integer = posIdx
    While pStart > 0 And DocText(pStart - 1) <> 10
        pStart -= 1
    Wend
    Return pStart
End Function

Function IsParaBulleted(ByVal posIdx As Integer) As Integer
    Dim pStart As Integer = GetParaStart(posIdx)
    If pStart + 1 < DocLen And DocText(pStart) = 42 And DocText(pStart + 1) = 32 Then Return 1
    Return 0
End Function

Sub ToggleParagraphBullet()
    Dim pStart As Integer = GetParaStart(CursorPos)
    If pStart + 1 < DocLen And DocText(pStart) = 42 And DocText(pStart + 1) = 32 Then
        ' Remove leading "* "
        SaveUndo()
        For i As Integer = pStart To DocLen - 3
            DocText(i) = DocText(i + 2)
            DocAttr(i) = DocAttr(i + 2)
        Next
        DocLen -= 2
        If CursorPos >= pStart + 2 Then
            CursorPos -= 2
        ElseIf CursorPos > pStart Then
            CursorPos = pStart
        End If
    Else
        If DocLen + 2 >= DOC_MAX_LEN Then Exit Sub
        SaveUndo()
        For i As Integer = DocLen + 1 To pStart + 2 Step -1
            DocText(i) = DocText(i - 2)
            DocAttr(i) = DocAttr(i - 2)
        Next
        Dim bAttr As UByte = CurAttr
        If pStart + 2 < DocLen + 2 Then bAttr = DocAttr(pStart + 2)
        DocText(pStart)     = 42 ' '*'
        DocAttr(pStart)     = bAttr
        DocText(pStart + 1) = 32 ' ' '
        DocAttr(pStart + 1) = bAttr
        DocLen += 2
        If CursorPos >= pStart Then CursorPos += 2
    End If
    DocDirty = 1
    LayoutDirty = 1
    EnsureCursorVisible()
    NeedsRedraw = 1
End Sub

Sub DocNew()
    DocLen = 0
    CursorPos = 0
    ScrollY = 0
    CurAttr = FONT_SANS
    PaperSize = 0
    MarginPreset = 1
    LineSpacing = 0
    ShowPageNums = 1
    DocDirty = 0
    UndoAvail = 0
    StrCopyZ(@DocPath(0), @"SHELF:UNTITLED.DVP", 64)
    DocHeaderText(0) = 0
    LayoutDirty = 1
    NeedsRedraw = 1
    SetStatus(@"New document", 150)
End Sub

' ============================================================================
' File I/O: Native .DVP, Plain .TXT, and MS Word / Google Docs .RTF
' ============================================================================
Sub IoAppendByte(ByRef posIdx As Integer, ByVal b As UByte)
    If posIdx < IO_BUF_MAX - 1 Then
        IoBuf(posIdx) = b
        posIdx += 1
    End If
End Sub

Sub IoAppendStr(ByRef posIdx As Integer, ByVal s As ZString Ptr)
    Dim p As UByte Ptr = Cast(UByte Ptr, s)
    Dim i As Integer = 0
    While p[i] <> 0 And posIdx < IO_BUF_MAX - 1
        IoBuf(posIdx) = p[i]
        posIdx += 1
        i += 1
    Wend
End Sub

Function StreamWriteAll(ByVal path As UByte Ptr, ByVal src As UByte Ptr, ByVal byteLen As Integer) As Integer
    Dim fd As Integer = SysFileOpen(path, HFS_MODE_WRITE, CUInt(byteLen))
    If fd < 0 Then Return 0
    Dim done As Integer = 0
    While done < byteLen
        Dim chunk As Integer = byteLen - done
        If chunk > 4096 Then chunk = 4096
        Dim w As Integer = SysFileWrite(fd, src + done, CUInt(chunk))
        If w <> chunk Then
            SysFileClose(fd)
            Return 0
        End If
        done += w
    Wend
    If SysFileClose(fd) <> 0 Then Return 0
    Return 1
End Function

Function StreamReadAll(ByVal path As UByte Ptr, ByVal dst As UByte Ptr, ByVal maxBytes As Integer) As Integer
    Dim fd As Integer = SysFileOpen(path, HFS_MODE_READ, 0)
    If fd < 0 Then Return -1
    Dim done As Integer = 0
    While done < maxBytes
        Dim chunk As Integer = maxBytes - done
        If chunk > 4096 Then chunk = 4096
        Dim r As Integer = SysFileRead(fd, dst + done, CUInt(chunk))
        If r < 0 Then
            SysFileClose(fd)
            Return -1
        ElseIf r = 0 Then
            Exit While
        End If
        done += r
    Wend
    SysFileClose(fd)
    Return done
End Function

Function SaveDocument(ByVal path As UByte Ptr, ByVal fmt As UByte) As Integer
    Dim outLen As Integer = 0
    If fmt = 0 Then
        ' Native .DVP binary format
        Dim hdr As DvpHeader Ptr = Cast(DvpHeader Ptr, @IoBuf(0))
        hdr->Magic(0) = 68 : hdr->Magic(1) = 86 : hdr->Magic(2) = 80 : hdr->Magic(3) = 49 ' "DVP1"
        hdr->Version      = 1
        hdr->PaperSize    = PaperSize
        hdr->MarginPreset = MarginPreset
        hdr->LineSpacing  = LineSpacing
        hdr->ShowPageNums = ShowPageNums
        hdr->Reserved     = 0
        hdr->TextLen      = CUInt(DocLen)
        StrCopyZ(@hdr->HeaderText(0), Cast(ZString Ptr, @DocHeaderText(0)), 32)
        outLen = SizeOf(DvpHeader)
        If outLen + (DocLen * 2) > IO_BUF_MAX Then Return 0
        If DocLen > 0 Then
            MemCopy(@IoBuf(outLen), @DocText(0), DocLen)
            outLen += DocLen
            MemCopy(@IoBuf(outLen), @DocAttr(0), DocLen)
            outLen += DocLen
        End If
    ElseIf fmt = 1 Then
        ' Rich Text Format (.RTF) - Compatible with MS Word & Google Docs
        IoAppendStr(outLen, @"{\rtf1\ansi\deff0{\fonttbl{\f0\fswiss Arial;}{\f1\froman Times New Roman;}{\f2\fmodern Courier New;}}")
        If PaperSize = 1 Then
            IoAppendStr(outLen, @"\paperw11906\paperh16838")
        Else
            IoAppendStr(outLen, @"\paperw12240\paperh15840")
        End If
        If MarginPreset = 0 Then
            IoAppendStr(outLen, @"\margl720\margr720\margt720\margb720")
        ElseIf MarginPreset = 2 Then
            IoAppendStr(outLen, @"\margl2160\margr2160\margt1440\margb1440")
        Else
            IoAppendStr(outLen, @"\margl1440\margr1440\margt1440\margb1440")
        End If
        IoAppendByte(outLen, 10)

        Dim lastFont As UByte = 255
        Dim lastBold As UByte = 0
        Dim lastItal As UByte = 0
        Dim lastUnd  As UByte = 0
        Dim lastH1   As UByte = 0
        Dim newPara  As Integer = 1

        For i As Integer = 0 To DocLen - 1
            Dim ch As UByte = DocText(i)
            Dim at As UByte = DocAttr(i)
            If newPara <> 0 Then
                Dim al As UByte = (at And ATTR_ALIGN_MASK) Shr ATTR_ALIGN_SHIFT
                IoAppendStr(outLen, @"\pard")
                If al = ALIGN_CENTER Then
                    IoAppendStr(outLen, @"\qc")
                ElseIf al = ALIGN_RIGHT Then
                    IoAppendStr(outLen, @"\qr")
                ElseIf al = ALIGN_JUSTIFY Then
                    IoAppendStr(outLen, @"\qj")
                Else
                    IoAppendStr(outLen, @"\ql")
                End If
                If LineSpacing = 1 Then IoAppendStr(outLen, @"\sl360\slmult1")
                If LineSpacing = 2 Then IoAppendStr(outLen, @"\sl480\slmult1")
                IoAppendByte(outLen, 32)
                newPara = 0
            End If

            If ch = 10 Then
                IoAppendStr(outLen, @"\par")
                IoAppendByte(outLen, 10)
                newPara = 1
                Continue For
            End If

            Dim fId As UByte = at And ATTR_FONT_MASK
            Dim bOn As UByte = IIf((at And ATTR_BOLD) <> 0, 1, 0)
            Dim iOn As UByte = IIf((at And ATTR_ITALIC) <> 0, 1, 0)
            Dim uOn As UByte = IIf((at And ATTR_UNDER) <> 0, 1, 0)
            Dim hOn As UByte = IIf((at And ATTR_HEADING) <> 0, 1, 0)

            Dim emittedCtrl As Integer = 0
            If fId <> lastFont Then
                If fId = FONT_SERIF Then
                    IoAppendStr(outLen, @"\f1")
                ElseIf fId = FONT_MONO Then
                    IoAppendStr(outLen, @"\f2")
                Else
                    IoAppendStr(outLen, @"\f0")
                End If
                lastFont = fId
                emittedCtrl = 1
            End If
            If hOn <> lastH1 Then
                If hOn <> 0 Then IoAppendStr(outLen, @"\fs40") Else IoAppendStr(outLen, @"\fs24")
                lastH1 = hOn
                emittedCtrl = 1
            End If
            If bOn <> lastBold Then
                If bOn <> 0 Then IoAppendStr(outLen, @"\b") Else IoAppendStr(outLen, @"\b0")
                lastBold = bOn
                emittedCtrl = 1
            End If
            If iOn <> lastItal Then
                If iOn <> 0 Then IoAppendStr(outLen, @"\i") Else IoAppendStr(outLen, @"\i0")
                lastItal = iOn
                emittedCtrl = 1
            End If
            If uOn <> lastUnd Then
                If uOn <> 0 Then IoAppendStr(outLen, @"\ul") Else IoAppendStr(outLen, @"\ulnone")
                lastUnd = uOn
                emittedCtrl = 1
            End If
            If emittedCtrl <> 0 Then IoAppendByte(outLen, 32)

            If ch = 92 Or ch = 123 Or ch = 125 Then
                IoAppendByte(outLen, 92)
            End If
            IoAppendByte(outLen, ch)
        Next
        IoAppendStr(outLen, @"}")
    Else
        ' Plain .TXT export
        If DocLen > 0 Then
            MemCopy(@IoBuf(0), @DocText(0), DocLen)
            outLen = DocLen
        End If
    End If

    If StreamWriteAll(path, @IoBuf(0), outLen) = 0 Then Return 0
    StrCopyZ(@DocPath(0), Cast(ZString Ptr, path), 64)
    DocDirty = 0
    Return 1
End Function

Function HexVal(ByVal c As UByte) As Integer
    If c >= 48 And c <= 57 Then Return CInt(c - 48)
    If c >= 65 And c <= 70 Then Return CInt(c - 55)
    If c >= 97 And c <= 102 Then Return CInt(c - 87)
    Return 0
End Function

Sub ImportRtfBuffer(ByVal buf As UByte Ptr, ByVal byteLen As Integer)
    DocLen = 0
    CursorPos = 0
    Dim stAttr As UByte = FONT_SANS
    Dim stStack(0 To 31) As UByte
    Dim skipStack(0 To 31) As UByte
    Dim depth As Integer = 0
    Dim skipGroup As UByte = 0

    Dim i As Integer = 0
    While i < byteLen And DocLen < DOC_MAX_LEN - 1
        Dim c As UByte = buf[i]
        If c = 123 Then ' '{'
            If depth < 31 Then
                stStack(depth) = stAttr
                skipStack(depth) = skipGroup
                depth += 1
            End If
            i += 1
        ElseIf c = 125 Then ' '}'
            If depth > 0 Then
                depth -= 1
                stAttr = stStack(depth)
                skipGroup = skipStack(depth)
            End If
            i += 1
        ElseIf c = 92 Then ' '\'
            i += 1
            If i >= byteLen Then Exit While
            Dim nc As UByte = buf[i]
            If nc = 92 Or nc = 123 Or nc = 125 Then
                If skipGroup = 0 Then
                    DocText(DocLen) = nc : DocAttr(DocLen) = stAttr : DocLen += 1
                End If
                i += 1
            ElseIf nc = 42 Then ' '\*' ignorable destination
                skipGroup = 1
                i += 1
            ElseIf nc = 39 And i + 2 < byteLen Then ' \'hh hex char
                Dim hv As UByte = CUByte((HexVal(buf[i + 1]) Shl 4) Or HexVal(buf[i + 2]))
                If skipGroup = 0 Then
                    If hv = &h91 Or hv = &h92 Then hv = 39
                    If hv = &h93 Or hv = &h94 Then hv = 34
                    If hv = &h96 Or hv = &h97 Then hv = 45
                    If hv >= 32 And hv <= 126 Then
                        DocText(DocLen) = hv : DocAttr(DocLen) = stAttr : DocLen += 1
                    End If
                End If
                i += 3
            ElseIf nc = 10 Or nc = 13 Then
                If skipGroup = 0 Then
                    DocText(DocLen) = 10 : DocAttr(DocLen) = stAttr : DocLen += 1
                End If
                i += 1
            Else
                ' Read control word + optional signed numeric parameter
                Dim wordBuf(0 To 23) As UByte
                Dim wLen As Integer = 0
                While i < byteLen And wLen < 22
                    Dim wc As UByte = buf[i]
                    If (wc >= 65 And wc <= 90) Or (wc >= 97 And wc <= 122) Then
                        wordBuf(wLen) = wc : wLen += 1 : i += 1
                    Else
                        Exit While
                    End If
                Wend
                wordBuf(wLen) = 0

                Dim hasNum As Integer = 0
                Dim neg As Integer = 0
                Dim numVal As Integer = 0
                If i < byteLen And buf[i] = 45 Then neg = 1 : i += 1
                While i < byteLen And buf[i] >= 48 And buf[i] <= 57
                    hasNum = 1
                    numVal = (numVal * 10) + CInt(buf[i] - 48)
                    i += 1
                Wend
                If neg <> 0 Then numVal = -numVal
                If i < byteLen And buf[i] = 32 Then i += 1

                ' Check skipped metadata destinations
                If StrEndsWithI(@wordBuf(0), @"fonttbl") <> 0 Or _
                   StrEndsWithI(@wordBuf(0), @"colortbl") <> 0 Or _
                   StrEndsWithI(@wordBuf(0), @"stylesheet") <> 0 Or _
                   StrEndsWithI(@wordBuf(0), @"info") <> 0 Or _
                   StrEndsWithI(@wordBuf(0), @"pict") <> 0 Then
                    skipGroup = 1
                ElseIf skipGroup = 0 Then
                    If wLen = 3 And wordBuf(0) = 112 And wordBuf(1) = 97 And wordBuf(2) = 114 Then ' par
                        DocText(DocLen) = 10 : DocAttr(DocLen) = stAttr : DocLen += 1
                    ElseIf wLen = 4 And wordBuf(0) = 108 And wordBuf(1) = 105 And wordBuf(2) = 110 And wordBuf(3) = 101 Then ' line
                        DocText(DocLen) = 10 : DocAttr(DocLen) = stAttr : DocLen += 1
                    ElseIf wLen = 3 And wordBuf(0) = 116 And wordBuf(1) = 97 And wordBuf(2) = 98 Then ' tab
                        For sp As Integer = 0 To 3
                            If DocLen < DOC_MAX_LEN - 1 Then
                                DocText(DocLen) = 32 : DocAttr(DocLen) = stAttr : DocLen += 1
                            End If
                        Next
                    ElseIf wLen = 1 And wordBuf(0) = 98 Then ' b
                        If hasNum <> 0 And numVal = 0 Then stAttr = stAttr And (Not ATTR_BOLD) Else stAttr = stAttr Or ATTR_BOLD
                    ElseIf wLen = 1 And wordBuf(0) = 105 Then ' i
                        If hasNum <> 0 And numVal = 0 Then stAttr = stAttr And (Not ATTR_ITALIC) Else stAttr = stAttr Or ATTR_ITALIC
                    ElseIf wLen = 2 And wordBuf(0) = 117 And wordBuf(1) = 108 Then ' ul
                        If hasNum <> 0 And numVal = 0 Then stAttr = stAttr And (Not ATTR_UNDER) Else stAttr = stAttr Or ATTR_UNDER
                    ElseIf wLen = 6 And wordBuf(0) = 117 And wordBuf(1) = 108 And wordBuf(2) = 110 Then ' ulnone
                        stAttr = stAttr And (Not ATTR_UNDER)
                    ElseIf wLen = 1 And wordBuf(0) = 102 Then ' fN
                        Dim fSel As UByte = FONT_SANS
                        If numVal = 1 Then fSel = FONT_SERIF
                        If numVal = 2 Then fSel = FONT_MONO
                        stAttr = (stAttr And (Not ATTR_FONT_MASK)) Or fSel
                    ElseIf wLen = 2 And wordBuf(0) = 102 And wordBuf(1) = 115 Then ' fsN
                        If numVal >= 34 Then stAttr = stAttr Or ATTR_HEADING Else stAttr = stAttr And (Not ATTR_HEADING)
                    ElseIf wLen = 2 And wordBuf(0) = 113 And wordBuf(1) = 108 Then ' ql
                        stAttr = (stAttr And (Not ATTR_ALIGN_MASK)) Or (ALIGN_LEFT Shl ATTR_ALIGN_SHIFT)
                    ElseIf wLen = 2 And wordBuf(0) = 113 And wordBuf(1) = 99 Then ' qc
                        stAttr = (stAttr And (Not ATTR_ALIGN_MASK)) Or (ALIGN_CENTER Shl ATTR_ALIGN_SHIFT)
                    ElseIf wLen = 2 And wordBuf(0) = 113 And wordBuf(1) = 114 Then ' qr
                        stAttr = (stAttr And (Not ATTR_ALIGN_MASK)) Or (ALIGN_RIGHT Shl ATTR_ALIGN_SHIFT)
                    ElseIf wLen = 2 And wordBuf(0) = 113 And wordBuf(1) = 106 Then ' qj
                        stAttr = (stAttr And (Not ATTR_ALIGN_MASK)) Or (ALIGN_JUSTIFY Shl ATTR_ALIGN_SHIFT)
                    ElseIf wLen = 4 And wordBuf(0) = 112 And wordBuf(1) = 97 And wordBuf(2) = 114 And wordBuf(3) = 100 Then ' pard
                        stAttr = (stAttr And (Not ATTR_ALIGN_MASK))
                    End If
                End If
            End If
        ElseIf c = 10 Or c = 13 Then
            i += 1
        Else
            If skipGroup = 0 And c >= 32 And c <= 126 Then
                DocText(DocLen) = c
                DocAttr(DocLen) = stAttr
                DocLen += 1
            End If
            i += 1
        End If
    Wend
End Sub

Function LoadDocument(ByVal path As UByte Ptr) As Integer
    Dim nRead As Integer = StreamReadAll(path, @IoBuf(0), IO_BUF_MAX - 1)
    If nRead < 0 Then Return 0
    IoBuf(nRead) = 0

    If nRead >= SizeOf(DvpHeader) And IoBuf(0) = 68 And IoBuf(1) = 86 And IoBuf(2) = 80 And IoBuf(3) = 49 Then
        ' Native .DVP
        Dim hdr As DvpHeader Ptr = Cast(DvpHeader Ptr, @IoBuf(0))
        Dim tLen As Integer = CInt(hdr->TextLen)
        If tLen > DOC_MAX_LEN - 1 Then tLen = DOC_MAX_LEN - 1
        If SizeOf(DvpHeader) + (tLen * 2) > nRead Then Return 0
        PaperSize    = hdr->PaperSize
        MarginPreset = hdr->MarginPreset
        LineSpacing  = hdr->LineSpacing
        ShowPageNums = hdr->ShowPageNums
        StrCopyZ(@DocHeaderText(0), Cast(ZString Ptr, @hdr->HeaderText(0)), 32)
        DocLen = tLen
        If tLen > 0 Then
            MemCopy(@DocText(0), @IoBuf(SizeOf(DvpHeader)), tLen)
            MemCopy(@DocAttr(0), @IoBuf(SizeOf(DvpHeader) + tLen), tLen)
        End If
    ElseIf nRead >= 5 And IoBuf(0) = 123 And IoBuf(1) = 92 And IoBuf(2) = 114 And IoBuf(3) = 116 And IoBuf(4) = 102 Then
        ' Rich Text Format (.RTF)
        PaperSize = 0 : MarginPreset = 1 : LineSpacing = 0 : ShowPageNums = 1
        ImportRtfBuffer(@IoBuf(0), nRead)
    Else
        ' Plain Text (.TXT)
        PaperSize = 0 : MarginPreset = 1 : LineSpacing = 0 : ShowPageNums = 1
        DocLen = 0
        For i As Integer = 0 To nRead - 1
            If DocLen >= DOC_MAX_LEN - 1 Then Exit For
            Dim c As UByte = IoBuf(i)
            If c = 13 Then Continue For
            If c = 9 Then
                For sp As Integer = 0 To 3
                    If DocLen < DOC_MAX_LEN - 1 Then
                        DocText(DocLen) = 32 : DocAttr(DocLen) = FONT_MONO : DocLen += 1
                    End If
                Next
            ElseIf c = 10 Or (c >= 32 And c <= 126) Then
                DocText(DocLen) = c
                DocAttr(DocLen) = FONT_SANS
                DocLen += 1
            End If
        Next
    End If

    StrCopyZ(@DocPath(0), Cast(ZString Ptr, path), 64)
    CursorPos = 0
    ScrollY = 0
    DocDirty = 0
    UndoAvail = 0
    LayoutDirty = 1
    NeedsRedraw = 1
    Return 1
End Function

' ============================================================================
' Classic LPT1: Printer Pipeline (Epson ESC/P + Future Kernel Syscall Hook)
' ============================================================================
' HOOK POINT: Once Home adds a kernel LPT1: (0x378) parallel port syscall
' (e.g. SYS_LPT_WRITE), replace the spool write inside Print_FlushToLpt1()
' with direct streaming to the hardware syscall while keeping ESC/P intact.
Function Print_FlushToLpt1(ByVal spoolBuf As UByte Ptr, ByVal byteLen As Integer) As Integer
    ' Future hardware path:
    '   Return hxp_syscall3(SYS_LPT_WRITE, 0, Cast(UInteger, spoolBuf), CUInt(byteLen))
    ' Current staging path: spool ready-to-print LPT1: ESC/P stream to GARAGE:
    Return StreamWriteAll(Cast(UByte Ptr, @"GARAGE:LPT1.PRN"), spoolBuf, byteLen)
End Function

Function Print_SpoolDocument() As Integer
    If LayoutDirty <> 0 Then RecalcLayout()
    Dim curLn As Integer = FindCursorLine()
    Dim activePg As Integer = CInt(Lines(curLn).PageNum)
    Dim startPg As Integer = 0
    Dim endPg As Integer = TotalPages - 1
    If PrintScope = 1 Then
        startPg = activePg
        endPg = activePg
    End If

    Dim outLen As Integer = 0
    Dim leftPad As Integer = 4
    If MarginPreset = 0 Then leftPad = 2
    If MarginPreset = 2 Then leftPad = 8

    For copyIdx As Integer = 1 To CInt(PrintCopies)
        If PrintDraft = 0 Then
            ' ESC @ : Reset Epson ESC/P printer
            IoAppendByte(outLen, 27) : IoAppendByte(outLen, 64)
        End If

        For pg As Integer = startPg To endPg
            ' Optional running header
            If DocHeaderText(0) <> 0 Then
                For sp As Integer = 1 To leftPad : IoAppendByte(outLen, 32) : Next
                IoAppendStr(outLen, Cast(ZString Ptr, @DocHeaderText(0)))
                IoAppendByte(outLen, 13) : IoAppendByte(outLen, 10)
                IoAppendByte(outLen, 13) : IoAppendByte(outLen, 10)
            End If

            Dim bOn As UByte = 0
            Dim iOn As UByte = 0
            Dim uOn As UByte = 0
            Dim wOn As UByte = 0

            For lIdx As Integer = 0 To LineCount - 1
                If CInt(Lines(lIdx).PageNum) <> pg Then Continue For

                If PrintDraft = 0 Then
                    ' ESC a n : Justification (0=Left, 1=Center, 2=Right)
                    Dim escpAl As UByte = 0
                    If Lines(lIdx).Align = ALIGN_CENTER Then escpAl = 1
                    If Lines(lIdx).Align = ALIGN_RIGHT  Then escpAl = 2
                    IoAppendByte(outLen, 27) : IoAppendByte(outLen, 97) : IoAppendByte(outLen, escpAl)
                End If

                If Lines(lIdx).Align = ALIGN_LEFT Or Lines(lIdx).Align = ALIGN_JUSTIFY Then
                    For sp As Integer = 1 To leftPad : IoAppendByte(outLen, 32) : Next
                End If

                For k As Integer = 0 To Lines(lIdx).CharLen - 1
                    Dim idx As Integer = Lines(lIdx).StartIdx + k
                    Dim ch As UByte = DocText(idx)
                    Dim at As UByte = DocAttr(idx)

                    If PrintDraft = 0 Then
                        Dim nb As UByte = IIf((at And ATTR_BOLD) <> 0, 1, 0)
                        Dim ni As UByte = IIf((at And ATTR_ITALIC) <> 0, 1, 0)
                        Dim nu As UByte = IIf((at And ATTR_UNDER) <> 0, 1, 0)
                        Dim nw As UByte = IIf((at And ATTR_HEADING) <> 0, 1, 0)

                        If nb <> bOn Then
                            IoAppendByte(outLen, 27) : IoAppendByte(outLen, IIf(nb <> 0, 69, 70)) ' ESC E / ESC F
                            bOn = nb
                        End If
                        If ni <> iOn Then
                            IoAppendByte(outLen, 27) : IoAppendByte(outLen, IIf(ni <> 0, 52, 53)) ' ESC 4 / ESC 5
                            iOn = ni
                        End If
                        If nu <> uOn Then
                            IoAppendByte(outLen, 27) : IoAppendByte(outLen, 45) : IoAppendByte(outLen, nu) ' ESC - n
                            uOn = nu
                        End If
                        If nw <> wOn Then
                            IoAppendByte(outLen, 27) : IoAppendByte(outLen, 87) : IoAppendByte(outLen, nw) ' ESC W n
                            wOn = nw
                        End If
                    End If

                    If ch >= 32 And ch <= 126 Then IoAppendByte(outLen, ch)
                Next

                IoAppendByte(outLen, 13) : IoAppendByte(outLen, 10)
                If LineSpacing = 2 Then
                    IoAppendByte(outLen, 13) : IoAppendByte(outLen, 10)
                End If
            Next

            If PrintDraft = 0 Then
                If bOn <> 0 Then IoAppendByte(outLen, 27) : IoAppendByte(outLen, 70)
                If iOn <> 0 Then IoAppendByte(outLen, 27) : IoAppendByte(outLen, 53)
                If uOn <> 0 Then IoAppendByte(outLen, 27) : IoAppendByte(outLen, 45) : IoAppendByte(outLen, 0)
                If wOn <> 0 Then IoAppendByte(outLen, 27) : IoAppendByte(outLen, 87) : IoAppendByte(outLen, 0)
            End If

            If ShowPageNums <> 0 Then
                Dim pFooter(0 To 31) As UByte
                StrCopyZ(@pFooter(0), @"- Page ", 32)
                StrAppendInt(@pFooter(0), pg + 1, 32)
                StrAppendZ(@pFooter(0), @" -", 32)
                IoAppendByte(outLen, 13) : IoAppendByte(outLen, 10)
                If PrintDraft = 0 Then IoAppendByte(outLen, 27) : IoAppendByte(outLen, 97) : IoAppendByte(outLen, 1)
                IoAppendStr(outLen, Cast(ZString Ptr, @pFooter(0)))
                IoAppendByte(outLen, 13) : IoAppendByte(outLen, 10)
            End If

            ' FF (0x0C) Form Feed
            IoAppendByte(outLen, 12)
        Next
    Next

    Return Print_FlushToLpt1(@IoBuf(0), outLen)
End Function

' ============================================================================
' File Picker Helper
' ============================================================================
Sub RefreshFilePicker()
    PickCount = 0
    PickSel = 0
    Dim idx As UInteger = 0
    While PickCount < MAX_PICK_FILES
        If SysListRoom(ModalRoomId, idx, @PickFiles(PickCount)) <= 0 Then Exit While
        PickCount += 1
        idx += 1
    Wend
End Sub

Sub OpenFileModal()
    ModalRoomId = 2 ' SHELF:
    RefreshFilePicker()
    ActiveModal = MODAL_OPEN
    ActiveMenu = MENU_NONE
    NeedsRedraw = 1
End Sub

Sub OpenSaveModal()
    ' Seed filename without room prefix
    Dim colonPos As Integer = -1
    For i As Integer = 0 To StrLenZ(@DocPath(0)) - 1
        If DocPath(i) = 58 Then colonPos = i : Exit For
    Next
    If colonPos >= 0 Then
        StrCopyZ(@SaveNameBuf(0), Cast(ZString Ptr, @DocPath(colonPos + 1)), 48)
    Else
        StrCopyZ(@SaveNameBuf(0), @"DOC1.DVP", 48)
    End If
    SaveNameLen = StrLenZ(@SaveNameBuf(0))
    If StrEndsWithI(@SaveNameBuf(0), @".RTF") <> 0 Then
        SaveFmt = 1
    ElseIf StrEndsWithI(@SaveNameBuf(0), @".TXT") <> 0 Then
        SaveFmt = 2
    Else
        SaveFmt = 0
    End If
    ModalRoomId = 2 ' SHELF:
    ActiveModal = MODAL_SAVE
    ActiveMenu = MENU_NONE
    NeedsRedraw = 1
End Sub

Sub OpenHeaderModal()
    StrCopyZ(@HeaderEditBuf(0), Cast(ZString Ptr, @DocHeaderText(0)), 32)
    HeaderEditLen = StrLenZ(@HeaderEditBuf(0))
    ActiveModal = MODAL_HEADER
    ActiveMenu = MENU_NONE
    NeedsRedraw = 1
End Sub

' ============================================================================
' Rendering: Canvas, Ruler, Top Tool Strip, Side Dock, Bottom Bar & Modals
' ============================================================================
Sub GetCanvasRect(ByRef cx As Integer, ByRef cy As Integer, ByRef cw As Integer, ByRef ch As Integer)
    cy = BAR_TOP_H
    ch = ScrH - BAR_TOP_H - BAR_BOT_H
    If DockVisible = 0 Then
        cx = 0
        cw = ScrW
    ElseIf DockOnLeft <> 0 Then
        cx = DOCK_W
        cw = ScrW - DOCK_W
    Else
        cx = 0
        cw = ScrW - DOCK_W
    End If
End Sub

Sub DrawToolBtn(ByVal x As Integer, ByVal y As Integer, ByVal w As Integer, ByVal label As ZString Ptr, ByVal active As Integer)
    Dim bg As UByte = COL_PANEL
    Dim fg As UByte = COL_WHITE
    If active <> 0 Then
        bg = COL_HILITE
        fg = COL_WHITE
    End If
    FillRect(x, y, w, 18, bg)
    DrawRect(x, y, w, 18, COL_BORDER)
    DrawUiText(x + 5, y + 6, label, fg)
End Sub

Sub RenderTopBar()
    FillRect(0, 0, ScrW, BAR_TOP_H, COL_BAR)
    FillRect(0, BAR_TOP_H - 1, ScrW, 1, COL_BORDER)

    Dim fId As UByte = CurAttr And ATTR_FONT_MASK
    DrawToolBtn(4,   3, 42, @"SANS",  IIf(fId = FONT_SANS, 1, 0))
    DrawToolBtn(49,  3, 46, @"SERIF", IIf(fId = FONT_SERIF, 1, 0))
    DrawToolBtn(98,  3, 42, @"MONO",  IIf(fId = FONT_MONO, 1, 0))

    DrawToolBtn(148, 3, 22, @"B",     IIf((CurAttr And ATTR_BOLD) <> 0, 1, 0))
    DrawToolBtn(173, 3, 22, @"I",     IIf((CurAttr And ATTR_ITALIC) <> 0, 1, 0))
    DrawToolBtn(198, 3, 22, @"U",     IIf((CurAttr And ATTR_UNDER) <> 0, 1, 0))
    DrawToolBtn(223, 3, 28, @"H1",    IIf((CurAttr And ATTR_HEADING) <> 0, 1, 0))

    Dim al As UByte = (CurAttr And ATTR_ALIGN_MASK) Shr ATTR_ALIGN_SHIFT
    DrawToolBtn(259, 3, 22, @"L",     IIf(al = ALIGN_LEFT, 1, 0))
    DrawToolBtn(284, 3, 22, @"C",     IIf(al = ALIGN_CENTER, 1, 0))
    DrawToolBtn(309, 3, 22, @"R",     IIf(al = ALIGN_RIGHT, 1, 0))
    DrawToolBtn(334, 3, 22, @"J",     IIf(al = ALIGN_JUSTIFY, 1, 0))
    DrawToolBtn(360, 3, 32, @"BUL",   IsParaBulleted(CursorPos))

    DrawToolBtn(398, 3, 64, @"PREVIEW", IIf(PreviewMode <> 0, 1, 0))
    DrawToolBtn(466, 3, 46, @"DOCK",    IIf(DockVisible <> 0, 1, 0))
    DrawToolBtn(516, 3, 46, @"UNDO",    0)
    DrawToolBtn(566, 3, 52, @"PRINT",   0)

    DrawUiText(ScrW - 96, 9, IIf(ScrW >= 1024, @"DVP 1024x768", @"DVP  800x600"), COL_CYAN)
End Sub

Sub RenderSideDock()
    If DockVisible = 0 Then Exit Sub
    Dim dx As Integer = IIf(DockOnLeft <> 0, 0, ScrW - DOCK_W)
    Dim dy As Integer = BAR_TOP_H
    Dim dh As Integer = ScrH - BAR_TOP_H - BAR_BOT_H

    FillRect(dx, dy, DOCK_W, dh, COL_PANEL)
    If DockOnLeft <> 0 Then
        FillRect(dx + DOCK_W - 1, dy, 1, dh, COL_BORDER)
    Else
        FillRect(dx, dy, 1, dh, COL_BORDER)
    End If

    DrawUiText(dx + 10, dy + 10, @"PAGE LAYOUT", COL_CYAN)
    FillRect(dx + 8, dy + 22, DOCK_W - 16, 1, COL_BORDER)

    DrawUiText(dx + 10, dy + 32, @"Paper:", COL_MUTED)
    DrawToolBtn(dx + 10, dy + 44, 116, IIf(PaperSize = 0, @"Letter 8.5x11", @"A4 210x297"), 0)

    DrawUiText(dx + 10, dy + 72, @"Margins:", COL_MUTED)
    Dim mLbl As ZString Ptr = @"Normal"
    If MarginPreset = 0 Then mLbl = @"Narrow"
    If MarginPreset = 2 Then mLbl = @"Wide"
    DrawToolBtn(dx + 10, dy + 84, 116, mLbl, 0)

    DrawUiText(dx + 10, dy + 112, @"Line Space:", COL_MUTED)
    Dim sLbl As ZString Ptr = @"1.0x Single"
    If LineSpacing = 1 Then sLbl = @"1.5x Space"
    If LineSpacing = 2 Then sLbl = @"2.0x Double"
    DrawToolBtn(dx + 10, dy + 124, 116, sLbl, 0)

    DrawUiText(dx + 10, dy + 152, @"Page Numbers:", COL_MUTED)
    DrawToolBtn(dx + 10, dy + 164, 116, IIf(ShowPageNums <> 0, @"Footer: ON", @"Footer: OFF"), IIf(ShowPageNums <> 0, 1, 0))

    DrawUiText(dx + 10, dy + 192, @"Page Header:", COL_MUTED)
    Dim hBtnLbl(0 To 15) As UByte
    If DocHeaderText(0) = 0 Then
        StrCopyZ(@hBtnLbl(0), @"(None - Edit)", 16)
    Else
        StrCopyZ(@hBtnLbl(0), Cast(ZString Ptr, @DocHeaderText(0)), 15)
    End If
    DrawToolBtn(dx + 10, dy + 204, 116, Cast(ZString Ptr, @hBtnLbl(0)), IIf(DocHeaderText(0) <> 0, 1, 0))

    DrawUiText(dx + 10, dy + 236, @"Dock Side:", COL_MUTED)
    DrawToolBtn(dx + 10, dy + 248, 116, IIf(DockOnLeft <> 0, @"Side: LEFT", @"Side: RIGHT"), 0)

    FillRect(dx + 8, dy + 280, DOCK_W - 16, 1, COL_BORDER)
    DrawUiText(dx + 10, dy + 290, @"DOCUMENT", COL_CYAN)

    Dim statBuf(0 To 31) As UByte
    StrCopyZ(@statBuf(0), @"Pages: ", 32) : StrAppendInt(@statBuf(0), TotalPages, 32)
    DrawUiText(dx + 10, dy + 306, Cast(ZString Ptr, @statBuf(0)), COL_WHITE)

    StrCopyZ(@statBuf(0), @"Words: ", 32) : StrAppendInt(@statBuf(0), WordCount, 32)
    DrawUiText(dx + 10, dy + 320, Cast(ZString Ptr, @statBuf(0)), COL_WHITE)

    StrCopyZ(@statBuf(0), @"Chars: ", 32) : StrAppendInt(@statBuf(0), DocLen, 32)
    DrawUiText(dx + 10, dy + 334, Cast(ZString Ptr, @statBuf(0)), COL_WHITE)

    FillRect(dx + 8, dy + 354, DOCK_W - 16, 1, COL_BORDER)
    DrawUiText(dx + 10, dy + 364, @"PRINTER HOOK", COL_CYAN)
    DrawUiText(dx + 10, dy + 378, @"Port: LPT1:", COL_MUTED)
    DrawUiText(dx + 10, dy + 390, @"Mode: ESC/P", COL_MUTED)
    DrawUiText(dx + 10, dy + 402, @"Spool: GARAGE:", COL_OK)

    DrawUiText(dx + 10, dy + 434, @"Esc: Menus", COL_MUTED)
    DrawUiText(dx + 10, dy + 448, @"Ctrl+S: Save", COL_MUTED)
    DrawUiText(dx + 10, dy + 462, @"Ctrl+Q: Quit", COL_MUTED)
End Sub

Sub RenderCanvas()
    Dim cx As Integer, cy As Integer, cw As Integer, ch As Integer
    GetCanvasRect(cx, cy, cw, ch)
    FillRect(cx, cy, cw, ch, COL_DESK)

    Dim pageW As Integer = GetPageW()
    Dim pageH As Integer = GetPageH()
    Dim mPx As Integer = GetMarginPx()

    If PreviewMode <> 0 Then
        ' Full-Page Preview Mode (fits entire 8.5x11 or A4 sheet inside canvas)
        Dim scaleH As Integer = ch - 36
        Dim scaleW As Integer = (pageW * scaleH) \ pageH
        Dim px0 As Integer = cx + ((cw - scaleW) \ 2)
        Dim py0 As Integer = cy + 20

        FillRect(px0 + 4, py0 + 4, scaleW, scaleH, COL_PAPER_SHD)
        FillRect(px0, py0, scaleW, scaleH, COL_PAPER)
        DrawRect(px0, py0, scaleW, scaleH, COL_BORDER)

        ' Margin guides
        Dim smX As Integer = (mPx * scaleW) \ pageW
        Dim smY As Integer = (mPx * scaleH) \ pageH
        DrawRect(px0 + smX, py0 + smY, scaleW - (smX * 2), scaleH - (smY * 2), COL_RULE)

        ' Miniature header & page number footer in Page Preview
        Dim prevMaxW As Integer = scaleW - (smX * 2)
        Dim phY As Integer = py0 + ((16 * scaleH) \ pageH)
        Dim hp As UByte Ptr = @DocHeaderText(0)
        Dim hx As Integer = px0 + smX
        Dim hi As Integer = 0
        While hp[hi] <> 0 And hx + 4 < px0 + scaleW - smX
            If hp[hi] >= 33 And hp[hi] <= 126 Then
                Dim gb As Integer = (CInt(hp[hi]) - 32) * 7
                For ry As Integer = 0 To 4
                    Dim sr As Integer = (ry * 6) \ 4
                    Dim rb As UByte = Font5x7(gb + sr)
                    If (rb And &h10) <> 0 Then PutPx(hx + 0, phY + ry, COL_MUTED)
                    If (rb And &h08) <> 0 Then PutPx(hx + 1, phY + ry, COL_MUTED)
                    If (rb And &h06) <> 0 Then PutPx(hx + 2, phY + ry, COL_MUTED)
                    If (rb And &h01) <> 0 Then PutPx(hx + 3, phY + ry, COL_MUTED)
                Next
            End If
            hx += 4 : hi += 1
        Wend
        If DocHeaderText(0) <> 0 Then FillRect(px0 + smX, phY + 7, prevMaxW, 1, COL_RULE)

        If ShowPageNums <> 0 Then
            Dim pfY As Integer = py0 + scaleH - ((22 * scaleH) \ pageH)
            Dim pNum(0 To 15) As UByte
            StrCopyZ(@pNum(0), @"Page ", 16) : StrAppendInt(@pNum(0), PreviewPage + 1, 16)
            Dim fx As Integer = px0 + (scaleW \ 2) - ((StrLenZ(@pNum(0)) * 4) \ 2)
            For fi As Integer = 0 To StrLenZ(@pNum(0)) - 1
                Dim fc As UByte = pNum(fi)
                If fc >= 33 And fc <= 126 Then
                    Dim gb As Integer = (CInt(fc) - 32) * 7
                    For ry As Integer = 0 To 4
                        Dim sr As Integer = (ry * 6) \ 4
                        Dim rb As UByte = Font5x7(gb + sr)
                        If (rb And &h10) <> 0 Then PutPx(fx + 0, pfY + ry, COL_MUTED)
                        If (rb And &h08) <> 0 Then PutPx(fx + 1, pfY + ry, COL_MUTED)
                        If (rb And &h06) <> 0 Then PutPx(fx + 2, pfY + ry, COL_MUTED)
                        If (rb And &h01) <> 0 Then PutPx(fx + 3, pfY + ry, COL_MUTED)
                    Next
                End If
                fx += 4
            Next
        End If

        ' Readable miniature text rendering (4x5 body, 5x7 headings)
        For lIdx As Integer = 0 To LineCount - 1
            If CInt(Lines(lIdx).PageNum) <> PreviewPage Then Continue For
            Dim ly As Integer = py0 + ((CInt(Lines(lIdx).LineY) * scaleH) \ pageH)
            Dim lineW As Integer = 0
            For k As Integer = 0 To Lines(lIdx).CharLen - 1
                Dim idx As Integer = Lines(lIdx).StartIdx + k
                Dim cw As Integer = (GlyphAdvance(DocText(idx), DocAttr(idx)) * scaleW) \ pageW
                If cw < 3 Then cw = 3
                lineW += cw
            Next
            Dim lx As Integer = px0 + smX
            If Lines(lIdx).Align = ALIGN_CENTER Then
                lx = px0 + smX + ((prevMaxW - lineW) \ 2)
            ElseIf Lines(lIdx).Align = ALIGN_RIGHT Then
                lx = px0 + scaleW - smX - lineW
            End If

            For k As Integer = 0 To Lines(lIdx).CharLen - 1
                Dim idx As Integer = Lines(lIdx).StartIdx + k
                Dim ch As UByte = DocText(idx)
                Dim at As UByte = DocAttr(idx)
                Dim adv As Integer = (GlyphAdvance(ch, at) * scaleW) \ pageW
                If adv < 3 Then adv = 3
                If lx + adv > px0 + scaleW - smX + 2 Then Exit For

                If ch >= 33 And ch <= 126 Then
                    If (at And ATTR_HEADING) <> 0 Then
                        ' H1 at 65% preview scale renders cleanly as 1x Font5x7
                        DrawStyledChar(lx, ly, ch, at And (Not ATTR_HEADING), COL_INK, py0 + smY, py0 + scaleH - smY)
                    Else
                        Dim gb As Integer = (CInt(ch) - 32) * 7
                        For ry As Integer = 0 To 4
                            Dim sr As Integer = (ry * 6) \ 4
                            Dim rb As UByte = Font5x7(gb + sr)
                            Dim sl As Integer = IIf((at And ATTR_ITALIC) <> 0 And ry < 2, 1, 0)
                            If (rb And &h10) <> 0 Then PutPx(lx + sl + 0, ly + ry, COL_INK)
                            If (rb And &h08) <> 0 Then PutPx(lx + sl + 1, ly + ry, COL_INK)
                            If (rb And &h06) <> 0 Then PutPx(lx + sl + 2, ly + ry, COL_INK)
                            If (rb And &h01) <> 0 Then PutPx(lx + sl + 3, ly + ry, COL_INK)
                        Next
                        If (at And ATTR_UNDER) <> 0 Then
                            FillRect(lx, ly + 6, adv - 1, 1, COL_INK)
                        End If
                    End If
                End If
                lx += adv
            Next
        Next

        Dim pLbl(0 To 47) As UByte
        StrCopyZ(@pLbl(0), @"PAGE PREVIEW  Pg ", 48)
        StrAppendInt(@pLbl(0), PreviewPage + 1, 48)
        StrAppendZ(@pLbl(0), @"/", 48)
        StrAppendInt(@pLbl(0), TotalPages, 48)
        StrAppendZ(@pLbl(0), @"  (PgUp/PgDn, Esc exit)", 48)
        DrawUiText(cx + 12, cy + 6, Cast(ZString Ptr, @pLbl(0)), COL_CYAN)
        Exit Sub
    End If

    ' Edit Mode: Top Horizontal Margin Ruler
    FillRect(cx, cy, cw, RULER_H, COL_PANEL)
    FillRect(cx, cy + RULER_H - 1, cw, 1, COL_BORDER)
    Dim sheetX As Integer = cx + ((cw - pageW) \ 2)
    If sheetX < cx + 8 Then sheetX = cx + 8
    FillRect(sheetX, cy + 2, pageW, RULER_H - 4, COL_DESK)
    FillRect(sheetX + mPx, cy + 2, pageW - (mPx * 2), RULER_H - 4, COL_BORDER)
    For rx As Integer = 0 To pageW Step 16
        Dim tickH As Integer = IIf((rx Mod 64) = 0, 8, 4)
        FillRect(sheetX + rx, cy + RULER_H - 2 - tickH, 1, tickH, COL_CYAN)
    Next

    Dim clipTop As Integer = cy + RULER_H
    Dim clipBot As Integer = cy + ch
    Dim pageGap As Integer = 18

    ' Draw visible paper sheets
    For pg As Integer = 0 To TotalPages - 1
        Dim py0 As Integer = clipTop + 10 + (pg * (pageH + pageGap)) - ScrollY
        If py0 + pageH < clipTop Or py0 >= clipBot Then Continue For

        Dim drawY0 As Integer = IIf(py0 < clipTop, clipTop, py0)
        Dim drawY1 As Integer = IIf(py0 + pageH > clipBot, clipBot, py0 + pageH)
        If drawY1 > drawY0 Then
            FillRect(sheetX + 4, drawY0 + 3, pageW, drawY1 - drawY0, COL_PAPER_SHD)
            FillRect(sheetX, drawY0, pageW, drawY1 - drawY0, COL_PAPER)
            DrawRect(sheetX, drawY0, pageW, drawY1 - drawY0, COL_RULE)
        End If

        ' Running Header (only shown when non-empty) & Page Number Footer
        If DocHeaderText(0) <> 0 Then
            Dim hdrY As Integer = py0 + 16
            If hdrY >= clipTop And hdrY + 8 < clipBot Then
                DrawUiText(sheetX + mPx, hdrY, Cast(ZString Ptr, @DocHeaderText(0)), COL_MUTED)
                FillRect(sheetX + mPx, hdrY + 10, pageW - (mPx * 2), 1, COL_RULE)
            End If
        End If
        If ShowPageNums <> 0 Then
            Dim ftrY As Integer = py0 + pageH - 22
            If ftrY >= clipTop And ftrY + 8 < clipBot Then
                Dim pgStr(0 To 15) As UByte
                StrCopyZ(@pgStr(0), @"Page ", 16) : StrAppendInt(@pgStr(0), pg + 1, 16)
                DrawUiText(sheetX + (pageW \ 2) - 24, ftrY, Cast(ZString Ptr, @pgStr(0)), COL_MUTED)
            End If
        End If
    Next

    ' Draw laid-out text lines + blinking caret
    Dim maxTextW As Integer = pageW - (mPx * 2)
    Dim curLn As Integer = FindCursorLine()

    For lIdx As Integer = 0 To LineCount - 1
        Dim py0 As Integer = clipTop + 10 + (CInt(Lines(lIdx).PageNum) * (pageH + pageGap)) - ScrollY
        Dim ly As Integer = py0 + CInt(Lines(lIdx).LineY)
        If ly + CInt(Lines(lIdx).LineH) < clipTop Or ly >= clipBot Then Continue For

        ' Compute total line width & space count for alignment/justification
        Dim lineW As Integer = 0
        Dim spCount As Integer = 0
        For k As Integer = 0 To Lines(lIdx).CharLen - 1
            Dim idx As Integer = Lines(lIdx).StartIdx + k
            lineW += GlyphAdvance(DocText(idx), DocAttr(idx))
            If DocText(idx) = 32 Then spCount += 1
        Next

        Dim drawX As Integer = sheetX + mPx
        Dim extraSp As Integer = 0
        If Lines(lIdx).Align = ALIGN_CENTER Then
            drawX = sheetX + mPx + ((maxTextW - lineW) \ 2)
        ElseIf Lines(lIdx).Align = ALIGN_RIGHT Then
            drawX = sheetX + mPx + (maxTextW - lineW)
        ElseIf Lines(lIdx).Align = ALIGN_JUSTIFY And Lines(lIdx).IsParaEnd = 0 And spCount > 0 And lineW < maxTextW Then
            extraSp = (maxTextW - lineW) \ spCount
        End If

        Dim caretX As Integer = drawX
        For k As Integer = 0 To Lines(lIdx).CharLen - 1
            Dim idx As Integer = Lines(lIdx).StartIdx + k
            If lIdx = curLn And CursorPos = idx Then caretX = drawX
            Dim adv As Integer = 0
            If k = 0 And DocText(idx) = 42 And idx + 1 < DocLen And DocText(idx + 1) = 32 And (idx = 0 Or DocText(idx - 1) = 10) Then
                adv = GlyphAdvance(42, DocAttr(idx))
                If ly + 2 >= clipTop And ly + 5 < clipBot Then
                    FillRect(drawX + 1, ly + 2, 3, 3, COL_INK)
                End If
            Else
                adv = DrawStyledChar(drawX, ly, DocText(idx), DocAttr(idx), COL_INK, clipTop, clipBot)
            End If
            drawX += adv
            If DocText(idx) = 32 And extraSp > 0 Then drawX += extraSp
        Next
        If lIdx = curLn And CursorPos = Lines(lIdx).StartIdx + Lines(lIdx).CharLen Then
            caretX = drawX
        End If

        If lIdx = curLn And CaretVis <> 0 And ActiveModal = MODAL_NONE And ActiveMenu = MENU_NONE Then
            Dim chH As Integer = CInt(Lines(lIdx).LineH) - 1
            If ly >= clipTop And ly + chH <= clipBot Then
                FillRect(caretX, ly, 2, chH, COL_HILITE)
            End If
        End If
    Next
End Sub

Sub RenderBottomBar()
    Dim by As Integer = ScrH - BAR_BOT_H
    FillRect(0, by, ScrW, BAR_BOT_H, COL_BAR)
    FillRect(0, by, ScrW, 1, COL_BORDER)

    ' Bottom-left menu triggers (pop upward)
    DrawToolBtn(4,   by + 3, 44, @"FILE",   IIf(ActiveMenu = MENU_FILE, 1, 0))
    DrawToolBtn(51,  by + 3, 44, @"EDIT",   IIf(ActiveMenu = MENU_EDIT, 1, 0))
    DrawToolBtn(98,  by + 3, 56, @"FORMAT", IIf(ActiveMenu = MENU_FORMAT, 1, 0))
    DrawToolBtn(157, by + 3, 56, @"LAYOUT", IIf(ActiveMenu = MENU_LAYOUT, 1, 0))
    DrawToolBtn(216, by + 3, 44, @"VIEW",   IIf(ActiveMenu = MENU_VIEW, 1, 0))
    DrawToolBtn(263, by + 3, 50, @"PRINT",  IIf(ActiveMenu = MENU_PRINT, 1, 0))

    ' Bottom-right contextual status
    If SysGetTicks() < StatusUntil And StatusMsg(0) <> 0 Then
        DrawUiText(324, by + 8, Cast(ZString Ptr, @StatusMsg(0)), COL_CYAN)
    Else
        Dim curLn As Integer = FindCursorLine()
        Dim st(0 To 63) As UByte
        StrCopyZ(@st(0), @"Pg ", 64)
        StrAppendInt(@st(0), CInt(Lines(curLn).PageNum) + 1, 64)
        StrAppendZ(@st(0), @"/", 64)
        StrAppendInt(@st(0), TotalPages, 64)
        StrAppendZ(@st(0), @" | ", 64)
        If DocDirty <> 0 Then StrAppendZ(@st(0), @"*", 64)
        StrAppendZ(@st(0), Cast(ZString Ptr, @DocPath(0)), 64)
        DrawUiText(324, by + 8, Cast(ZString Ptr, @st(0)), COL_MUTED)
    End If
End Sub

Function MenuItemCount(ByVal m As UByte) As Integer
    If m = MENU_FILE   Then Return 5
    If m = MENU_EDIT   Then Return 3
    If m = MENU_FORMAT Then Return 8
    If m = MENU_LAYOUT Then Return 5
    If m = MENU_VIEW   Then Return 5
    If m = MENU_PRINT  Then Return 2
    Return 0
End Function

Function MenuAnchorX(ByVal m As UByte) As Integer
    If m = MENU_FILE   Then Return 4
    If m = MENU_EDIT   Then Return 51
    If m = MENU_FORMAT Then Return 98
    If m = MENU_LAYOUT Then Return 157
    If m = MENU_VIEW   Then Return 216
    If m = MENU_PRINT  Then Return 263
    Return 4
End Function

Function MenuItemLabel(ByVal m As UByte, ByVal idx As Integer) As ZString Ptr
    If m = MENU_FILE Then
        If idx = 0 Then Return @"New Document"
        If idx = 1 Then Return @"Open (.DVP/.RTF/.TXT)"
        If idx = 2 Then Return @"Save          Ctrl+S"
        If idx = 3 Then Return @"Save As / Export..."
        If idx = 4 Then Return @"Quit          Ctrl+Q"
    ElseIf m = MENU_EDIT Then
        If idx = 0 Then Return @"Undo Last Edit"
        If idx = 1 Then Return @"Insert Page Break"
        If idx = 2 Then Return @"Clear Formatting"
    ElseIf m = MENU_FORMAT Then
        If idx = 0 Then Return @"Font: Sans"
        If idx = 1 Then Return @"Font: Serif"
        If idx = 2 Then Return @"Font: Mono"
        If idx = 3 Then Return @"Toggle Bold"
        If idx = 4 Then Return @"Toggle Italic"
        If idx = 5 Then Return @"Toggle Underline"
        If idx = 6 Then Return @"Toggle H1 Heading"
        If idx = 7 Then Return @"Toggle Bullet List"
    ElseIf m = MENU_LAYOUT Then
        If idx = 0 Then Return @"Cycle Paper (Ltr/A4)"
        If idx = 1 Then Return @"Cycle Margins"
        If idx = 2 Then Return @"Cycle Line Spacing"
        If idx = 3 Then Return @"Toggle Page Numbers"
        If idx = 4 Then Return @"Edit Page Header..."
    ElseIf m = MENU_VIEW Then
        If idx = 0 Then Return @"Toggle Page Preview"
        If idx = 1 Then Return @"Toggle Side Dock"
        If idx = 2 Then Return @"Dock: Left / Right"
        If idx = 3 Then Return @"Res: 1024 / 800"
        If idx = 4 Then Return @"Keyboard Help"
    ElseIf m = MENU_PRINT Then
        If idx = 0 Then Return @"Print to LPT1:..."
        If idx = 1 Then Return @"Quick Spool ESC/P"
    End If
    Return @""
End Function

Sub RenderUpwardMenu()
    If ActiveMenu = MENU_NONE Then Exit Sub
    Dim cnt As Integer = MenuItemCount(ActiveMenu)
    Dim mw As Integer = 172
    Dim itemH As Integer = 20
    Dim mh As Integer = (cnt * itemH) + 8
    Dim mx As Integer = MenuAnchorX(ActiveMenu)
    Dim my As Integer = ScrH - BAR_BOT_H - mh - 2

    FillRect(mx + 3, my + 3, mw, mh, COL_PAPER_SHD)
    FillRect(mx, my, mw, mh, COL_PANEL)
    DrawRect(mx, my, mw, mh, COL_CYAN)

    For i As Integer = 0 To cnt - 1
        Dim iy As Integer = my + 4 + (i * itemH)
        If i = MenuSel Then
            FillRect(mx + 3, iy, mw - 6, itemH, COL_HILITE)
        End If
        DrawUiText(mx + 10, iy + 6, MenuItemLabel(ActiveMenu, i), COL_WHITE)
    Next
End Sub

Sub RenderModal()
    If ActiveModal = MODAL_NONE Then Exit Sub
    Dim mw As Integer = 360
    Dim mh As Integer = 250
    If ActiveModal = MODAL_CONFIRM Then mw = 320 : mh = 120
    If ActiveModal = MODAL_PRINT   Then mw = 340 : mh = 190
    If ActiveModal = MODAL_SAVE    Then mw = 340 : mh = 175
    If ActiveModal = MODAL_HEADER  Then mw = 340 : mh = 136
    Dim mx As Integer = (ScrW - mw) \ 2
    Dim my As Integer = (ScrH - BAR_BOT_H - mh) \ 2

    FillRect(mx + 5, my + 5, mw, mh, COL_PAPER_SHD)
    FillRect(mx, my, mw, mh, COL_PANEL)
    DrawRect(mx, my, mw, mh, COL_CYAN)
    FillRect(mx + 1, my + 1, mw - 2, 22, COL_BAR)

    If ActiveModal = MODAL_OPEN Then
        DrawUiText(mx + 10, my + 8, @"OPEN / IMPORT (.DVP, .RTF, .TXT)", COL_CYAN)
        ' Room selector tabs
        DrawToolBtn(mx + 10,  my + 28, 60, @"SHELF",  IIf(ModalRoomId = 2, 1, 0))
        DrawToolBtn(mx + 74,  my + 28, 66, @"DRAWER", IIf(ModalRoomId = 3, 1, 0))
        DrawToolBtn(mx + 144, my + 28, 60, @"ENTRY",  IIf(ModalRoomId = 6, 1, 0))
        DrawToolBtn(mx + 208, my + 28, 66, @"GARAGE", IIf(ModalRoomId = 7, 1, 0))

        FillRect(mx + 10, my + 52, mw - 20, 156, COL_DESK)
        DrawRect(mx + 10, my + 52, mw - 20, 156, COL_BORDER)
        Dim showMax As Integer = 8
        If PickCount = 0 Then
            DrawUiText(mx + 20, my + 66, @"(No files in this Room)", COL_MUTED)
        Else
            Dim startI As Integer = 0
            If PickSel >= showMax Then startI = PickSel - showMax + 1
            For i As Integer = 0 To showMax - 1
                Dim fi As Integer = startI + i
                If fi >= PickCount Then Exit For
                Dim ry As Integer = my + 56 + (i * 18)
                If fi = PickSel Then FillRect(mx + 12, ry, mw - 24, 17, COL_HILITE)
                DrawUiText(mx + 18, ry + 5, Cast(ZString Ptr, @PickFiles(fi).NameBuf(0)), COL_WHITE)
            Next
        End If
        DrawToolBtn(mx + 10, my + mh - 28, 80, @"OPEN", 1)
        DrawToolBtn(mx + 98, my + mh - 28, 80, @"CANCEL", 0)
        DrawUiText(mx + 190, my + mh - 22, @"Up/Dn Enter Esc", COL_MUTED)

    ElseIf ActiveModal = MODAL_SAVE Then
        DrawUiText(mx + 10, my + 8, @"SAVE AS / EXPORT", COL_CYAN)
        DrawUiText(mx + 12, my + 34, @"Room: SHELF:  Filename:", COL_MUTED)
        FillRect(mx + 12, my + 48, mw - 24, 22, COL_DESK)
        DrawRect(mx + 12, my + 48, mw - 24, 22, COL_CYAN)
        DrawUiText(mx + 18, my + 55, Cast(ZString Ptr, @SaveNameBuf(0)), COL_WHITE)

        DrawUiText(mx + 12, my + 80, @"Format (click or Tab to cycle):", COL_MUTED)
        DrawToolBtn(mx + 12,  my + 94, 96, @".DVP Native", IIf(SaveFmt = 0, 1, 0))
        DrawToolBtn(mx + 114, my + 94, 112, @".RTF Word/GDoc", IIf(SaveFmt = 1, 1, 0))
        DrawToolBtn(mx + 232, my + 94, 96, @".TXT Plain", IIf(SaveFmt = 2, 1, 0))

        DrawToolBtn(mx + 12,  my + mh - 30, 88, @"SAVE", 1)
        DrawToolBtn(mx + 108, my + mh - 30, 88, @"CANCEL", 0)

    ElseIf ActiveModal = MODAL_PRINT Then
        DrawUiText(mx + 10, my + 8, @"PRINT TO LPT1: (EPSON ESC/P)", COL_CYAN)
        DrawUiText(mx + 14, my + 34, @"Range:", COL_MUTED)
        DrawToolBtn(mx + 80,  my + 29, 100, @"All Pages",    IIf(PrintScope = 0, 1, 0))
        DrawToolBtn(mx + 186, my + 29, 118, @"Current Page", IIf(PrintScope = 1, 1, 0))

        DrawUiText(mx + 14, my + 62, @"Output:", COL_MUTED)
        DrawToolBtn(mx + 80,  my + 57, 118, @"ESC/P Format", IIf(PrintDraft = 0, 1, 0))
        DrawToolBtn(mx + 204, my + 57, 100, @"Draft Plain",  IIf(PrintDraft = 1, 1, 0))

        Dim cStr(0 To 23) As UByte
        StrCopyZ(@cStr(0), @"Copies: ", 24) : StrAppendInt(@cStr(0), CInt(PrintCopies), 24)
        DrawUiText(mx + 14, my + 90, Cast(ZString Ptr, @cStr(0)), COL_WHITE)
        DrawToolBtn(mx + 110, my + 85, 28, @"-", 0)
        DrawToolBtn(mx + 144, my + 85, 28, @"+", 0)

        DrawUiText(mx + 14, my + 118, @"Hook: Spools to GARAGE:LPT1.PRN", COL_OK)
        DrawUiText(mx + 14, my + 132, @"Ready for future LPT1: syscall.", COL_MUTED)

        DrawToolBtn(mx + 14,  my + mh - 30, 100, @"PRINT", 1)
        DrawToolBtn(mx + 122, my + mh - 30, 88,  @"CANCEL", 0)

    ElseIf ActiveModal = MODAL_CONFIRM Then
        DrawUiText(mx + 10, my + 8, @"UNSAVED CHANGES", COL_WARN)
        DrawUiText(mx + 14, my + 40, @"Discard unsaved edits to document?", COL_WHITE)
        DrawToolBtn(mx + 14,  my + mh - 32, 92, @"[Y] Discard", 1)
        DrawToolBtn(mx + 114, my + mh - 32, 92, @"[N] Cancel",  0)

    ElseIf ActiveModal = MODAL_HELP Then
        DrawUiText(mx + 10, my + 8, @"DAVENPORT KEYBOARD SHORTCUTS", COL_CYAN)
        DrawUiText(mx + 14, my + 34, @"Esc          Open/Close bottom menus", COL_WHITE)
        DrawUiText(mx + 14, my + 50, @"Arrows/Home  Move cursor in document", COL_WHITE)
        DrawUiText(mx + 14, my + 66, @"PgUp / PgDn  Scroll or flip preview", COL_WHITE)
        DrawUiText(mx + 14, my + 82, @"Ctrl+S       Quick save document", COL_WHITE)
        DrawUiText(mx + 14, my + 98, @"Ctrl+Q       Quit DAVENPORT", COL_WHITE)
        DrawUiText(mx + 14, my + 118, @"Formats: .DVP (native), .RTF (Word/", COL_CYAN)
        DrawUiText(mx + 14, my + 132, @"Google Docs), and .TXT plain text.", COL_CYAN)
        DrawUiText(mx + 14, my + 152, @"Print: Generates Epson ESC/P stream", COL_OK)
        DrawUiText(mx + 14, my + 166, @"to GARAGE:LPT1.PRN for LPT1: hook.", COL_OK)
        DrawToolBtn(mx + 14, my + mh - 30, 88, @"CLOSE", 1)

    ElseIf ActiveModal = MODAL_HEADER Then
        DrawUiText(mx + 10, my + 8, @"EDIT PAGE HEADER", COL_CYAN)
        DrawUiText(mx + 12, my + 34, @"Header text (leave blank for none):", COL_MUTED)
        FillRect(mx + 12, my + 48, mw - 24, 22, COL_DESK)
        DrawRect(mx + 12, my + 48, mw - 24, 22, COL_CYAN)
        DrawUiText(mx + 18, my + 55, Cast(ZString Ptr, @HeaderEditBuf(0)), COL_WHITE)
        DrawToolBtn(mx + 12,  my + mh - 30, 82, @"SAVE",   1)
        DrawToolBtn(mx + 100, my + mh - 30, 82, @"CLEAR",  0)
        DrawToolBtn(mx + 188, my + mh - 30, 82, @"CANCEL", 0)
    End If
End Sub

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

    ' Crisp 9x12 arrow cursor with dark outline
    For dy As Integer = 0 To 10
        For dx As Integer = 0 To dy
            If dx <= 7 Then
                Dim col As UByte = COL_WHITE
                If dx = 0 Or dx = dy Or dy = 10 Then col = COL_BAR
                PutPx(MouseX + dx, MouseY + dy, col)
            End If
        Next
    Next
End Sub

Sub RenderFrame()
    If LayoutDirty <> 0 Then RecalcLayout()
    CursorSaved = 0
    RenderCanvas()
    RenderTopBar()
    RenderSideDock()
    RenderBottomBar()
    RenderUpwardMenu()
    RenderModal()
    RenderMouseCursor()
    SysGfxBlit(0)
    NeedsRedraw = 0
End Sub

' ============================================================================
' Command & Menu Execution
' ============================================================================
Sub RequestDestructive(ByVal action As UByte)
    If DocDirty <> 0 Then
        ConfirmAction = action
        ActiveModal = MODAL_CONFIRM
        ActiveMenu = MENU_NONE
        NeedsRedraw = 1
        Exit Sub
    End If
    If action = CONFIRM_NEW Then
        DocNew()
    ElseIf action = CONFIRM_OPEN Then
        OpenFileModal()
    ElseIf action = CONFIRM_QUIT Then
        AppQuit = 1
    End If
End Sub

Sub ExecuteMenuChoice(ByVal m As UByte, ByVal idx As Integer)
    ActiveMenu = MENU_NONE
    If m = MENU_FILE Then
        If idx = 0 Then
            RequestDestructive(CONFIRM_NEW)
        ElseIf idx = 1 Then
            RequestDestructive(CONFIRM_OPEN)
        ElseIf idx = 2 Then
            Dim fmt As UByte = 0
            If StrEndsWithI(@DocPath(0), @".RTF") <> 0 Then fmt = 1
            If StrEndsWithI(@DocPath(0), @".TXT") <> 0 Then fmt = 2
            If SaveDocument(@DocPath(0), fmt) <> 0 Then
                SetStatus(@"Saved document cleanly", 180)
            Else
                SetStatus(@"Save failed (check Room policy)", 220)
            End If
        ElseIf idx = 3 Then
            OpenSaveModal()
        ElseIf idx = 4 Then
            RequestDestructive(CONFIRM_QUIT)
        End If
    ElseIf m = MENU_EDIT Then
        If idx = 0 Then
            DoUndo()
        ElseIf idx = 1 Then
            DocInsertChar(10)
            SetStatus(@"Inserted paragraph break", 120)
        ElseIf idx = 2 Then
            CurAttr = FONT_SANS
            SetStatus(@"Reset active text formatting", 120)
        End If
    ElseIf m = MENU_FORMAT Then
        If idx = 0 Then CurAttr = (CurAttr And (Not ATTR_FONT_MASK)) Or FONT_SANS
        If idx = 1 Then CurAttr = (CurAttr And (Not ATTR_FONT_MASK)) Or FONT_SERIF
        If idx = 2 Then CurAttr = (CurAttr And (Not ATTR_FONT_MASK)) Or FONT_MONO
        If idx = 3 Then CurAttr = CurAttr Xor ATTR_BOLD
        If idx = 4 Then CurAttr = CurAttr Xor ATTR_ITALIC
        If idx = 5 Then CurAttr = CurAttr Xor ATTR_UNDER
        If idx = 6 Then CurAttr = CurAttr Xor ATTR_HEADING
        If idx = 7 Then ToggleParagraphBullet()
    ElseIf m = MENU_LAYOUT Then
        If idx = 0 Then PaperSize = PaperSize Xor 1 : LayoutDirty = 1
        If idx = 1 Then MarginPreset = (MarginPreset + 1) Mod 3 : LayoutDirty = 1
        If idx = 2 Then LineSpacing = (LineSpacing + 1) Mod 3 : LayoutDirty = 1
        If idx = 3 Then ShowPageNums = ShowPageNums Xor 1
        If idx = 4 Then OpenHeaderModal()
    ElseIf m = MENU_VIEW Then
        If idx = 0 Then PreviewMode = PreviewMode Xor 1
        If idx = 1 Then DockVisible = DockVisible Xor 1
        If idx = 2 Then DockOnLeft = DockOnLeft Xor 1
        If idx = 3 Then
            Dim wantM As UByte = IIf(ActiveGfxMode = GFX_MODE_1024X768, GFX_MODE_800X600, GFX_MODE_1024X768)
            If SysGfxSetMode(CUInt(wantM)) = 0 Then
                ActiveGfxMode = wantM
                ScrW = IIf(wantM = GFX_MODE_1024X768, 1024, 800)
                ScrH = IIf(wantM = GFX_MODE_1024X768, 768, 600)
                SysGfxPalette(0, 24, @PalRgb(0))
                If MouseX >= ScrW Then MouseX = ScrW - 1
                If MouseY >= ScrH Then MouseY = ScrH - 1
                LayoutDirty = 1
                SetStatus(IIf(wantM = GFX_MODE_1024X768, @"Switched to 1024x768x8", @"Switched to 800x600x8"), 180)
            Else
                SetStatus(@"Video card does not support that mode", 220)
            End If
        End If
        If idx = 4 Then ActiveModal = MODAL_HELP
    ElseIf m = MENU_PRINT Then
        If idx = 0 Then
            ActiveModal = MODAL_PRINT
        ElseIf idx = 1 Then
            If Print_SpoolDocument() <> 0 Then
                SetStatus(@"Spooled ESC/P -> GARAGE:LPT1.PRN", 240)
            Else
                SetStatus(@"Print spool failed", 200)
            End If
        End If
    End If
    NeedsRedraw = 1
End Sub

' ============================================================================
' Mouse & Keyboard Input Handlers
' ============================================================================
Function HitRect(ByVal px As Integer, ByVal py As Integer, ByVal x As Integer, ByVal y As Integer, ByVal w As Integer, ByVal h As Integer) As Integer
    If px >= x And px < (x + w) And py >= y And py < (y + h) Then Return 1
    Return 0
End Function

Sub HandleLeftClick(ByVal px As Integer, ByVal py As Integer)
    ' 1. Modal clicks take priority
    If ActiveModal <> MODAL_NONE Then
        Dim mw As Integer = 360, mh As Integer = 250
        If ActiveModal = MODAL_CONFIRM Then mw = 320 : mh = 120
        If ActiveModal = MODAL_PRINT   Then mw = 340 : mh = 190
        If ActiveModal = MODAL_SAVE    Then mw = 340 : mh = 175
    If ActiveModal = MODAL_HEADER  Then mw = 340 : mh = 136
        Dim mx As Integer = (ScrW - mw) \ 2
        Dim my As Integer = (ScrH - BAR_BOT_H - mh) \ 2

        If ActiveModal = MODAL_OPEN Then
            If HitRect(px, py, mx + 10,  my + 28, 60, 18) <> 0 Then ModalRoomId = 2 : RefreshFilePicker() : NeedsRedraw = 1 : Exit Sub
            If HitRect(px, py, mx + 74,  my + 28, 66, 18) <> 0 Then ModalRoomId = 3 : RefreshFilePicker() : NeedsRedraw = 1 : Exit Sub
            If HitRect(px, py, mx + 144, my + 28, 60, 18) <> 0 Then ModalRoomId = 6 : RefreshFilePicker() : NeedsRedraw = 1 : Exit Sub
            If HitRect(px, py, mx + 208, my + 28, 66, 18) <> 0 Then ModalRoomId = 7 : RefreshFilePicker() : NeedsRedraw = 1 : Exit Sub
            If HitRect(px, py, mx + 10, my + 52, mw - 20, 156) <> 0 Then
                Dim rowIdx As Integer = (py - (my + 56)) \ 18
                Dim startI As Integer = IIf(PickSel >= 8, PickSel - 7, 0)
                If startI + rowIdx >= 0 And startI + rowIdx < PickCount Then
                    PickSel = startI + rowIdx
                    NeedsRedraw = 1
                End If
                Exit Sub
            End If
            If HitRect(px, py, mx + 10, my + mh - 28, 80, 18) <> 0 Then
                If PickCount > 0 Then
                    Dim fp(0 To 63) As UByte
                    StrCopyZ(@fp(0), RoomPrefix(ModalRoomId), 64)
                    StrAppendZ(@fp(0), Cast(ZString Ptr, @PickFiles(PickSel).NameBuf(0)), 64)
                    If LoadDocument(@fp(0)) <> 0 Then
                        SetStatus(@"Loaded document", 180)
                    Else
                        SetStatus(@"Could not load file", 200)
                    End If
                End If
                ActiveModal = MODAL_NONE : NeedsRedraw = 1 : Exit Sub
            End If
            If HitRect(px, py, mx + 98, my + mh - 28, 80, 18) <> 0 Then
                ActiveModal = MODAL_NONE : NeedsRedraw = 1 : Exit Sub
            End If
        ElseIf ActiveModal = MODAL_SAVE Then
            If HitRect(px, py, mx + 12,  my + 94, 96, 18)  <> 0 Then SaveFmt = 0 : NeedsRedraw = 1 : Exit Sub
            If HitRect(px, py, mx + 114, my + 94, 112, 18) <> 0 Then SaveFmt = 1 : NeedsRedraw = 1 : Exit Sub
            If HitRect(px, py, mx + 232, my + 94, 96, 18)  <> 0 Then SaveFmt = 2 : NeedsRedraw = 1 : Exit Sub
            If HitRect(px, py, mx + 12, my + mh - 30, 88, 18) <> 0 Then
                Dim fp(0 To 63) As UByte
                StrCopyZ(@fp(0), @"SHELF:", 64)
                StrAppendZ(@fp(0), Cast(ZString Ptr, @SaveNameBuf(0)), 64)
                If SaveDocument(@fp(0), SaveFmt) <> 0 Then
                    SetStatus(@"Exported document to SHELF:", 200)
                Else
                    SetStatus(@"Save failed", 200)
                End If
                ActiveModal = MODAL_NONE : NeedsRedraw = 1 : Exit Sub
            End If
            If HitRect(px, py, mx + 108, my + mh - 30, 88, 18) <> 0 Then
                ActiveModal = MODAL_NONE : NeedsRedraw = 1 : Exit Sub
            End If
        ElseIf ActiveModal = MODAL_PRINT Then
            If HitRect(px, py, mx + 80,  my + 29, 100, 18) <> 0 Then PrintScope = 0 : NeedsRedraw = 1 : Exit Sub
            If HitRect(px, py, mx + 186, my + 29, 118, 18) <> 0 Then PrintScope = 1 : NeedsRedraw = 1 : Exit Sub
            If HitRect(px, py, mx + 80,  my + 57, 118, 18) <> 0 Then PrintDraft = 0 : NeedsRedraw = 1 : Exit Sub
            If HitRect(px, py, mx + 204, my + 57, 100, 18) <> 0 Then PrintDraft = 1 : NeedsRedraw = 1 : Exit Sub
            If HitRect(px, py, mx + 110, my + 85, 28, 18)  <> 0 Then
                If PrintCopies > 1 Then PrintCopies -= 1
                NeedsRedraw = 1 : Exit Sub
            End If
            If HitRect(px, py, mx + 144, my + 85, 28, 18)  <> 0 Then
                If PrintCopies < 9 Then PrintCopies += 1
                NeedsRedraw = 1 : Exit Sub
            End If
            If HitRect(px, py, mx + 14, my + mh - 30, 100, 18) <> 0 Then
                If Print_SpoolDocument() <> 0 Then
                    SetStatus(@"Spooled ESC/P -> GARAGE:LPT1.PRN", 260)
                Else
                    SetStatus(@"Print spool failed", 200)
                End If
                ActiveModal = MODAL_NONE : NeedsRedraw = 1 : Exit Sub
            End If
            If HitRect(px, py, mx + 122, my + mh - 30, 88, 18) <> 0 Then
                ActiveModal = MODAL_NONE : NeedsRedraw = 1 : Exit Sub
            End If
        ElseIf ActiveModal = MODAL_CONFIRM Then
            If HitRect(px, py, mx + 14, my + mh - 32, 92, 18) <> 0 Then
                Dim act As UByte = ConfirmAction
                ActiveModal = MODAL_NONE
                DocDirty = 0
                If act = CONFIRM_NEW  Then DocNew()
                If act = CONFIRM_OPEN Then OpenFileModal()
                If act = CONFIRM_QUIT Then AppQuit = 1
                NeedsRedraw = 1 : Exit Sub
            End If
            If HitRect(px, py, mx + 114, my + mh - 32, 92, 18) <> 0 Then
                ActiveModal = MODAL_NONE : NeedsRedraw = 1 : Exit Sub
            End If
        ElseIf ActiveModal = MODAL_HELP Then
            ActiveModal = MODAL_NONE : NeedsRedraw = 1 : Exit Sub
        ElseIf ActiveModal = MODAL_HEADER Then
            If HitRect(px, py, mx + 12, my + mh - 30, 82, 18) <> 0 Then
                StrCopyZ(@DocHeaderText(0), Cast(ZString Ptr, @HeaderEditBuf(0)), 32)
                DocDirty = 1 : ActiveModal = MODAL_NONE : NeedsRedraw = 1 : Exit Sub
            End If
            If HitRect(px, py, mx + 100, my + mh - 30, 82, 18) <> 0 Then
                HeaderEditBuf(0) = 0 : HeaderEditLen = 0
                DocHeaderText(0) = 0
                DocDirty = 1 : ActiveModal = MODAL_NONE : NeedsRedraw = 1 : Exit Sub
            End If
            If HitRect(px, py, mx + 188, my + mh - 30, 82, 18) <> 0 Then
                ActiveModal = MODAL_NONE : NeedsRedraw = 1 : Exit Sub
            End If
        End If
        Exit Sub
    End If

    ' 2. Upward popup menu clicks
    If ActiveMenu <> MENU_NONE Then
        Dim cnt As Integer = MenuItemCount(ActiveMenu)
        Dim mw As Integer = 172
        Dim itemH As Integer = 20
        Dim mh As Integer = (cnt * itemH) + 8
        Dim mx As Integer = MenuAnchorX(ActiveMenu)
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

    ' 3. Bottom Anchor Bar menu buttons
    Dim by As Integer = ScrH - BAR_BOT_H
    If py >= by Then
        Dim targetM As UByte = MENU_NONE
        If HitRect(px, py, 4,   by + 3, 44, 18) <> 0 Then targetM = MENU_FILE
        If HitRect(px, py, 51,  by + 3, 44, 18) <> 0 Then targetM = MENU_EDIT
        If HitRect(px, py, 98,  by + 3, 56, 18) <> 0 Then targetM = MENU_FORMAT
        If HitRect(px, py, 157, by + 3, 56, 18) <> 0 Then targetM = MENU_LAYOUT
        If HitRect(px, py, 216, by + 3, 44, 18) <> 0 Then targetM = MENU_VIEW
        If HitRect(px, py, 263, by + 3, 50, 18) <> 0 Then targetM = MENU_PRINT
        ActiveMenu = targetM
        MenuSel = 0
        NeedsRedraw = 1
        Exit Sub
    End If

    ' 4. Top Tool Strip buttons
    If py < BAR_TOP_H Then
        If HitRect(px, py, 4,   3, 42, 18) <> 0 Then CurAttr = (CurAttr And (Not ATTR_FONT_MASK)) Or FONT_SANS
        If HitRect(px, py, 49,  3, 46, 18) <> 0 Then CurAttr = (CurAttr And (Not ATTR_FONT_MASK)) Or FONT_SERIF
        If HitRect(px, py, 98,  3, 42, 18) <> 0 Then CurAttr = (CurAttr And (Not ATTR_FONT_MASK)) Or FONT_MONO
        If HitRect(px, py, 148, 3, 22, 18) <> 0 Then CurAttr = CurAttr Xor ATTR_BOLD
        If HitRect(px, py, 173, 3, 22, 18) <> 0 Then CurAttr = CurAttr Xor ATTR_ITALIC
        If HitRect(px, py, 198, 3, 22, 18) <> 0 Then CurAttr = CurAttr Xor ATTR_UNDER
        If HitRect(px, py, 223, 3, 28, 18) <> 0 Then CurAttr = CurAttr Xor ATTR_HEADING
        If HitRect(px, py, 259, 3, 22, 18) <> 0 Then ApplyParagraphAlign(ALIGN_LEFT)
        If HitRect(px, py, 284, 3, 22, 18) <> 0 Then ApplyParagraphAlign(ALIGN_CENTER)
        If HitRect(px, py, 309, 3, 22, 18) <> 0 Then ApplyParagraphAlign(ALIGN_RIGHT)
        If HitRect(px, py, 334, 3, 22, 18) <> 0 Then ApplyParagraphAlign(ALIGN_JUSTIFY)
        If HitRect(px, py, 360, 3, 32, 18) <> 0 Then ToggleParagraphBullet()
        If HitRect(px, py, 398, 3, 64, 18) <> 0 Then PreviewMode = PreviewMode Xor 1
        If HitRect(px, py, 466, 3, 46, 18) <> 0 Then DockVisible = DockVisible Xor 1
        If HitRect(px, py, 516, 3, 46, 18) <> 0 Then DoUndo()
        If HitRect(px, py, 566, 3, 52, 18) <> 0 Then ActiveModal = MODAL_PRINT
        NeedsRedraw = 1
        Exit Sub
    End If

    ' 5. Side Inspector Dock clicks
    If DockVisible <> 0 Then
        Dim dx As Integer = IIf(DockOnLeft <> 0, 0, ScrW - DOCK_W)
        Dim dy As Integer = BAR_TOP_H
        If px >= dx And px < (dx + DOCK_W) Then
            If HitRect(px, py, dx + 10, dy + 44,  116, 18) <> 0 Then PaperSize = PaperSize Xor 1 : LayoutDirty = 1
            If HitRect(px, py, dx + 10, dy + 84,  116, 18) <> 0 Then MarginPreset = (MarginPreset + 1) Mod 3 : LayoutDirty = 1
            If HitRect(px, py, dx + 10, dy + 124, 116, 18) <> 0 Then LineSpacing = (LineSpacing + 1) Mod 3 : LayoutDirty = 1
            If HitRect(px, py, dx + 10, dy + 164, 116, 18) <> 0 Then ShowPageNums = ShowPageNums Xor 1
            If HitRect(px, py, dx + 10, dy + 204, 116, 18) <> 0 Then OpenHeaderModal()
            If HitRect(px, py, dx + 10, dy + 248, 116, 18) <> 0 Then DockOnLeft = DockOnLeft Xor 1
            NeedsRedraw = 1
            Exit Sub
        End If
    End If

    ' 6. Click-to-place text cursor on the Edit Mode paper sheet
    If PreviewMode = 0 Then
        Dim cx As Integer, cy As Integer, cw As Integer, ch As Integer
        GetCanvasRect(cx, cy, cw, ch)
        Dim clipTop As Integer = cy + RULER_H
        If px >= cx And px < (cx + cw) And py >= clipTop And py < (cy + ch) Then
            Dim pageW As Integer = GetPageW()
            Dim pageH As Integer = GetPageH()
            Dim mPx As Integer = GetMarginPx()
            Dim sheetX As Integer = cx + ((cw - pageW) \ 2)
            If sheetX < cx + 8 Then sheetX = cx + 8
            Dim pageGap As Integer = 18
            For lIdx As Integer = 0 To LineCount - 1
                Dim py0 As Integer = clipTop + 10 + (CInt(Lines(lIdx).PageNum) * (pageH + pageGap)) - ScrollY
                Dim ly As Integer = py0 + CInt(Lines(lIdx).LineY)
                If py >= ly And py < ly + CInt(Lines(lIdx).LineH) Then
                    Dim maxTextW As Integer = pageW - (mPx * 2)
                    Dim lineW As Integer = 0
                    For k As Integer = 0 To Lines(lIdx).CharLen - 1
                        lineW += GlyphAdvance(DocText(Lines(lIdx).StartIdx + k), DocAttr(Lines(lIdx).StartIdx + k))
                    Next
                    Dim drawX As Integer = sheetX + mPx
                    If Lines(lIdx).Align = ALIGN_CENTER Then drawX = sheetX + mPx + ((maxTextW - lineW) \ 2)
                    If Lines(lIdx).Align = ALIGN_RIGHT  Then drawX = sheetX + mPx + (maxTextW - lineW)
                    Dim bestPos As Integer = Lines(lIdx).StartIdx + Lines(lIdx).CharLen
                    For k As Integer = 0 To Lines(lIdx).CharLen - 1
                        Dim idx As Integer = Lines(lIdx).StartIdx + k
                        Dim adv As Integer = GlyphAdvance(DocText(idx), DocAttr(idx))
                        If px < drawX + (adv \ 2) Then
                            bestPos = idx
                            Exit For
                        End If
                        drawX += adv
                    Next
                    CursorPos = bestPos
                    CaretVis = 1
                    NeedsRedraw = 1
                    Exit For
                End If
            Next
        End If
    End If
End Sub

Sub HandleKey(ByVal k As UByte)
    ' Modal keyboard parity
    If ActiveModal <> MODAL_NONE Then
        If k = 27 Then
            ActiveModal = MODAL_NONE
            NeedsRedraw = 1
            Exit Sub
        End If
        If ActiveModal = MODAL_CONFIRM Then
            If k = 121 Or k = 89 Or k = 10 Then
                Dim act As UByte = ConfirmAction
                ActiveModal = MODAL_NONE
                DocDirty = 0
                If act = CONFIRM_NEW  Then DocNew()
                If act = CONFIRM_OPEN Then OpenFileModal()
                If act = CONFIRM_QUIT Then AppQuit = 1
                NeedsRedraw = 1
            ElseIf k = 110 Or k = 78 Then
                ActiveModal = MODAL_NONE
                NeedsRedraw = 1
            End If
        ElseIf ActiveModal = MODAL_OPEN Then
            If k = KEY_UP And PickSel > 0 Then PickSel -= 1 : NeedsRedraw = 1
            If k = KEY_DOWN And PickSel + 1 < PickCount Then PickSel += 1 : NeedsRedraw = 1
            If k = 9 Then ' Tab cycles Room
                If ModalRoomId = 2 Then
                    ModalRoomId = 3
                ElseIf ModalRoomId = 3 Then
                    ModalRoomId = 6
                ElseIf ModalRoomId = 6 Then
                    ModalRoomId = 7
                Else
                    ModalRoomId = 2
                End If
                RefreshFilePicker() : NeedsRedraw = 1
            End If
            If k = 10 And PickCount > 0 Then
                Dim fp(0 To 63) As UByte
                StrCopyZ(@fp(0), RoomPrefix(ModalRoomId), 64)
                StrAppendZ(@fp(0), Cast(ZString Ptr, @PickFiles(PickSel).NameBuf(0)), 64)
                If LoadDocument(@fp(0)) <> 0 Then
                    SetStatus(@"Loaded document", 180)
                Else
                    SetStatus(@"Could not load file", 200)
                End If
                ActiveModal = MODAL_NONE : NeedsRedraw = 1
            End If
        ElseIf ActiveModal = MODAL_SAVE Then
            If k = 8 Then
                If SaveNameLen > 0 Then
                    SaveNameLen -= 1
                    SaveNameBuf(SaveNameLen) = 0
                    NeedsRedraw = 1
                End If
            ElseIf k = 9 Then
                SaveFmt = (SaveFmt + 1) Mod 3
                NeedsRedraw = 1
            ElseIf k = 10 Then
                Dim fp(0 To 63) As UByte
                StrCopyZ(@fp(0), @"SHELF:", 64)
                StrAppendZ(@fp(0), Cast(ZString Ptr, @SaveNameBuf(0)), 64)
                If SaveDocument(@fp(0), SaveFmt) <> 0 Then
                    SetStatus(@"Saved document to SHELF:", 200)
                Else
                    SetStatus(@"Save failed", 200)
                End If
                ActiveModal = MODAL_NONE : NeedsRedraw = 1
            ElseIf k >= 33 And k <= 126 And SaveNameLen < 31 Then
                SaveNameBuf(SaveNameLen) = CharUp(k)
                SaveNameLen += 1
                SaveNameBuf(SaveNameLen) = 0
                NeedsRedraw = 1
            End If
        ElseIf ActiveModal = MODAL_PRINT Then
            If k = 10 Then
                If Print_SpoolDocument() <> 0 Then
                    SetStatus(@"Spooled ESC/P -> GARAGE:LPT1.PRN", 260)
                Else
                    SetStatus(@"Print spool failed", 200)
                End If
                ActiveModal = MODAL_NONE : NeedsRedraw = 1
            ElseIf k = 43 Or k = 61 Then
                If PrintCopies < 9 Then PrintCopies += 1 : NeedsRedraw = 1
            ElseIf k = 45 Then
                If PrintCopies > 1 Then PrintCopies -= 1 : NeedsRedraw = 1
            End If
        ElseIf ActiveModal = MODAL_HELP Then
            ActiveModal = MODAL_NONE : NeedsRedraw = 1
        ElseIf ActiveModal = MODAL_HEADER Then
            If k = 8 Then
                If HeaderEditLen > 0 Then
                    HeaderEditLen -= 1
                    HeaderEditBuf(HeaderEditLen) = 0
                    NeedsRedraw = 1
                End If
            ElseIf k = 10 Then
                StrCopyZ(@DocHeaderText(0), Cast(ZString Ptr, @HeaderEditBuf(0)), 32)
                DocDirty = 1 : ActiveModal = MODAL_NONE : NeedsRedraw = 1
            ElseIf k >= 32 And k <= 126 And HeaderEditLen < 31 Then
                HeaderEditBuf(HeaderEditLen) = k
                HeaderEditLen += 1
                HeaderEditBuf(HeaderEditLen) = 0
                NeedsRedraw = 1
            End If
        End If
        Exit Sub
    End If

    ' Upward Menu keyboard navigation
    If ActiveMenu <> MENU_NONE Then
        Dim cnt As Integer = MenuItemCount(ActiveMenu)
        If k = 27 Then
            ActiveMenu = MENU_NONE : NeedsRedraw = 1
        ElseIf k = KEY_UP Then
            MenuSel = (MenuSel + cnt - 1) Mod cnt : NeedsRedraw = 1
        ElseIf k = KEY_DOWN Then
            MenuSel = (MenuSel + 1) Mod cnt : NeedsRedraw = 1
        ElseIf k = KEY_LEFT Then
            ActiveMenu = IIf(ActiveMenu > 1, ActiveMenu - 1, MENU_PRINT)
            MenuSel = 0 : NeedsRedraw = 1
        ElseIf k = KEY_RIGHT Then
            ActiveMenu = IIf(ActiveMenu < MENU_PRINT, ActiveMenu + 1, MENU_FILE)
            MenuSel = 0 : NeedsRedraw = 1
        ElseIf k = 10 Then
            ExecuteMenuChoice(ActiveMenu, MenuSel)
        End If
        Exit Sub
    End If

    ' Preview mode navigation
    If PreviewMode <> 0 Then
        If k = 27 Then
            PreviewMode = 0 : NeedsRedraw = 1
        ElseIf (k = KEY_PGUP Or k = KEY_LEFT) And PreviewPage > 0 Then
            PreviewPage -= 1 : NeedsRedraw = 1
        ElseIf (k = KEY_PGDN Or k = KEY_RIGHT) And PreviewPage + 1 < TotalPages Then
            PreviewPage += 1 : NeedsRedraw = 1
        End If
        Exit Sub
    End If

    ' Document editing keys
    If k = 27 Then
        ActiveMenu = MENU_FILE : MenuSel = 0 : NeedsRedraw = 1
    ElseIf k = 17 Then ' Ctrl+Q
        RequestDestructive(CONFIRM_QUIT)
    ElseIf k = 19 Then ' Ctrl+S
        Dim fmt As UByte = 0
        If StrEndsWithI(@DocPath(0), @".RTF") <> 0 Then fmt = 1
        If StrEndsWithI(@DocPath(0), @".TXT") <> 0 Then fmt = 2
        If SaveDocument(@DocPath(0), fmt) <> 0 Then
            SetStatus(@"Saved document cleanly", 180)
        Else
            SetStatus(@"Save failed", 200)
        End If
    ElseIf k = 8 Then
        DocBackspace()
    ElseIf k = KEY_DELETE Then
        DocDelete()
    ElseIf k = 9 Then
        For sp As Integer = 0 To 3 : DocInsertChar(32) : Next
    ElseIf k = 10 Then
        If IsParaBulleted(CursorPos) <> 0 Then
            Dim pStart As Integer = GetParaStart(CursorPos)
            If CursorPos = pStart + 2 And (CursorPos >= DocLen Or DocText(CursorPos) = 10) Then
                ' Empty bullet line: exit bullet list cleanly
                ToggleParagraphBullet()
            Else
                DocInsertChar(10)
                DocInsertChar(42)
                DocInsertChar(32)
            End If
        Else
            DocInsertChar(10)
        End If
    ElseIf k = KEY_LEFT Then
        If CursorPos > 0 Then CursorPos -= 1 : EnsureCursorVisible() : NeedsRedraw = 1
    ElseIf k = KEY_RIGHT Then
        If CursorPos < DocLen Then CursorPos += 1 : EnsureCursorVisible() : NeedsRedraw = 1
    ElseIf k = KEY_HOME Then
        Dim ln As Integer = FindCursorLine()
        CursorPos = Lines(ln).StartIdx : NeedsRedraw = 1
    ElseIf k = KEY_END Then
        Dim ln As Integer = FindCursorLine()
        CursorPos = Lines(ln).StartIdx + Lines(ln).CharLen : NeedsRedraw = 1
    ElseIf k = KEY_UP Then
        Dim ln As Integer = FindCursorLine()
        If ln > 0 Then
            Dim colOff As Integer = CursorPos - Lines(ln).StartIdx
            If colOff > Lines(ln - 1).CharLen Then colOff = Lines(ln - 1).CharLen
            CursorPos = Lines(ln - 1).StartIdx + colOff
            EnsureCursorVisible() : NeedsRedraw = 1
        End If
    ElseIf k = KEY_DOWN Then
        Dim ln As Integer = FindCursorLine()
        If ln + 1 < LineCount Then
            Dim colOff As Integer = CursorPos - Lines(ln).StartIdx
            If colOff > Lines(ln + 1).CharLen Then colOff = Lines(ln + 1).CharLen
            CursorPos = Lines(ln + 1).StartIdx + colOff
            EnsureCursorVisible() : NeedsRedraw = 1
        End If
    ElseIf k = KEY_PGUP Then
        ScrollY -= 240
        If ScrollY < 0 Then ScrollY = 0
        NeedsRedraw = 1
    ElseIf k = KEY_PGDN Then
        ScrollY += 240
        NeedsRedraw = 1
    ElseIf k >= 32 And k <= 126 Then
        DocInsertChar(k)
    End If
End Sub

' ============================================================================
' Entry Point
' ============================================================================
Sub SeedWelcomeDoc()
    Dim sample As ZString Ptr = @"DAVENPORT"
    Dim p As UByte Ptr = Cast(UByte Ptr, sample)
    CurAttr = FONT_SERIF Or ATTR_HEADING Or ATTR_BOLD Or (ALIGN_CENTER Shl ATTR_ALIGN_SHIFT)
    For i As Integer = 0 To StrLenZ(p) - 1 : DocInsertChar(p[i]) : Next
    DocInsertChar(10)

    Dim body As ZString Ptr = @"Welcome to DAVENPORT, the Home word processor. Press Esc for bottom menus, click the top bar for Sans/Serif/Mono fonts and styles, or open/export .DVP, .RTF (MS Word & Google Docs), and .TXT files."
    p = Cast(UByte Ptr, body)
    CurAttr = FONT_SANS
    For i As Integer = 0 To StrLenZ(p) - 1 : DocInsertChar(p[i]) : Next
    DocDirty = 0
    UndoAvail = 0
    CursorPos = DocLen
    LayoutDirty = 1
End Sub

Sub hxp_main cdecl Alias "hxp_main" ()
    If SysGfxSetMode(GFX_MODE_1024X768) = 0 Then
        ActiveGfxMode = GFX_MODE_1024X768
        ScrW = 1024 : ScrH = 768
    ElseIf SysGfxSetMode(GFX_MODE_800X600) = 0 Then
        ActiveGfxMode = GFX_MODE_800X600
        ScrW = 800 : ScrH = 600
    Else
        SysPrint(@!"DAVENPORT: VBE 1024x768x8 or 800x600x8 not supported on this video adapter.\n")
        SysExit(1)
    End If
    SysGfxPalette(0, 24, @PalRgb(0))

    MouseX = ScrW \ 2
    MouseY = ScrH \ 2
    PrevButtons = 0
    DockVisible = 1
    DockOnLeft = 0
    PrintScope = 0
    PrintCopies = 1
    PrintDraft = 0
    CaretVis = 1
    LastBlink = SysGetTicks()

    DocNew()
    If SysGetArgs(@ArgBuf(0), 79) > 0 And ArgBuf(0) <> 0 Then
        If LoadDocument(@ArgBuf(0)) = 0 Then
            SeedWelcomeDoc()
            SetStatus(@"File not found - started new doc", 220)
        End If
    Else
        SeedWelcomeDoc()
    End If

    NeedsRedraw = 1
    AppQuit = 0

    Do While AppQuit = 0
        Dim didWork As Integer = 0
        Dim mouseMoved As Integer = 0
        Dim oldMx As Integer = MouseX
        Dim oldMy As Integer = MouseY

        ' 1. Poll unified mouse (integrate DX/DY into 640x480 pixel space)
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

        ' 3. Caret blink (500 ms, skip full redraw while actively moving mouse)
        Dim nowT As UInteger = SysGetTicks()
        If (nowT - LastBlink) >= 50 Then
            LastBlink = nowT
            CaretVis = CaretVis Xor 1
            If ActiveModal = MODAL_NONE And ActiveMenu = MENU_NONE And PreviewMode = 0 And mouseMoved = 0 Then
                NeedsRedraw = 1
            End If
        End If

        If NeedsRedraw <> 0 Then
            RenderFrame()
        ElseIf mouseMoved <> 0 Then
            ' Fast path: restore old 10x12 background, draw new cursor, blit only dirty rows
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
