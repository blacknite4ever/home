' ============================================================================
' Home Paint Utility (UTILITY:CANVAS.HXP)
' Freestanding 32-bit FreeBASIC (Zero libc/libfb, Pure INT 0x80 ABI)
' VBE 1024x768x8 / 800x600x8 with VGA Mode 13h (320x200x8) Fallback
' Custom Canvas Sizes (Default 320x240, Max 640x480) | Zoom 1x/2x/4x & Preview
' 16 Base + 4 Custom Swatches + 240-Color Picker | Shift-Locked Shapes
' Standard 8-bit Uncompressed .BMP Save/Load in MEDIA:
' Home UI Standard: Bottom-Left Upward Menus, Top Tool Strip, Right Dock (Toggleable)
' ============================================================================

#define MAX_SCR_W        1024
#define MAX_SCR_H        768
#define MAX_FB_BYTES     786432  ' 1024 * 768

#define MAX_CANVAS_W     640
#define MAX_CANVAS_H     480
#define MAX_CANVAS_PX    307200  ' 640 * 480
#define DEF_CANVAS_W     320
#define DEF_CANVAS_H     240

#define TOOL_PENCIL      0
#define TOOL_LINE        1
#define TOOL_RECT        2
#define TOOL_OVAL        3
#define TOOL_FILL        4

' Graphics Mode IDs (SYS_GFX_SET_MODE)
#define GFX_MODE_NONE    0
#define GFX_MODE_13H     1
#define GFX_MODE_800X600 3
#define GFX_MODE_1024X768 4

' UI Chrome Palette Indices (240..255; 0..239 are drawing colors)
#define UI_BG            240
#define UI_PANEL         241
#define UI_BORDER        242
#define UI_HILITE        243
#define UI_ACCENT        244
#define UI_TEXT          245
#define UI_DIM           246
#define UI_DARK          247
#define UI_WORKSPACE     248
#define UI_WARN          249
#define UI_WHITE         250
#define UI_BLACK         251

' INT 0x80 Syscall Numbers
#define SYS_EXIT         0
#define SYS_GET_KEY      5
#define SYS_YIELD        6
#define SYS_LIST_ROOM    11
#define SYS_GET_ARGS     12
#define SYS_FILE_OPEN    34
#define SYS_FILE_READ    35
#define SYS_FILE_WRITE   36
#define SYS_FILE_SEEK    37
#define SYS_FILE_CLOSE   38
#define SYS_GET_MOUSE    39
#define SYS_GFX_SET_MODE 44
#define SYS_GFX_BLIT     45
#define SYS_GFX_PALETTE  46
#define SYS_GET_SCANCODE 47

#define ROOM_MEDIA       4
#define HFS_MODE_READ    1
#define HFS_MODE_WRITE   2
#define HFS_SEEK_SET     0

' Keyboard Tokens (kernel/main.bas)
#define KEY_ARROW_UP     &h83
#define KEY_ARROW_DOWN   &h84
#define KEY_ARROW_LEFT   &h85
#define KEY_ARROW_RIGHT  &h86
#define KEY_HOME         &h87

' Menus & Dialog States
#define MENU_NONE        0
#define MENU_FILE        1
#define MENU_EDIT        2
#define MENU_VIEW        3

#define DLG_NONE         0
#define DLG_OPEN         1
#define DLG_SAVE         2
#define DLG_CONFIRM_NEW  3
#define DLG_NEW_SIZE     4
#define DLG_COLOR_PICK   5

#define MAX_FILES        48
#define OPEN_VIS_ROWS    8
#define FILL_STACK_MAX   16384

Declare Function hxp_syscall3 cdecl Alias "hxp_syscall3" ( _
    ByVal num As UInteger, _
    ByVal a1 As UInteger, _
    ByVal a2 As UInteger, _
    ByVal a3 As UInteger _
) As Integer

Type HxpDirEntry Field = 1
    NameBuf(0 To 31) As UByte
    ByteSize         As UInteger
    Flags            As UInteger
End Type

Type HxpMouseState Field = 1
    X       As Integer
    Y       As Integer
    DX      As Integer
    DY      As Integer
    Buttons As UInteger
    Wheel   As Integer
End Type

' ============================================================================
' 5x7 Uppercase/ASCII Bitmap Font (Chars 32..95, 7 bytes per char, 5 bits wide)
' ============================================================================
Dim Shared Font5x7(0 To 447) As UByte = { _
    &h00,&h00,&h00,&h00,&h00,&h00,&h00, _ ' 32 ' '
    &h04,&h04,&h04,&h04,&h04,&h00,&h04, _ ' 33 '!'
    &h0A,&h0A,&h00,&h00,&h00,&h00,&h00, _ ' 34 '"'
    &h0A,&h1F,&h0A,&h0A,&h1F,&h0A,&h00, _ ' 35 '#'
    &h04,&h0F,&h14,&h0E,&h05,&h1E,&h04, _ ' 36 '$'
    &h18,&h19,&h02,&h04,&h08,&h13,&h03, _ ' 37 '%'
    &h08,&h14,&h14,&h08,&h15,&h12,&h0D, _ ' 38 '&'
    &h04,&h04,&h00,&h00,&h00,&h00,&h00, _ ' 39 '''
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
    &h0E,&h11,&h01,&h06,&h01,&h11,&h0E, _ ' 51 '3'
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
    &h1C,&h12,&h11,&h11,&h11,&h12,&h1C, _ ' 68 'D'
    &h1F,&h10,&h10,&h1E,&h10,&h10,&h1F, _ ' 69 'E'
    &h1F,&h10,&h10,&h1E,&h10,&h10,&h10, _ ' 70 'F'
    &h0E,&h11,&h10,&h17,&h11,&h11,&h0F, _ ' 71 'G'
    &h11,&h11,&h11,&h1F,&h11,&h11,&h11, _ ' 72 'H'
    &h0E,&h04,&h04,&h04,&h04,&h04,&h0E, _ ' 73 'I'
    &h07,&h02,&h02,&h02,&h02,&h12,&h0C, _ ' 74 'J'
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
    &h00,&h00,&h00,&h00,&h00,&h00,&h1F  _ ' 95 '_'
}

' 16 Classic Drawing Colors (0..15)
Dim Shared Base16Rgb(0 To 47) As UByte = { _
    &h00,&h00,&h00,  &h00,&h00,&hAA,  &h00,&hAA,&h00,  &h00,&hAA,&hAA, _
    &hAA,&h00,&h00,  &hAA,&h00,&hAA,  &hAA,&h55,&h00,  &hAA,&hAA,&hAA, _
    &h55,&h55,&h55,  &h55,&h55,&hFF,  &h55,&hFF,&h55,  &h55,&hFF,&hFF, _
    &hFF,&h55,&h55,  &hFF,&h55,&hFF,  &hFF,&hFF,&h55,  &hFF,&hFF,&hFF  _
}

' 8 Extra Gray/Tone Ramp (232..239)
Dim Shared ExtraGray(0 To 7) As UByte = { 24, 48, 76, 112, 148, 184, 218, 240 }

' Home UI Chrome Colors (240..251)
Dim Shared ChromeRgb(0 To 35) As UByte = { _
    &h18,&h20,&h2C,  &h24,&h30,&h40,  &h47,&h55,&h69,  &h25,&h63,&hEB, _ ' 240..243
    &h22,&hD3,&hEE,  &hF8,&hFA,&hFC,  &h94,&hA3,&hB8,  &h0F,&h17,&h2A, _ ' 244..247
    &h11,&h18,&h27,  &hFA,&hCC,&h15,  &hFF,&hFF,&hFF,  &h00,&h00,&h00  _ ' 248..251
}

' ============================================================================
' Static Buffers (.bss — 0 bytes on disk)
' ============================================================================
Dim Shared PalRgb(0 To 767) As UByte
Dim Shared FbBuf(0 To MAX_FB_BYTES - 1) As UByte
Dim Shared CanvasBuf(0 To MAX_CANVAS_PX - 1) As UByte
Dim Shared UndoBuf(0 To MAX_CANVAS_PX - 1) As UByte

Dim Shared FillStackX(0 To FILL_STACK_MAX - 1) As UShort
Dim Shared FillStackY(0 To FILL_STACK_MAX - 1) As UShort

Dim Shared DirEntries(0 To MAX_FILES - 1) As HxpDirEntry
Dim Shared BmpHdrBuf(0 To 1077) As UByte
Dim Shared BmpRowBuf(0 To 1023) As UByte
Dim Shared BmpColorMap(0 To 255) As UByte
Dim Shared WriteSecBuf(0 To 511) As UByte
Dim Shared WriteSecPos As Integer

Dim Shared CurFileName(0 To 31) As UByte
Dim Shared SaveInput(0 To 24) As UByte
Dim Shared PathBuf(0 To 63) As UByte
Dim Shared StatusMsg(0 To 63) As UByte
Dim Shared ArgBuf(0 To 63) As UByte

' Dynamic Display & Layout State
Dim Shared GfxModeId As Integer
Dim Shared ScrW As Integer
Dim Shared ScrH As Integer
Dim Shared TopBarH As Integer
Dim Shared BotBarH As Integer
Dim Shared DockW As Integer
Dim Shared VpX As Integer
Dim Shared VpY As Integer
Dim Shared VpW As Integer
Dim Shared VpH As Integer
Dim Shared DrawOffX As Integer
Dim Shared DrawOffY As Integer

' Dynamic Canvas, Zoom & Preview State
Dim Shared CanvasW As Integer
Dim Shared CanvasH As Integer
Dim Shared UndoW As Integer
Dim Shared UndoH As Integer
Dim Shared ZoomLevel As Integer
Dim Shared PanX As Integer
Dim Shared PanY As Integer
Dim Shared PreviewMode As Integer

' Custom Swatches & 240-Color Picker State
Dim Shared CustomSwatch(0 To 3) As UByte
Dim Shared ActiveCustomSlot As Integer
Dim Shared PickerSelColor As UByte

' New Canvas Size Dialog State
Dim Shared NewWBuf(0 To 4) As UByte
Dim Shared NewHBuf(0 To 4) As UByte
Dim Shared NewWLen As Integer
Dim Shared NewHLen As Integer
Dim Shared NewSizeField As Integer ' 0 = Width, 1 = Height

' App State
Dim Shared CurTool As Integer
Dim Shared CurColor As UByte
Dim Shared DockOnLeft As Integer
Dim Shared HasUndo As Integer
Dim Shared DocDirty As Integer
Dim Shared Running As Integer
Dim Shared NeedsRedraw As Integer

' Pointer, Dirty-Row Cursor & Keyboard State
Dim Shared CurX As Integer
Dim Shared CurY As Integer
Dim Shared PrevButtons As UInteger
Dim Shared KeyStep As Integer
Dim Shared ShiftL As Integer
Dim Shared ShiftR As Integer
Dim Shared ShiftHeld As Integer

Dim Shared CurSave(0 To 255) As UByte
Dim Shared CurDrawn As Integer
Dim Shared CurDrawX As Integer
Dim Shared CurDrawY As Integer
Dim Shared CurDrawW As Integer
Dim Shared CurDrawH As Integer

' Active Drawing Gesture State
Dim Shared IsDrawing As Integer
Dim Shared DrawStartX As Integer
Dim Shared DrawStartY As Integer
Dim Shared LastDrawX As Integer
Dim Shared LastDrawY As Integer

' Pop-Up Menu & Modal Dialog State
Dim Shared OpenMenu As Integer
Dim Shared MenuSel As Integer
Dim Shared ActiveDlg As Integer
Dim Shared FileCount As Integer
Dim Shared FileSel As Integer
Dim Shared FileTop As Integer
Dim Shared SaveInputLen As Integer

' ============================================================================
' Low-Level Utility, Palette & Layout Helpers
' ============================================================================
Function IAbs(ByVal v As Integer) As Integer
    If v < 0 Then Return -v
    Return v
End Function

Function IsHiResUi() As Integer
    If ScrW >= 640 Then Return 1
    Return 0
End Function

Function CharUpper(ByVal ch As UByte) As UByte
    If ch >= 97 And ch <= 122 Then Return ch - 32
    Return ch
End Function

Function HexChar(ByVal nib As UByte) As UByte
    Dim v As UByte = nib And &h0F
    If v < 10 Then Return 48 + v
    Return 55 + v
End Function

Function StrLen(ByVal s As UByte Ptr) As Integer
    Dim n As Integer = 0
    While s[n] <> 0
        n += 1
    Wend
    Return n
End Function

Sub CopyStr(ByVal dst As UByte Ptr, ByVal src As UByte Ptr, ByVal maxLen As Integer)
    Dim i As Integer = 0
    While i < maxLen And src[i] <> 0
        dst[i] = src[i]
        i += 1
    Wend
    dst[i] = 0
End Sub

Sub UIntToStrBuf(ByVal v As Integer, ByVal dst As UByte Ptr, ByRef outLen As Integer)
    Dim dig(0 To 9) As UByte
    Dim cnt As Integer = 0
    If v <= 0 Then
        dst[0] = 48 : dst[1] = 0 : outLen = 1
        Exit Sub
    End If
    While v > 0 And cnt < 4
        dig(cnt) = CUByte((v Mod 10) + 48)
        v = v \ 10
        cnt += 1
    Wend
    For i As Integer = 0 To cnt - 1
        dst[i] = dig(cnt - 1 - i)
    Next
    dst[cnt] = 0
    outLen = cnt
End Sub

Function ParseUIntBuf(ByVal s As UByte Ptr) As Integer
    Dim v As Integer = 0
    Dim i As Integer = 0
    While s[i] >= 48 And s[i] <= 57 And i < 4
        v = (v * 10) + CInt(s[i] - 48)
        i += 1
    Wend
    Return v
End Function

Function IsBmpFileName(ByVal s As UByte Ptr) As Integer
    Dim n As Integer = StrLen(s)
    If n < 5 Then Return 0
    If s[n - 4] <> 46 Then Return 0
    If CharUpper(s[n - 3]) <> 66 Then Return 0
    If CharUpper(s[n - 2]) <> 77 Then Return 0
    If CharUpper(s[n - 1]) <> 80 Then Return 0
    Return 1
End Function

Sub SetStatus(ByVal msg As ZString Ptr)
    CopyStr(@StatusMsg(0), Cast(UByte Ptr, msg), 62)
    NeedsRedraw = 1
End Sub

Function IsShapeTool(ByVal t As Integer) As Integer
    If t = TOOL_LINE Or t = TOOL_RECT Or t = TOOL_OVAL Then Return 1
    Return 0
End Function

Sub BuildMediaPath(ByVal fileName As UByte Ptr)
    PathBuf(0) = 77 : PathBuf(1) = 69 : PathBuf(2) = 68
    PathBuf(3) = 73 : PathBuf(4) = 65 : PathBuf(5) = 58 ' "MEDIA:"
    Dim i As Integer = 0
    While i < 31 And fileName[i] <> 0
        PathBuf(6 + i) = CharUpper(fileName[i])
        i += 1
    Wend
    PathBuf(6 + i) = 0
End Sub

Sub InitPalette256()
    ' 0..15: Classic 16 drawing colors
    For i As Integer = 0 To 47
        PalRgb(i) = Base16Rgb(i)
    Next
    ' 16..231: 6x6x6 RGB color cube (216 colors)
    Dim idx As Integer = 16
    For r As Integer = 0 To 5
        For g As Integer = 0 To 5
            For b As Integer = 0 To 5
                PalRgb(idx * 3)     = CUByte(r * 51)
                PalRgb(idx * 3 + 1) = CUByte(g * 51)
                PalRgb(idx * 3 + 2) = CUByte(b * 51)
                idx += 1
            Next
        Next
    Next
    ' 232..239: 8 neutral grayscale ramps
    For i As Integer = 0 To 7
        Dim v As UByte = ExtraGray(i)
        PalRgb((232 + i) * 3)     = v
        PalRgb((232 + i) * 3 + 1) = v
        PalRgb((232 + i) * 3 + 2) = v
    Next
    ' 240..251: Home UI Chrome colors (252..255 spare dark)
    For i As Integer = 0 To 35
        PalRgb((240 * 3) + i) = ChromeRgb(i)
    Next
    For i As Integer = 252 To 255
        PalRgb(i * 3) = 0 : PalRgb(i * 3 + 1) = 0 : PalRgb(i * 3 + 2) = 0
    Next
End Sub

Function DockOriginX() As Integer
    If DockOnLeft <> 0 Then Return 0
    Return ScrW - DockW
End Function

Sub UpdateLayoutMetrics()
    If IsHiResUi() <> 0 Then
        TopBarH = 24
        BotBarH = 22
        DockW   = 64
    Else
        TopBarH = 14
        BotBarH = 14
        DockW   = 24
    End If

    If PreviewMode <> 0 Then
        VpX = 0 : VpY = 0 : VpW = ScrW : VpH = ScrH
    Else
        If DockOnLeft <> 0 Then VpX = DockW Else VpX = 0
        VpY = TopBarH
        VpW = ScrW - DockW
        VpH = ScrH - TopBarH - BotBarH
    End If
End Sub

Sub ClampPan()
    UpdateLayoutMetrics()
    Dim effZoom As Integer = ZoomLevel
    If PreviewMode <> 0 Then effZoom = 1

    Dim dispW As Integer = CanvasW * effZoom
    Dim dispH As Integer = CanvasH * effZoom

    If dispW <= VpW Then
        PanX = 0
        DrawOffX = VpX + ((VpW - dispW) \ 2)
    Else
        Dim visCols As Integer = VpW \ effZoom
        Dim maxPanX As Integer = CanvasW - visCols
        If maxPanX < 0 Then maxPanX = 0
        If PanX < 0 Then PanX = 0
        If PanX > maxPanX Then PanX = maxPanX
        DrawOffX = VpX - (PanX * effZoom)
    End If

    If dispH <= VpH Then
        PanY = 0
        DrawOffY = VpY + ((VpH - dispH) \ 2)
    Else
        Dim visRows As Integer = VpH \ effZoom
        Dim maxPanY As Integer = CanvasH - visRows
        If maxPanY < 0 Then maxPanY = 0
        If PanY < 0 Then PanY = 0
        If PanY > maxPanY Then PanY = maxPanY
        DrawOffY = VpY - (PanY * effZoom)
    End If
End Sub

Function ScreenToCanvas(ByVal sx As Integer, ByVal sy As Integer, ByRef outCx As Integer, ByRef outCy As Integer, ByVal clampToCanvas As Integer) As Integer
    Dim effZoom As Integer = ZoomLevel
    If PreviewMode <> 0 Then effZoom = 1
    If clampToCanvas = 0 Then
        If sx < VpX Or sx >= (VpX + VpW) Or sy < VpY Or sy >= (VpY + VpH) Then Return 0
    End If
    Dim rx As Integer = sx - DrawOffX
    Dim ry As Integer = sy - DrawOffY
    Dim cx As Integer
    Dim cy As Integer
    If rx < 0 Then cx = -1 Else cx = rx \ effZoom
    If ry < 0 Then cy = -1 Else cy = ry \ effZoom

    If clampToCanvas = 0 Then
        If cx < 0 Or cx >= CanvasW Or cy < 0 Or cy >= CanvasH Then Return 0
        outCx = cx : outCy = cy
        Return 1
    End If

    If cx < 0 Then cx = 0
    If cx >= CanvasW Then cx = CanvasW - 1
    If cy < 0 Then cy = 0
    If cy >= CanvasH Then cy = CanvasH - 1
    outCx = cx : outCy = cy
    Return 1
End Function

Sub ConstrainShapeEnd(ByVal tool As Integer, ByVal x0 As Integer, ByVal y0 As Integer, ByRef x1 As Integer, ByRef y1 As Integer)
    If ShiftHeld = 0 Then Exit Sub
    Dim dx As Integer = x1 - x0
    Dim dy As Integer = y1 - y0
    Dim adx As Integer = IAbs(dx)
    Dim ady As Integer = IAbs(dy)
    Dim sx As Integer = 1 : If dx < 0 Then sx = -1
    Dim sy As Integer = 1 : If dy < 0 Then sy = -1

    If tool = TOOL_RECT Or tool = TOOL_OVAL Then
        Dim side As Integer = adx
        If ady > side Then side = ady
        Dim maxSx As Integer
        Dim maxSy As Integer
        If sx > 0 Then maxSx = (CanvasW - 1) - x0 Else maxSx = x0
        If sy > 0 Then maxSy = (CanvasH - 1) - y0 Else maxSy = y0
        If side > maxSx Then side = maxSx
        If side > maxSy Then side = maxSy
        x1 = x0 + (sx * side)
        y1 = y0 + (sy * side)
    ElseIf tool = TOOL_LINE Then
        If adx > (ady * 2) Then
            y1 = y0
        ElseIf ady > (adx * 2) Then
            x1 = x0
        Else
            Dim side As Integer = adx
            If ady > side Then side = ady
            Dim maxSx As Integer
            Dim maxSy As Integer
            If sx > 0 Then maxSx = (CanvasW - 1) - x0 Else maxSx = x0
            If sy > 0 Then maxSy = (CanvasH - 1) - y0 Else maxSy = y0
            If side > maxSx Then side = maxSx
            If side > maxSy Then side = maxSy
            x1 = x0 + (sx * side)
            y1 = y0 + (sy * side)
        End If
    End If
End Sub

' ============================================================================
' Framebuffer Primitives & Dirty-Row VBE Blitting
' ============================================================================
Sub Fb_PutPx(ByVal x As Integer, ByVal y As Integer, ByVal c As UByte)
    If x < 0 Or x >= ScrW Or y < 0 Or y >= ScrH Then Exit Sub
    FbBuf((y * ScrW) + x) = c
End Sub

Sub Fb_FillRect(ByVal x As Integer, ByVal y As Integer, ByVal w As Integer, ByVal h As Integer, ByVal c As UByte)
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
            FbBuf(rowOff + px) = c
        Next
    Next
End Sub

Sub Fb_DrawRect(ByVal x As Integer, ByVal y As Integer, ByVal w As Integer, ByVal h As Integer, ByVal c As UByte)
    If w <= 0 Or h <= 0 Then Exit Sub
    Fb_FillRect(x, y, w, 1, c)
    Fb_FillRect(x, y + h - 1, w, 1, c)
    Fb_FillRect(x, y, 1, h, c)
    Fb_FillRect(x + w - 1, y, 1, h, c)
End Sub

Sub Fb_DrawChar(ByVal x As Integer, ByVal y As Integer, ByVal ch As UByte, ByVal fg As UByte)
    Dim c As UByte = CharUpper(ch)
    If c < 32 Or c > 95 Then c = 63 ' '?'
    Dim baseIdx As Integer = CInt(c - 32) * 7
    For gy As Integer = 0 To 6
        Dim bits As UByte = Font5x7(baseIdx + gy)
        For gx As Integer = 0 To 4
            If (bits And (CUByte(&h10) Shr gx)) <> 0 Then
                Fb_PutPx(x + gx, y + gy, fg)
            End If
        Next
    Next
End Sub

Sub Fb_DrawText(ByVal x As Integer, ByVal y As Integer, ByVal s As ZString Ptr, ByVal fg As UByte)
    Dim p As UByte Ptr = Cast(UByte Ptr, s)
    Dim i As Integer = 0
    While p[i] <> 0
        Fb_DrawChar(x + (i * 6), y, p[i], fg)
        i += 1
    Wend
End Sub

Sub Fb_DrawUInt(ByVal x As Integer, ByVal y As Integer, ByVal v As UInteger, ByVal minDigits As Integer, ByVal fg As UByte)
    Dim dig(0 To 9) As UByte
    Dim cnt As Integer = 0
    If v = 0 Then
        dig(0) = 48 : cnt = 1
    Else
        While v > 0 And cnt < 10
            dig(cnt) = CUByte((v Mod 10) + 48)
            v = v \ 10
            cnt += 1
        Wend
    End If
    While cnt < minDigits And cnt < 10
        dig(cnt) = 48
        cnt += 1
    Wend
    Dim cx As Integer = x
    For i As Integer = cnt - 1 To 0 Step -1
        Fb_DrawChar(cx, y, dig(i), fg)
        cx += 6
    Next
End Sub

Sub BlitBand(ByVal yStart As Integer, ByVal yCount As Integer)
    If GfxModeId = GFX_MODE_13H Then
        hxp_syscall3(SYS_GFX_BLIT, Cast(UInteger, @FbBuf(0)), 0, 0)
        Exit Sub
    End If
    If yCount <= 0 Then Exit Sub
    If yStart < 0 Then
        yCount += yStart
        yStart = 0
    End If
    If yStart >= ScrH Or yCount <= 0 Then Exit Sub
    If yStart + yCount > ScrH Then yCount = ScrH - yStart
    Dim flags As UInteger = ((CUInt(yCount) And &hFFF) Shl 20) Or ((CUInt(yStart) And &hFFF) Shl 8)
    hxp_syscall3(SYS_GFX_BLIT, Cast(UInteger, @FbBuf(0)), flags, 0)
End Sub

Sub BlitFull()
    Dim flg As UInteger = 0
    If GfxModeId = GFX_MODE_13H Then flg = 1
    hxp_syscall3(SYS_GFX_BLIT, Cast(UInteger, @FbBuf(0)), flg, 0)
End Sub

' ============================================================================
' Canvas & Shape Primitives (Pencil, Line, Rect, Zingl Ellipse, Fill, Undo)
' ============================================================================
Sub Canvas_SaveUndo()
    Dim nDwords As Integer = ((CanvasW * CanvasH) + 3) \ 4
    Dim dst As UInteger Ptr = Cast(UInteger Ptr, @UndoBuf(0))
    Dim src As UInteger Ptr = Cast(UInteger Ptr, @CanvasBuf(0))
    For i As Integer = 0 To nDwords - 1
        dst[i] = src[i]
    Next
    UndoW = CanvasW
    UndoH = CanvasH
    HasUndo = 1
End Sub

Sub Canvas_DoUndo()
    If HasUndo = 0 Then
        SetStatus(@"NOTHING TO UNDO")
        Exit Sub
    End If
    Dim curPx As Integer = CanvasW * CanvasH
    Dim undPx As Integer = UndoW * UndoH
    Dim maxPx As Integer = curPx
    If undPx > maxPx Then maxPx = undPx
    Dim nDwords As Integer = (maxPx + 3) \ 4

    Dim dst As UInteger Ptr = Cast(UInteger Ptr, @CanvasBuf(0))
    Dim src As UInteger Ptr = Cast(UInteger Ptr, @UndoBuf(0))
    For i As Integer = 0 To nDwords - 1
        Dim tmp As UInteger = dst[i]
        dst[i] = src[i]
        src[i] = tmp
    Next
    Dim tw As Integer = CanvasW : CanvasW = UndoW : UndoW = tw
    Dim th As Integer = CanvasH : CanvasH = UndoH : UndoH = th
    ClampPan()
    DocDirty = 1
    SetStatus(@"UNDID LAST ACTION")
End Sub

Sub Canvas_Clear(ByVal fillColor As UByte, ByVal saveUndo As Integer)
    If saveUndo <> 0 Then Canvas_SaveUndo()
    Dim totalPx As Integer = CanvasW * CanvasH
    For i As Integer = 0 To totalPx - 1
        CanvasBuf(i) = fillColor
    Next
    NeedsRedraw = 1
End Sub

Sub Canvas_SetPx(ByVal cx As Integer, ByVal cy As Integer, ByVal col As UByte)
    If cx < 0 Or cx >= CanvasW Or cy < 0 Or cy >= CanvasH Then Exit Sub
    CanvasBuf((cy * CanvasW) + cx) = col
End Sub

Sub PlotTargetPx(ByVal cx As Integer, ByVal cy As Integer, ByVal col As UByte, ByVal toCanvas As Integer)
    If cx < 0 Or cx >= CanvasW Or cy < 0 Or cy >= CanvasH Then Exit Sub
    If toCanvas <> 0 Then
        CanvasBuf((cy * CanvasW) + cx) = col
    Else
        Dim sx0 As Integer = DrawOffX + (cx * ZoomLevel)
        Dim sy0 As Integer = DrawOffY + (cy * ZoomLevel)
        Dim sx1 As Integer = sx0 + ZoomLevel - 1
        Dim sy1 As Integer = sy0 + ZoomLevel - 1
        If sx0 < VpX Then sx0 = VpX
        If sy0 < VpY Then sy0 = VpY
        If sx1 >= VpX + VpW Then sx1 = VpX + VpW - 1
        If sy1 >= VpY + VpH Then sy1 = VpY + VpH - 1
        If sx0 > sx1 Or sy0 > sy1 Then Exit Sub
        For py As Integer = sy0 To sy1
            Dim rowOff As Integer = py * ScrW
            For px As Integer = sx0 To sx1
                FbBuf(rowOff + px) = col
            Next
        Next
    End If
End Sub

Sub DrawLineTarget(ByVal x0 As Integer, ByVal y0 As Integer, ByVal x1 As Integer, ByVal y1 As Integer, ByVal col As UByte, ByVal toCanvas As Integer)
    Dim dx As Integer = IAbs(x1 - x0)
    Dim dy As Integer = IAbs(y1 - y0)
    Dim sx As Integer = 1 : If x0 > x1 Then sx = -1
    Dim sy As Integer = 1 : If y0 > y1 Then sy = -1
    Dim errVal As Integer = dx - dy
    Do
        PlotTargetPx(x0, y0, col, toCanvas)
        If x0 = x1 And y0 = y1 Then Exit Do
        Dim e2 As Integer = errVal * 2
        If e2 > -dy Then
            errVal -= dy
            x0 += sx
        End If
        If e2 < dx Then
            errVal += dx
            y0 += sy
        End If
    Loop
End Sub

Sub DrawRectTarget(ByVal x0 As Integer, ByVal y0 As Integer, ByVal x1 As Integer, ByVal y1 As Integer, ByVal col As UByte, ByVal toCanvas As Integer)
    Dim lx As Integer = x0 : Dim rx As Integer = x1
    Dim ty As Integer = y0 : Dim by As Integer = y1
    If lx > rx Then Dim t As Integer = lx : lx = rx : rx = t
    If ty > by Then Dim t As Integer = ty : ty = by : by = t
    For x As Integer = lx To rx
        PlotTargetPx(x, ty, col, toCanvas)
        PlotTargetPx(x, by, col, toCanvas)
    Next
    For y As Integer = ty To by
        PlotTargetPx(lx, y, col, toCanvas)
        PlotTargetPx(rx, y, col, toCanvas)
    Next
End Sub

' Overflow-safe 32-bit integer bounding-box ellipse (supports up to 640x480)
Sub DrawEllipseTarget(ByVal x0 As Integer, ByVal y0 As Integer, ByVal x1 As Integer, ByVal y1 As Integer, ByVal col As UByte, ByVal toCanvas As Integer)
    Dim lx As Integer = x0 : Dim rx As Integer = x1
    Dim ty As Integer = y0 : Dim by As Integer = y1
    If lx > rx Then Dim t As Integer = lx : lx = rx : rx = t
    If ty > by Then Dim t As Integer = ty : ty = by : by = t

    Dim a As Integer = rx - lx
    Dim b As Integer = by - ty
    If a <= 0 Or b <= 0 Then
        DrawLineTarget(lx, ty, rx, by, col, toCanvas)
        Exit Sub
    End If

    Dim b1 As Integer = b And 1
    Dim yMid As Integer = ty + ((b + 1) \ 2)
    Dim yBot As Integer = yMid - b1
    Dim dx As Integer = 4 * (1 - a) * b * b
    Dim dy As Integer = 4 * (b1 + 1) * a * a
    Dim errVal As Integer = dx + dy + (b1 * a * a)
    Dim aInc As Integer = 8 * a * a
    Dim bInc As Integer = 8 * b * b

    Do
        PlotTargetPx(rx, yMid, col, toCanvas)
        PlotTargetPx(lx, yMid, col, toCanvas)
        PlotTargetPx(lx, yBot, col, toCanvas)
        PlotTargetPx(rx, yBot, col, toCanvas)
        Dim e2 As Integer = 2 * errVal
        If e2 <= dy Then
            yMid += 1 : yBot -= 1
            dy += aInc
            errVal += dy
        End If
        If e2 >= dx Or (2 * errVal) > dy Then
            lx += 1 : rx -= 1
            dx += bInc
            errVal += dx
        End If
    Loop While lx <= rx

    While (yMid - yBot) < b
        PlotTargetPx(lx - 1, yMid, col, toCanvas)
        PlotTargetPx(rx + 1, yMid, col, toCanvas)
        PlotTargetPx(lx - 1, yBot, col, toCanvas)
        PlotTargetPx(rx + 1, yBot, col, toCanvas)
        yMid += 1 : yBot -= 1
    Wend
End Sub

Sub Canvas_FloodFill(ByVal sx As Integer, ByVal sy As Integer, ByVal newCol As UByte)
    If sx < 0 Or sx >= CanvasW Or sy < 0 Or sy >= CanvasH Then Exit Sub
    Dim targetCol As UByte = CanvasBuf((sy * CanvasW) + sx)
    If targetCol = newCol Then Exit Sub

    Canvas_SaveUndo()
    Dim sp As Integer = 0
    FillStackX(sp) = CUShort(sx)
    FillStackY(sp) = CUShort(sy)
    sp += 1

    While sp > 0
        sp -= 1
        Dim px As Integer = CInt(FillStackX(sp))
        Dim py As Integer = CInt(FillStackY(sp))
        Dim rowOff As Integer = py * CanvasW

        If CanvasBuf(rowOff + px) <> targetCol Then Continue While

        Dim lx As Integer = px
        While lx > 0 AndAlso CanvasBuf(rowOff + lx - 1) = targetCol
            lx -= 1
        Wend

        Dim rx As Integer = lx
        Dim spanUp As Integer = 0
        Dim spanDn As Integer = 0
        While rx < CanvasW AndAlso CanvasBuf(rowOff + rx) = targetCol
            CanvasBuf(rowOff + rx) = newCol

            If py > 0 Then
                Dim upOff As Integer = (py - 1) * CanvasW
                If CanvasBuf(upOff + rx) = targetCol Then
                    If spanUp = 0 And sp < FILL_STACK_MAX Then
                        FillStackX(sp) = CUShort(rx)
                        FillStackY(sp) = CUShort(py - 1)
                        sp += 1
                        spanUp = 1
                    End If
                Else
                    spanUp = 0
                End If
            End If

            If py + 1 < CanvasH Then
                Dim dnOff As Integer = (py + 1) * CanvasW
                If CanvasBuf(dnOff + rx) = targetCol Then
                    If spanDn = 0 And sp < FILL_STACK_MAX Then
                        FillStackX(sp) = CUShort(rx)
                        FillStackY(sp) = CUShort(py + 1)
                        sp += 1
                        spanDn = 1
                    End If
                Else
                    spanDn = 0
                End If
            End If
            rx += 1
        Wend
    Wend

    DocDirty = 1
    NeedsRedraw = 1
End Sub

' ============================================================================
' 8-bit Uncompressed .BMP Save / Load (MEDIA: via Streaming Syscalls 34..38)
' ============================================================================
Sub PutU16LE(ByVal buf As UByte Ptr, ByVal off As Integer, ByVal v As UShort)
    buf[off]     = CUByte(v And &hFF)
    buf[off + 1] = CUByte((v Shr 8) And &hFF)
End Sub

Sub PutU32LE(ByVal buf As UByte Ptr, ByVal off As Integer, ByVal v As UInteger)
    buf[off]     = CUByte(v And &hFF)
    buf[off + 1] = CUByte((v Shr 8) And &hFF)
    buf[off + 2] = CUByte((v Shr 16) And &hFF)
    buf[off + 3] = CUByte((v Shr 24) And &hFF)
End Sub

Function GetU16LE(ByVal buf As UByte Ptr, ByVal off As Integer) As UShort
    Return CUShort(buf[off]) Or (CUShort(buf[off + 1]) Shl 8)
End Function

Function GetU32LE(ByVal buf As UByte Ptr, ByVal off As Integer) As UInteger
    Return CUInt(buf[off]) Or (CUInt(buf[off + 1]) Shl 8) Or _
           (CUInt(buf[off + 2]) Shl 16) Or (CUInt(buf[off + 3]) Shl 24)
End Function

Function FindNearest240(ByVal r As Integer, ByVal g As Integer, ByVal b As Integer) As UByte
    Dim bestIdx As UByte = 0
    Dim bestDist As Integer = &h7FFFFFFF
    For i As Integer = 0 To 239
        Dim dr As Integer = r - CInt(PalRgb(i * 3))
        Dim dg As Integer = g - CInt(PalRgb(i * 3 + 1))
        Dim db As Integer = b - CInt(PalRgb(i * 3 + 2))
        Dim d As Integer = (dr * dr) + (dg * dg) + (db * db)
        If d < bestDist Then
            bestDist = d
            bestIdx = CUByte(i)
            If d = 0 Then Exit For
        End If
    Next
    Return bestIdx
End Function

Sub FlushWriteSec(ByVal fd As Integer, ByRef okFlag As Integer)
    If okFlag = 0 Or WriteSecPos <= 0 Then Exit Sub
    If hxp_syscall3(SYS_FILE_WRITE, CUInt(fd), Cast(UInteger, @WriteSecBuf(0)), CUInt(WriteSecPos)) <> WriteSecPos Then
        okFlag = 0
    End If
    WriteSecPos = 0
End Sub

Sub EmitWriteBytes(ByVal fd As Integer, ByVal src As UByte Ptr, ByVal cnt As Integer, ByRef okFlag As Integer)
    Dim off As Integer = 0
    While off < cnt And okFlag <> 0
        Dim spaceLeft As Integer = 512 - WriteSecPos
        Dim take As Integer = cnt - off
        If take > spaceLeft Then take = spaceLeft
        For i As Integer = 0 To take - 1
            WriteSecBuf(WriteSecPos + i) = src[off + i]
        Next
        WriteSecPos += take
        off += take
        If WriteSecPos = 512 Then
            FlushWriteSec(fd, okFlag)
        End If
    Wend
End Sub

Function SaveBmpFile(ByVal fileName As UByte Ptr) As Integer
    If fileName[0] = 0 Then Return 0
    BuildMediaPath(fileName)

    Dim rowPad As Integer = (4 - (CanvasW And 3)) And 3
    Dim bmpStride As Integer = CanvasW + rowPad
    Dim imgBytes As UInteger = CUInt(bmpStride) * CUInt(CanvasH)
    Dim totalSize As UInteger = 1078 + imgBytes

    Dim fd As Integer = hxp_syscall3(SYS_FILE_OPEN, Cast(UInteger, @PathBuf(0)), HFS_MODE_WRITE, totalSize)
    If fd < 0 Then
        SetStatus(@"SAVE FAILED (MEDIA ERR)")
        Return 0
    End If

    For i As Integer = 0 To 1077
        BmpHdrBuf(i) = 0
    Next

    ' BITMAPFILEHEADER (14 bytes)
    BmpHdrBuf(0) = 66 : BmpHdrBuf(1) = 77 ' "BM"
    PutU32LE(@BmpHdrBuf(0), 2, totalSize)
    PutU32LE(@BmpHdrBuf(0), 10, 1078)

    ' BITMAPINFOHEADER (40 bytes)
    PutU32LE(@BmpHdrBuf(0), 14, 40)
    PutU32LE(@BmpHdrBuf(0), 18, CUInt(CanvasW))
    PutU32LE(@BmpHdrBuf(0), 22, CUInt(CanvasH))
    PutU16LE(@BmpHdrBuf(0), 26, 1)
    PutU16LE(@BmpHdrBuf(0), 28, 8)
    PutU32LE(@BmpHdrBuf(0), 30, 0)
    PutU32LE(@BmpHdrBuf(0), 34, imgBytes)
    PutU32LE(@BmpHdrBuf(0), 38, 2835)
    PutU32LE(@BmpHdrBuf(0), 42, 2835)
    PutU32LE(@BmpHdrBuf(0), 46, 256)
    PutU32LE(@BmpHdrBuf(0), 50, 240)

    ' Full 256-entry BGRA palette (0..239 drawing colors, zero file bloat)
    For i As Integer = 0 To 255
        Dim po As Integer = 54 + (i * 4)
        BmpHdrBuf(po)     = PalRgb(i * 3 + 2) ' B
        BmpHdrBuf(po + 1) = PalRgb(i * 3 + 1) ' G
        BmpHdrBuf(po + 2) = PalRgb(i * 3)     ' R
        BmpHdrBuf(po + 3) = 0
    Next

    Dim padZeros(0 To 3) As UByte = { 0, 0, 0, 0 }
    WriteSecPos = 0
    Dim okFlag As Integer = 1
    EmitWriteBytes(fd, @BmpHdrBuf(0), 1078, okFlag)

    ' Bottom-up scanlines with 4-byte row padding
    For y As Integer = CanvasH - 1 To 0 Step -1
        If okFlag = 0 Then Exit For
        EmitWriteBytes(fd, @CanvasBuf(y * CanvasW), CanvasW, okFlag)
        If rowPad > 0 Then
            EmitWriteBytes(fd, @padZeros(0), rowPad, okFlag)
        End If
    Next
    FlushWriteSec(fd, okFlag)

    If hxp_syscall3(SYS_FILE_CLOSE, CUInt(fd), 0, 0) <> 0 Or okFlag = 0 Then
        SetStatus(@"SAVE WRITE FAILED")
        Return 0
    End If

    ' Immediate readback verify of "BM" signature
    Dim vfd As Integer = hxp_syscall3(SYS_FILE_OPEN, Cast(UInteger, @PathBuf(0)), HFS_MODE_READ, 0)
    Dim vhdr(0 To 1) As UByte
    vhdr(0) = 0 : vhdr(1) = 0
    If vfd >= 0 Then
        hxp_syscall3(SYS_FILE_READ, CUInt(vfd), Cast(UInteger, @vhdr(0)), 2)
        hxp_syscall3(SYS_FILE_CLOSE, CUInt(vfd), 0, 0)
    End If

    CopyStr(@CurFileName(0), fileName, 31)
    DocDirty = 0
    If vhdr(0) = 66 And vhdr(1) = 77 Then
        SetStatus(@"SAVED BMP TO MEDIA:")
        Return 1
    Else
        CopyStr(@StatusMsg(0), Cast(UByte Ptr, @"VERIFY ERR (00 00)"), 62)
        StatusMsg(12) = HexChar(vhdr(0) Shr 4)
        StatusMsg(13) = HexChar(vhdr(0))
        StatusMsg(15) = HexChar(vhdr(1) Shr 4)
        StatusMsg(16) = HexChar(vhdr(1))
        NeedsRedraw = 1
        Return 0
    End If
End Function

Function LoadBmpFile(ByVal fileName As UByte Ptr) As Integer
    If fileName[0] = 0 Then Return 0
    BuildMediaPath(fileName)

    Dim fd As Integer = hxp_syscall3(SYS_FILE_OPEN, Cast(UInteger, @PathBuf(0)), HFS_MODE_READ, 0)
    If fd < 0 Then
        SetStatus(@"OPEN FAILED")
        Return 0
    End If

    If hxp_syscall3(SYS_FILE_READ, CUInt(fd), Cast(UInteger, @BmpHdrBuf(0)), 54) <> 54 Then
        hxp_syscall3(SYS_FILE_CLOSE, CUInt(fd), 0, 0)
        SetStatus(@"INVALID BMP HEADER")
        Return 0
    End If

    If BmpHdrBuf(0) <> 66 Or BmpHdrBuf(1) <> 77 Then
        hxp_syscall3(SYS_FILE_CLOSE, CUInt(fd), 0, 0)
        SetStatus(@"NOT A VALID BMP FILE")
        Return 0
    End If

    Dim pixOff As UInteger = GetU32LE(@BmpHdrBuf(0), 10)
    Dim dibSize As UInteger = GetU32LE(@BmpHdrBuf(0), 14)
    Dim bmpW As Integer = CInt(GetU32LE(@BmpHdrBuf(0), 18))
    Dim bmpH As Integer = CInt(GetU32LE(@BmpHdrBuf(0), 22))
    Dim bpp As UShort = GetU16LE(@BmpHdrBuf(0), 28)
    Dim comp As UInteger = GetU32LE(@BmpHdrBuf(0), 30)
    Dim clrUsed As UInteger = GetU32LE(@BmpHdrBuf(0), 46)

    Dim topDown As Integer = 0
    If bmpH < 0 Then
        topDown = 1
        bmpH = -bmpH
    End If

    If bpp <> 8 Or comp <> 0 Or bmpW <= 0 Or bmpH <= 0 Or bmpW > 1020 Then
        hxp_syscall3(SYS_FILE_CLOSE, CUInt(fd), 0, 0)
        SetStatus(@"NEED 8-BIT UNCOMP BMP")
        Return 0
    End If

    If clrUsed = 0 Or clrUsed > 256 Then clrUsed = 256
    If hxp_syscall3(SYS_FILE_SEEK, CUInt(fd), CInt(14 + dibSize), HFS_SEEK_SET) < 0 Then
        hxp_syscall3(SYS_FILE_CLOSE, CUInt(fd), 0, 0)
        SetStatus(@"SEEK PALETTE FAILED")
        Return 0
    End If

    Dim palBytes As UInteger = clrUsed * 4
    If hxp_syscall3(SYS_FILE_READ, CUInt(fd), Cast(UInteger, @BmpHdrBuf(54)), palBytes) <> CInt(palBytes) Then
        hxp_syscall3(SYS_FILE_CLOSE, CUInt(fd), 0, 0)
        SetStatus(@"READ PALETTE FAILED")
        Return 0
    End If

    For i As Integer = 0 To 255
        BmpColorMap(i) = 0
    Next
    For i As Integer = 0 To CInt(clrUsed) - 1
        Dim po As Integer = 54 + (i * 4)
        BmpColorMap(i) = FindNearest240(CInt(BmpHdrBuf(po + 2)), CInt(BmpHdrBuf(po + 1)), CInt(BmpHdrBuf(po)))
    Next

    If hxp_syscall3(SYS_FILE_SEEK, CUInt(fd), CInt(pixOff), HFS_SEEK_SET) < 0 Then
        hxp_syscall3(SYS_FILE_CLOSE, CUInt(fd), 0, 0)
        SetStatus(@"SEEK PIXELS FAILED")
        Return 0
    End If

    Canvas_SaveUndo()
    Dim newW As Integer = bmpW : If newW > MAX_CANVAS_W Then newW = MAX_CANVAS_W
    Dim newH As Integer = bmpH : If newH > MAX_CANVAS_H Then newH = MAX_CANVAS_H
    If newW < 16 Then newW = 16
    If newH < 16 Then newH = 16
    CanvasW = newW
    CanvasH = newH
    Canvas_Clear(15, 0)

    Dim stride As Integer = (bmpW + 3) And (Not 3)
    Dim copyW As Integer = bmpW
    If copyW > CanvasW Then copyW = CanvasW

    For row As Integer = 0 To bmpH - 1
        If hxp_syscall3(SYS_FILE_READ, CUInt(fd), Cast(UInteger, @BmpRowBuf(0)), CUInt(stride)) <> stride Then
            Exit For
        End If
        Dim dstY As Integer
        If topDown <> 0 Then
            dstY = row
        Else
            dstY = (bmpH - 1) - row
        End If
        If dstY >= 0 And dstY < CanvasH Then
            Dim dstOff As Integer = dstY * CanvasW
            For x As Integer = 0 To copyW - 1
                CanvasBuf(dstOff + x) = BmpColorMap(BmpRowBuf(x))
            Next
        End If
    Next

    hxp_syscall3(SYS_FILE_CLOSE, CUInt(fd), 0, 0)
    CopyStr(@CurFileName(0), fileName, 31)
    DocDirty = 0
    PanX = 0 : PanY = 0 : ZoomLevel = 1
    ClampPan()
    SetStatus(@"LOADED BMP FROM MEDIA:")
    Return 1
End Function

Sub LoadMediaFileList()
    FileCount = 0
    FileSel = 0
    FileTop = 0
    Dim idx As UInteger = 0
    Dim tmpEnt As HxpDirEntry
    While FileCount < MAX_FILES
        Dim res As Integer = hxp_syscall3(SYS_LIST_ROOM, ROOM_MEDIA, idx, Cast(UInteger, @tmpEnt))
        If res <= 0 Then Exit While
        If IsBmpFileName(@tmpEnt.NameBuf(0)) <> 0 Then
            DirEntries(FileCount) = tmpEnt
            FileCount += 1
        End If
        idx += 1
    Wend
End Sub

' ============================================================================
' Video Mode Switching, Menu & Dialog Actions
' ============================================================================
Function TrySetVideoMode(ByVal modeId As Integer) As Integer
    If hxp_syscall3(SYS_GFX_SET_MODE, CUInt(modeId), 0, 0) <> 0 Then Return 0
    GfxModeId = modeId
    If modeId = GFX_MODE_1024X768 Then
        ScrW = 1024 : ScrH = 768
    ElseIf modeId = GFX_MODE_800X600 Then
        ScrW = 800 : ScrH = 600
    Else
        ScrW = 320 : ScrH = 200
    End If
    hxp_syscall3(SYS_GFX_PALETTE, 0, 256, Cast(UInteger, @PalRgb(0)))
    CurDrawn = 0
    If CurX >= ScrW Then CurX = ScrW \ 2
    If CurY >= ScrH Then CurY = ScrH \ 2
    ClampPan()
    NeedsRedraw = 1
    Return 1
End Function

Sub CycleResolution()
    Dim nextOrder(0 To 2) As Integer
    If GfxModeId = GFX_MODE_1024X768 Then
        nextOrder(0) = GFX_MODE_800X600 : nextOrder(1) = GFX_MODE_13H : nextOrder(2) = GFX_MODE_1024X768
    ElseIf GfxModeId = GFX_MODE_800X600 Then
        nextOrder(0) = GFX_MODE_13H : nextOrder(1) = GFX_MODE_1024X768 : nextOrder(2) = GFX_MODE_800X600
    Else
        nextOrder(0) = GFX_MODE_1024X768 : nextOrder(1) = GFX_MODE_800X600 : nextOrder(2) = GFX_MODE_13H
    End If

    For i As Integer = 0 To 2
        If nextOrder(i) <> GfxModeId Then
            If TrySetVideoMode(nextOrder(i)) <> 0 Then
                If GfxModeId = GFX_MODE_1024X768 Then
                    SetStatus(@"MODE: 1024X768")
                ElseIf GfxModeId = GFX_MODE_800X600 Then
                    SetStatus(@"MODE: 800X600")
                Else
                    SetStatus(@"MODE: 320X200")
                End If
                Exit Sub
            End If
        End If
    Next
    SetStatus(@"NO OTHER VIDEO MODE")
End Sub

Sub SetZoomLevel(ByVal newZ As Integer)
    If newZ < 1 Then newZ = 1
    If newZ = 3 Then newZ = 4
    If newZ > 4 Then newZ = 4
    ZoomLevel = newZ
    ClampPan()
    If ZoomLevel = 1 Then
        SetStatus(@"ZOOM: 1X")
    ElseIf ZoomLevel = 2 Then
        SetStatus(@"ZOOM: 2X")
    Else
        SetStatus(@"ZOOM: 4X")
    End If
End Sub

Sub CycleZoom()
    If ZoomLevel = 1 Then
        SetZoomLevel(2)
    ElseIf ZoomLevel = 2 Then
        SetZoomLevel(4)
    Else
        SetZoomLevel(1)
    End If
End Sub

Function MenuItemCount(ByVal m As Integer) As Integer
    If m = MENU_FILE Then Return 5
    If m = MENU_EDIT Then Return 3
    If m = MENU_VIEW Then Return 6
    Return 0
End Function

Function MenuBoxX(ByVal m As Integer) As Integer
    If IsHiResUi() <> 0 Then
        If m = MENU_FILE Then Return 4
        If m = MENU_EDIT Then Return 56
        If m = MENU_VIEW Then Return 108
        Return 4
    Else
        If m = MENU_FILE Then Return 2
        If m = MENU_EDIT Then Return 40
        If m = MENU_VIEW Then Return 78
        Return 2
    End If
End Function

Function MenuBoxW(ByVal m As Integer) As Integer
    If IsHiResUi() <> 0 Then
        If m = MENU_FILE Then Return 96
        If m = MENU_EDIT Then Return 112
        If m = MENU_VIEW Then Return 132
        Return 96
    Else
        If m = MENU_FILE Then Return 72
        If m = MENU_EDIT Then Return 88
        If m = MENU_VIEW Then Return 108
        Return 72
    End If
End Function

Sub OpenNewSizeDialog()
    OpenMenu = MENU_NONE
    ActiveDlg = DLG_NEW_SIZE
    NewSizeField = 0
    UIntToStrBuf(DEF_CANVAS_W, @NewWBuf(0), NewWLen)
    UIntToStrBuf(DEF_CANVAS_H, @NewHBuf(0), NewHLen)
    NeedsRedraw = 1
End Sub

Sub CommitNewSize()
    Dim w As Integer = ParseUIntBuf(@NewWBuf(0))
    Dim h As Integer = ParseUIntBuf(@NewHBuf(0))
    If w < 16 Then w = 16
    If w > MAX_CANVAS_W Then w = MAX_CANVAS_W
    If h < 16 Then h = 16
    If h > MAX_CANVAS_H Then h = MAX_CANVAS_H
    Canvas_SaveUndo()
    CanvasW = w
    CanvasH = h
    Canvas_Clear(15, 0)
    CurFileName(0) = 0
    DocDirty = 0
    PanX = 0 : PanY = 0 : ZoomLevel = 1
    ClampPan()
    ActiveDlg = DLG_NONE
    SetStatus(@"NEW CANVAS CREATED")
End Sub

Sub OpenColorPicker(ByVal slotIdx As Integer)
    If slotIdx < 0 Or slotIdx > 3 Then slotIdx = ActiveCustomSlot
    ActiveCustomSlot = slotIdx
    PickerSelColor = CustomSwatch(ActiveCustomSlot)
    OpenMenu = MENU_NONE
    ActiveDlg = DLG_COLOR_PICK
    NeedsRedraw = 1
End Sub

Sub CommitColorPick()
    CustomSwatch(ActiveCustomSlot) = PickerSelColor
    CurColor = PickerSelColor
    ActiveDlg = DLG_NONE
    SetStatus(@"UPDATED CUSTOM SWATCH")
End Sub

Sub OpenSaveAsDialog()
    OpenMenu = MENU_NONE
    ActiveDlg = DLG_SAVE
    If CurFileName(0) <> 0 Then
        CopyStr(@SaveInput(0), @CurFileName(0), 20)
    Else
        CopyStr(@SaveInput(0), Cast(UByte Ptr, @"ART.BMP"), 20)
    End If
    SaveInputLen = StrLen(@SaveInput(0))
    NeedsRedraw = 1
End Sub

Sub CommitSaveAs()
    If SaveInputLen <= 0 Then
        SetStatus(@"ENTER A FILENAME")
        Exit Sub
    End If
    Dim hasDot As Integer = 0
    For i As Integer = 0 To SaveInputLen - 1
        If SaveInput(i) = 46 Then hasDot = 1
    Next
    If hasDot = 0 And SaveInputLen <= 16 Then
        SaveInput(SaveInputLen)     = 46 ' '.'
        SaveInput(SaveInputLen + 1) = 66 ' 'B'
        SaveInput(SaveInputLen + 2) = 77 ' 'M'
        SaveInput(SaveInputLen + 3) = 80 ' 'P'
        SaveInput(SaveInputLen + 4) = 0
        SaveInputLen += 4
    End If
    ActiveDlg = DLG_NONE
    SaveBmpFile(@SaveInput(0))
End Sub

Sub ExecuteMenuItem(ByVal m As Integer, ByVal idx As Integer)
    OpenMenu = MENU_NONE
    NeedsRedraw = 1
    If m = MENU_FILE Then
        If idx = 0 Then ' New...
            If DocDirty <> 0 Then
                ActiveDlg = DLG_CONFIRM_NEW
            Else
                OpenNewSizeDialog()
            End If
        ElseIf idx = 1 Then ' Open
            LoadMediaFileList()
            ActiveDlg = DLG_OPEN
        ElseIf idx = 2 Then ' Save
            If CurFileName(0) <> 0 Then
                SaveBmpFile(@CurFileName(0))
            Else
                OpenSaveAsDialog()
            End If
        ElseIf idx = 3 Then ' Save As
            OpenSaveAsDialog()
        ElseIf idx = 4 Then ' Quit
            Running = 0
        End If
    ElseIf m = MENU_EDIT Then
        If idx = 0 Then ' Undo
            Canvas_DoUndo()
        ElseIf idx = 1 Then ' Clear
            Canvas_Clear(15, 1)
            DocDirty = 1
            SetStatus(@"CANVAS CLEARED")
        ElseIf idx = 2 Then ' Pick Color
            OpenColorPicker(ActiveCustomSlot)
        End If
    ElseIf m = MENU_VIEW Then
        If idx = 0 Then ' Cycle Zoom
            CycleZoom()
        ElseIf idx = 1 Then ' Full Preview
            PreviewMode = PreviewMode Xor 1
            ClampPan()
            NeedsRedraw = 1
        ElseIf idx = 2 Then ' Center Canvas
            PanX = 0 : PanY = 0
            ClampPan()
            SetStatus(@"CANVAS CENTERED")
        ElseIf idx = 3 Then ' Toggle Palette Side
            DockOnLeft = DockOnLeft Xor 1
            ClampPan()
            If DockOnLeft <> 0 Then
                SetStatus(@"PALETTE: LEFT")
            Else
                SetStatus(@"PALETTE: RIGHT")
            End If
        ElseIf idx = 4 Then ' Cycle Key Step
            If KeyStep = 1 Then
                KeyStep = 4 : SetStatus(@"KEY STEP: 4PX")
            ElseIf KeyStep = 4 Then
                KeyStep = 8 : SetStatus(@"KEY STEP: 8PX")
            Else
                KeyStep = 1 : SetStatus(@"KEY STEP: 1PX")
            End If
        ElseIf idx = 5 Then ' Switch Resolution
            CycleResolution()
        End If
    End If
End Sub

' ============================================================================
' Rendering (Top Bar, Dock, Bottom Bar, Menus, Dialogs, Cursor, Full Frame)
' ============================================================================
Sub DrawButton(ByVal x As Integer, ByVal y As Integer, ByVal w As Integer, ByVal h As Integer, ByVal lbl As ZString Ptr, ByVal active As Integer, ByVal dimmed As Integer)
    Dim bg As UByte = UI_PANEL
    Dim bd As UByte = UI_BORDER
    If active <> 0 Then
        bg = UI_HILITE
        bd = UI_ACCENT
    End If
    Fb_FillRect(x, y, w, h, bg)
    Fb_DrawRect(x, y, w, h, bd)
    Dim txtC As UByte = UI_TEXT
    If dimmed <> 0 Then txtC = UI_DIM
    Dim lLen As Integer = StrLen(Cast(UByte Ptr, lbl))
    Dim tx As Integer = x + ((w - (lLen * 6)) \ 2)
    Dim ty As Integer = y + ((h - 7) \ 2)
    Fb_DrawText(tx, ty, lbl, txtC)
End Sub

Sub RenderTopBar()
    Fb_FillRect(0, 0, ScrW, TopBarH, UI_BG)
    Fb_FillRect(0, TopBarH - 1, ScrW, 1, UI_BORDER)

    Dim zLbl As ZString Ptr = @"1X"
    If ZoomLevel = 2 Then zLbl = @"2X"
    If ZoomLevel = 4 Then zLbl = @"4X"

    If IsHiResUi() <> 0 Then
        Dim btnX(0 To 5) As Integer = { 4, 62, 120, 178, 236, 298 }
        Dim btnW(0 To 5) As Integer = { 54, 54, 54, 54, 54, 48 }
        Dim labels(0 To 5) As ZString Ptr = { @"1:PEN", @"2:LIN", @"3:REC", @"4:OVL", @"5:FIL", @"UNDO" }
        For i As Integer = 0 To 5
            Dim act As Integer = 0
            If i < 5 And CurTool = i Then act = 1
            Dim dm As Integer = 0
            If i = 5 And HasUndo = 0 Then dm = 1
            DrawButton(btnX(i), 3, btnW(i), 18, labels(i), act, dm)
        Next
        DrawButton(356, 3, 24, 18, @"Z-", 0, IIf(ZoomLevel <= 1, 1, 0))
        DrawButton(382, 3, 32, 18, zLbl, 0, 0)
        DrawButton(416, 3, 24, 18, @"Z+", 0, IIf(ZoomLevel >= 4, 1, 0))
        DrawButton(450, 3, 48, 18, @"PREV", PreviewMode, 0)
        DrawButton(504, 3, 48, 18, @"PICK", 0, 0)

        ' Right-aligned canvas dimensions & filename badge
        Dim rx As Integer = ScrW - 196
        Fb_DrawText(rx, 8, @"CANVAS", UI_DIM)
        Fb_DrawUInt(rx + 42, 8, CUInt(CanvasW), 1, UI_ACCENT)
        Fb_DrawText(rx + 62, 8, @"X", UI_DIM)
        Fb_DrawUInt(rx + 70, 8, CUInt(CanvasH), 1, UI_ACCENT)
        If CurFileName(0) <> 0 Then
            Fb_DrawText(rx + 100, 8, Cast(ZString Ptr, @CurFileName(0)), UI_TEXT)
        Else
            Fb_DrawText(rx + 100, 8, @"UNTITLED", UI_DIM)
        End If
    Else
        Dim btnX(0 To 5) As Integer = { 2, 39, 76, 113, 150, 189 }
        Dim btnW(0 To 5) As Integer = { 35, 35, 35, 35, 35, 32 }
        Dim labels(0 To 5) As ZString Ptr = { @"1:PEN", @"2:LIN", @"3:REC", @"4:OVL", @"5:FIL", @"UNDO" }
        For i As Integer = 0 To 5
            Dim act As Integer = 0
            If i < 5 And CurTool = i Then act = 1
            Dim dm As Integer = 0
            If i = 5 And HasUndo = 0 Then dm = 1
            DrawButton(btnX(i), 2, btnW(i), 10, labels(i), act, dm)
        Next
        DrawButton(224, 2, 22, 10, zLbl, 0, 0)
        DrawButton(249, 2, 30, 10, @"PRV", PreviewMode, 0)
        DrawButton(282, 2, 34, 10, @"PICK", 0, 0)
    End If
End Sub

Sub RenderPaletteDock()
    Dim dx As Integer = DockOriginX()
    Dim dh As Integer = ScrH - TopBarH - BotBarH
    Fb_FillRect(dx, TopBarH, DockW, dh, UI_BG)
    If DockOnLeft <> 0 Then
        Fb_FillRect(dx + DockW - 1, TopBarH, 1, dh, UI_BORDER)
    Else
        Fb_FillRect(dx, TopBarH, 1, dh, UI_BORDER)
    End If

    If IsHiResUi() <> 0 Then
        ' 16 Classic Base Colors (2x8)
        For idx As Integer = 0 To 15
            Dim col As Integer = idx And 1
            Dim row As Integer = idx Shr 1
            Dim sx As Integer = dx + 5 + (col * 28)
            Dim sy As Integer = TopBarH + 8 + (row * 22)
            Fb_FillRect(sx, sy, 26, 20, CUByte(idx))
            If CUByte(idx) = CurColor Then
                Fb_DrawRect(sx - 1, sy - 1, 28, 22, UI_ACCENT)
                Fb_DrawRect(sx, sy, 26, 20, UI_WHITE)
            Else
                Fb_DrawRect(sx, sy, 26, 20, UI_BORDER)
            End If
        Next

        ' 4 Custom Color Swatches (2x2)
        Fb_FillRect(dx + 4, TopBarH + 186, DockW - 8, 1, UI_BORDER)
        Fb_DrawText(dx + 14, TopBarH + 191, @"CUSTOM", UI_DIM)
        For s As Integer = 0 To 3
            Dim col As Integer = s And 1
            Dim row As Integer = s Shr 1
            Dim sx As Integer = dx + 5 + (col * 28)
            Dim sy As Integer = TopBarH + 202 + (row * 24)
            Dim cVal As UByte = CustomSwatch(s)
            Fb_FillRect(sx, sy, 26, 22, cVal)
            If cVal = CurColor And s = ActiveCustomSlot Then
                Fb_DrawRect(sx - 1, sy - 1, 28, 24, UI_ACCENT)
                Fb_DrawRect(sx, sy, 26, 22, UI_WHITE)
            ElseIf s = ActiveCustomSlot Then
                Fb_DrawRect(sx, sy, 26, 22, UI_WARN)
            Else
                Fb_DrawRect(sx, sy, 26, 22, UI_BORDER)
            End If
        Next

        ' Pick Button + Active Swatch Preview
        DrawButton(dx + 5, TopBarH + 256, 54, 18, @"PICK", 0, 0)

        Fb_FillRect(dx + 5, TopBarH + 282, 54, 34, CurColor)
        Fb_DrawRect(dx + 4, TopBarH + 281, 56, 36, UI_ACCENT)
        Fb_DrawText(dx + 10, TopBarH + 322, @"C:", UI_DIM)
        Fb_DrawUInt(dx + 22, TopBarH + 322, CUInt(CurColor), 3, UI_TEXT)
        Fb_DrawText(dx + 6, TopBarH + 336, @"RCLK:SET", UI_DIM)
    Else
        ' Compact Mode 13h Dock (24px wide, 172px tall)
        For idx As Integer = 0 To 15
            Dim col As Integer = idx And 1
            Dim row As Integer = idx Shr 1
            Dim sx As Integer = dx + 2 + (col * 10)
            Dim sy As Integer = TopBarH + 3 + (row * 14)
            Fb_FillRect(sx, sy, 9, 13, CUByte(idx))
            If CUByte(idx) = CurColor Then
                Fb_DrawRect(sx - 1, sy - 1, 11, 15, UI_ACCENT)
            Else
                Fb_DrawRect(sx, sy, 9, 13, UI_BORDER)
            End If
        Next

        Fb_FillRect(dx + 2, TopBarH + 117, 20, 1, UI_BORDER)
        For s As Integer = 0 To 3
            Dim col As Integer = s And 1
            Dim row As Integer = s Shr 1
            Dim sx As Integer = dx + 2 + (col * 10)
            Dim sy As Integer = TopBarH + 120 + (row * 14)
            Dim cVal As UByte = CustomSwatch(s)
            Fb_FillRect(sx, sy, 9, 13, cVal)
            If cVal = CurColor And s = ActiveCustomSlot Then
                Fb_DrawRect(sx - 1, sy - 1, 11, 15, UI_ACCENT)
            ElseIf s = ActiveCustomSlot Then
                Fb_DrawRect(sx, sy, 9, 13, UI_WARN)
            Else
                Fb_DrawRect(sx, sy, 9, 13, UI_BORDER)
            End If
        Next

        Fb_FillRect(dx + 3, TopBarH + 151, 18, 17, CurColor)
        Fb_DrawRect(dx + 2, TopBarH + 150, 20, 19, UI_ACCENT)
    End If
End Sub

Sub RenderBottomStatusArea()
    Dim by As Integer = ScrH - BotBarH
    Dim startX As Integer
    Dim txtY As Integer
    If IsHiResUi() <> 0 Then
        startX = 166
        txtY = by + 7
    Else
        startX = 118
        txtY = by + 4
    End If
    Fb_FillRect(startX, by + 1, ScrW - startX, BotBarH - 1, UI_BG)

    If StatusMsg(0) <> 0 Then
        Fb_DrawText(startX + 4, txtY, Cast(ZString Ptr, @StatusMsg(0)), UI_ACCENT)
        Exit Sub
    End If

    Dim cx As Integer = 0
    Dim cy As Integer = 0
    Dim overC As Integer = ScreenToCanvas(CurX, CurY, cx, cy, 0)

    If IsHiResUi() <> 0 Then
        If ShiftHeld <> 0 Then
            Fb_DrawText(startX + 4, txtY, @"[SHIFT LOCK]", UI_WARN)
        Else
            Fb_DrawText(startX + 4, txtY, @"SHIFT:LOCK  WASD:PAN  TAB:PREV", UI_DIM)
        End If
        Dim rx As Integer = ScrW - 236
        If overC <> 0 Then
            Fb_DrawText(rx, txtY, @"X:", UI_DIM)
            Fb_DrawUInt(rx + 12, txtY, CUInt(cx), 3, UI_TEXT)
            Fb_DrawText(rx + 36, txtY, @"Y:", UI_DIM)
            Fb_DrawUInt(rx + 48, txtY, CUInt(cy), 3, UI_TEXT)
        Else
            Fb_DrawText(rx, txtY, @"F/E/V:MENU", UI_DIM)
        End If
        Fb_DrawText(rx + 84, txtY, @"C:", UI_DIM)
        Fb_DrawUInt(rx + 96, txtY, CUInt(CurColor), 3, UI_TEXT)
        Fb_FillRect(rx + 122, by + 5, 22, 12, CurColor)
        Fb_DrawRect(rx + 122, by + 5, 22, 12, UI_BORDER)

        Dim resLbl As ZString Ptr = @"320X200"
        If GfxModeId = GFX_MODE_800X600 Then resLbl = @"800X600"
        If GfxModeId = GFX_MODE_1024X768 Then resLbl = @"1024X768"
        Fb_DrawText(ScrW - 56, txtY, resLbl, UI_DIM)
    Else
        If overC <> 0 Then
            Fb_DrawText(178, txtY, @"X:", UI_DIM)
            Fb_DrawUInt(190, txtY, CUInt(cx), 3, UI_TEXT)
            Fb_DrawText(214, txtY, @"Y:", UI_DIM)
            Fb_DrawUInt(226, txtY, CUInt(cy), 3, UI_TEXT)
        ElseIf ShiftHeld <> 0 Then
            Fb_DrawText(178, txtY, @"[SHIFT]", UI_WARN)
        Else
            Fb_DrawText(178, txtY, @"F/E/V:MENU", UI_DIM)
        End If
        Fb_DrawText(254, txtY, @"C:", UI_DIM)
        Fb_DrawUInt(266, txtY, CUInt(CurColor), 3, UI_TEXT)
        Fb_FillRect(294, by + 3, 20, 8, CurColor)
        Fb_DrawRect(294, by + 3, 20, 8, UI_BORDER)
    End If
End Sub

Sub RenderBottomBar()
    Dim by As Integer = ScrH - BotBarH
    Fb_FillRect(0, by, ScrW, BotBarH, UI_BG)
    Fb_FillRect(0, by, ScrW, 1, UI_BORDER)

    Dim mLbl(0 To 2) As ZString Ptr = { @"FILE", @"EDIT", @"VIEW" }
    If IsHiResUi() <> 0 Then
        Dim mX(0 To 2) As Integer = { 4, 56, 108 }
        For i As Integer = 0 To 2
            DrawButton(mX(i), by + 3, 48, 16, mLbl(i), IIf(OpenMenu = (i + 1), 1, 0), 0)
        Next
    Else
        Dim mX(0 To 2) As Integer = { 2, 40, 78 }
        For i As Integer = 0 To 2
            DrawButton(mX(i), by + 2, 36, 10, mLbl(i), IIf(OpenMenu = (i + 1), 1, 0), 0)
        Next
    End If

    RenderBottomStatusArea()
End Sub

Sub RenderPopupMenu()
    If OpenMenu = MENU_NONE Then Exit Sub
    Dim cnt As Integer = MenuItemCount(OpenMenu)
    Dim mx As Integer = MenuBoxX(OpenMenu)
    Dim mw As Integer = MenuBoxW(OpenMenu)
    Dim rowH As Integer = 12
    If IsHiResUi() <> 0 Then rowH = 16
    Dim mh As Integer = (cnt * rowH) + 6
    Dim my As Integer = (ScrH - BotBarH) - mh

    Fb_FillRect(mx, my, mw, mh, UI_PANEL)
    Fb_DrawRect(mx, my, mw, mh, UI_ACCENT)

    Dim itemLbl As ZString Ptr
    For i As Integer = 0 To cnt - 1
        Dim iy As Integer = my + 3 + (i * rowH)
        If i = MenuSel Then
            Fb_FillRect(mx + 2, iy, mw - 4, rowH - 1, UI_HILITE)
        End If

        If OpenMenu = MENU_FILE Then
            If i = 0 Then itemLbl = @"NEW..."
            If i = 1 Then itemLbl = @"OPEN..."
            If i = 2 Then itemLbl = @"SAVE"
            If i = 3 Then itemLbl = @"SAVE AS..."
            If i = 4 Then itemLbl = @"QUIT"
        ElseIf OpenMenu = MENU_EDIT Then
            If i = 0 Then itemLbl = @"UNDO  (Z)"
            If i = 1 Then itemLbl = @"CLEAR"
            If i = 2 Then itemLbl = @"COLOR PICK (C)"
        Else
            If i = 0 Then
                If ZoomLevel = 1 Then itemLbl = @"ZOOM: 1X -> 2X"
                If ZoomLevel = 2 Then itemLbl = @"ZOOM: 2X -> 4X"
                If ZoomLevel = 4 Then itemLbl = @"ZOOM: 4X -> 1X"
            ElseIf i = 1 Then
                itemLbl = @"PREVIEW (TAB)"
            ElseIf i = 2 Then
                itemLbl = @"CENTER CANVAS"
            ElseIf i = 3 Then
                If DockOnLeft <> 0 Then itemLbl = @"PALETTE: RIGHT" Else itemLbl = @"PALETTE: LEFT"
            ElseIf i = 4 Then
                If KeyStep = 1 Then itemLbl = @"STEP: 1PX"
                If KeyStep = 4 Then itemLbl = @"STEP: 4PX"
                If KeyStep = 8 Then itemLbl = @"STEP: 8PX"
            Else
                If GfxModeId = GFX_MODE_1024X768 Then
                    itemLbl = @"RES: 1024X768"
                ElseIf GfxModeId = GFX_MODE_800X600 Then
                    itemLbl = @"RES: 800X600"
                Else
                    itemLbl = @"RES: 320X200"
                End If
            End If
        End If
        Fb_DrawText(mx + 6, iy + ((rowH - 7) \ 2), itemLbl, UI_TEXT)
    Next
End Sub

Sub RenderDialog()
    If ActiveDlg = DLG_OPEN Then
        Dim dw As Integer = 236 : Dim dh As Integer = 140
        Dim dx As Integer = (ScrW - dw) \ 2
        Dim dy As Integer = (ScrH - dh) \ 2
        Fb_FillRect(dx, dy, dw, dh, UI_BG)
        Fb_DrawRect(dx, dy, dw, dh, UI_ACCENT)
        Fb_FillRect(dx + 1, dy + 1, dw - 2, 13, UI_PANEL)
        Fb_DrawText(dx + 6, dy + 4, @"OPEN BMP FROM MEDIA:", UI_TEXT)

        Fb_FillRect(dx + 6, dy + 18, dw - 12, 92, UI_DARK)
        Fb_DrawRect(dx + 6, dy + 18, dw - 12, 92, UI_BORDER)

        If FileCount = 0 Then
            Fb_DrawText(dx + 14, dy + 28, @"(NO .BMP FILES IN MEDIA:)", UI_DIM)
        Else
            For r As Integer = 0 To OPEN_VIS_ROWS - 1
                Dim fIdx As Integer = FileTop + r
                If fIdx >= FileCount Then Exit For
                Dim ry As Integer = dy + 21 + (r * 11)
                If fIdx = FileSel Then
                    Fb_FillRect(dx + 8, ry - 1, dw - 16, 10, UI_HILITE)
                End If
                Fb_DrawText(dx + 12, ry + 1, Cast(ZString Ptr, @DirEntries(fIdx).NameBuf(0)), UI_TEXT)
            Next
        End If

        DrawButton(dx + 114, dy + 118, 54, 14, @"OPEN", 1, 0)
        DrawButton(dx + 174, dy + 118, 54, 14, @"CANCEL", 0, 0)

    ElseIf ActiveDlg = DLG_SAVE Then
        Dim dw As Integer = 236 : Dim dh As Integer = 72
        Dim dx As Integer = (ScrW - dw) \ 2
        Dim dy As Integer = (ScrH - dh) \ 2
        Fb_FillRect(dx, dy, dw, dh, UI_BG)
        Fb_DrawRect(dx, dy, dw, dh, UI_ACCENT)
        Fb_FillRect(dx + 1, dy + 1, dw - 2, 13, UI_PANEL)
        Fb_DrawText(dx + 6, dy + 4, @"SAVE BMP TO MEDIA:", UI_TEXT)

        Fb_DrawText(dx + 8, dy + 24, @"MEDIA:", UI_DIM)
        Fb_FillRect(dx + 46, dy + 21, 180, 14, UI_DARK)
        Fb_DrawRect(dx + 46, dy + 21, 180, 14, UI_ACCENT)
        Fb_DrawText(dx + 50, dy + 25, Cast(ZString Ptr, @SaveInput(0)), UI_TEXT)
        Fb_FillRect(dx + 50 + (SaveInputLen * 6), dy + 24, 2, 8, UI_ACCENT)

        DrawButton(dx + 114, dy + 48, 54, 14, @"SAVE", 1, 0)
        DrawButton(dx + 174, dy + 48, 54, 14, @"CANCEL", 0, 0)

    ElseIf ActiveDlg = DLG_CONFIRM_NEW Then
        Dim dw As Integer = 236 : Dim dh As Integer = 72
        Dim dx As Integer = (ScrW - dw) \ 2
        Dim dy As Integer = (ScrH - dh) \ 2
        Fb_FillRect(dx, dy, dw, dh, UI_BG)
        Fb_DrawRect(dx, dy, dw, dh, UI_WARN)
        Fb_FillRect(dx + 1, dy + 1, dw - 2, 13, UI_PANEL)
        Fb_DrawText(dx + 6, dy + 4, @"NEW CANVAS WARNING", UI_WARN)

        Fb_DrawText(dx + 10, dy + 22, @"ALL UNSAVED ART WILL BE LOST.", UI_TEXT)
        Fb_DrawText(dx + 10, dy + 33, @"CONTINUE TO NEW SIZE?", UI_ACCENT)

        DrawButton(dx + 114, dy + 50, 54, 14, @"YES", 1, 0)
        DrawButton(dx + 174, dy + 50, 54, 14, @"NO", 0, 0)

    ElseIf ActiveDlg = DLG_NEW_SIZE Then
        Dim dw As Integer = 264 : Dim dh As Integer = 114
        Dim dx As Integer = (ScrW - dw) \ 2
        Dim dy As Integer = (ScrH - dh) \ 2
        Fb_FillRect(dx, dy, dw, dh, UI_BG)
        Fb_DrawRect(dx, dy, dw, dh, UI_ACCENT)
        Fb_FillRect(dx + 1, dy + 1, dw - 2, 13, UI_PANEL)
        Fb_DrawText(dx + 6, dy + 4, @"NEW CANVAS SIZE (MAX 640X480)", UI_TEXT)

        Fb_DrawText(dx + 8, dy + 20, @"PRESETS:", UI_DIM)
        DrawButton(dx + 8,   dy + 31, 58, 14, @"160X120", 0, 0)
        DrawButton(dx + 71,  dy + 31, 58, 14, @"320X200", 0, 0)
        DrawButton(dx + 134, dy + 31, 58, 14, @"320X240", 0, 0)
        DrawButton(dx + 197, dy + 31, 58, 14, @"640X480", 0, 0)

        Fb_DrawText(dx + 8, dy + 57, @"WIDTH:", UI_DIM)
        Fb_FillRect(dx + 48, dy + 53, 56, 15, UI_DARK)
        Fb_DrawRect(dx + 48, dy + 53, 56, 15, IIf(NewSizeField = 0, UI_ACCENT, UI_BORDER))
        Fb_DrawText(dx + 53, dy + 57, Cast(ZString Ptr, @NewWBuf(0)), UI_TEXT)
        If NewSizeField = 0 Then Fb_FillRect(dx + 53 + (NewWLen * 6), dy + 56, 2, 9, UI_ACCENT)

        Fb_DrawText(dx + 122, dy + 57, @"HEIGHT:", UI_DIM)
        Fb_FillRect(dx + 168, dy + 53, 56, 15, UI_DARK)
        Fb_DrawRect(dx + 168, dy + 53, 56, 15, IIf(NewSizeField = 1, UI_ACCENT, UI_BORDER))
        Fb_DrawText(dx + 173, dy + 57, Cast(ZString Ptr, @NewHBuf(0)), UI_TEXT)
        If NewSizeField = 1 Then Fb_FillRect(dx + 173 + (NewHLen * 6), dy + 56, 2, 9, UI_ACCENT)

        Fb_DrawText(dx + 8, dy + 74, @"TAB:SWITCH FIELD  ENTER:CREATE", UI_DIM)

        DrawButton(dx + 132, dy + 90, 58, 15, @"CREATE", 1, 0)
        DrawButton(dx + 196, dy + 90, 58, 15, @"CANCEL", 0, 0)

    ElseIf ActiveDlg = DLG_COLOR_PICK Then
        Dim cellW As Integer = 12 : Dim cellH As Integer = 9
        Dim dw As Integer = 272 : Dim dh As Integer = 166
        If IsHiResUi() <> 0 Then
            cellW = 22 : cellH = 18
            dw = 468 : dh = 316
        End If
        Dim dx As Integer = (ScrW - dw) \ 2
        Dim dy As Integer = (ScrH - dh) \ 2
        Dim gx0 As Integer = dx + 8
        Dim gy0 As Integer = dy + 20

        Fb_FillRect(dx, dy, dw, dh, UI_BG)
        Fb_DrawRect(dx, dy, dw, dh, UI_ACCENT)
        Fb_FillRect(dx + 1, dy + 1, dw - 2, 14, UI_PANEL)
        Fb_DrawText(dx + 6, dy + 4, @"240-COLOR PICKER -> CUSTOM #", UI_TEXT)
        Fb_DrawUInt(dx + 174, dy + 4, CUInt(ActiveCustomSlot + 1), 1, UI_ACCENT)

        ' 16 cols x 15 rows = 240 drawing colors
        For cIdx As Integer = 0 To 239
            Dim gc As Integer = cIdx And 15
            Dim gr As Integer = cIdx Shr 4
            Dim sx As Integer = gx0 + (gc * cellW)
            Dim sy As Integer = gy0 + (gr * cellH)
            Fb_FillRect(sx, sy, cellW - 1, cellH - 1, CUByte(cIdx))
            If CUByte(cIdx) = PickerSelColor Then
                Fb_DrawRect(sx - 1, sy - 1, cellW + 1, cellH + 1, UI_WHITE)
                Fb_DrawRect(sx, sy, cellW - 1, cellH - 1, UI_BLACK)
            End If
        Next

        ' Right-side preview + RGB readout + buttons
        Dim px As Integer = gx0 + (16 * cellW) + 8
        Dim pw As Integer = (dx + dw) - px - 8
        Dim prevH As Integer = 34
        If IsHiResUi() <> 0 Then prevH = 64
        Fb_FillRect(px, gy0, pw, prevH, PickerSelColor)
        Fb_DrawRect(px, gy0, pw, prevH, UI_ACCENT)

        Dim iy As Integer = gy0 + prevH + 8
        Fb_DrawText(px, iy, @"IDX:", UI_DIM)
        Fb_DrawUInt(px + 26, iy, CUInt(PickerSelColor), 3, UI_TEXT)
        Fb_DrawText(px, iy + 12, @"R:", UI_DIM)
        Fb_DrawUInt(px + 16, iy + 12, CUInt(PalRgb(CInt(PickerSelColor) * 3)), 3, UI_TEXT)
        Fb_DrawText(px, iy + 22, @"G:", UI_DIM)
        Fb_DrawUInt(px + 16, iy + 22, CUInt(PalRgb(CInt(PickerSelColor) * 3 + 1)), 3, UI_TEXT)
        Fb_DrawText(px, iy + 32, @"B:", UI_DIM)
        Fb_DrawUInt(px + 16, iy + 32, CUInt(PalRgb(CInt(PickerSelColor) * 3 + 2)), 3, UI_TEXT)

        Dim btnH As Integer = 14
        If IsHiResUi() <> 0 Then btnH = 18
        DrawButton(px, dy + dh - (btnH * 2) - 14, pw, btnH, @"SET", 1, 0)
        DrawButton(px, dy + dh - btnH - 8, pw, btnH, @"CANCEL", 0, 0)
    End If
End Sub

Sub Cursor_Restore()
    If CurDrawn = 0 Then Exit Sub
    Dim k As Integer = 0
    For py As Integer = CurDrawY To CurDrawY + CurDrawH - 1
        Dim rowOff As Integer = py * ScrW
        For px As Integer = CurDrawX To CurDrawX + CurDrawW - 1
            FbBuf(rowOff + px) = CurSave(k)
            k += 1
        Next
    Next
    CurDrawn = 0
End Sub

Sub Cursor_Stamp()
    Dim bx0 As Integer = CurX - 5
    Dim by0 As Integer = CurY - 5
    Dim bx1 As Integer = CurX + 10
    Dim by1 As Integer = CurY + 10
    If bx0 < 0 Then bx0 = 0
    If by0 < 0 Then by0 = 0
    If bx1 >= ScrW Then bx1 = ScrW - 1
    If by1 >= ScrH Then by1 = ScrH - 1

    CurDrawX = bx0 : CurDrawY = by0
    CurDrawW = (bx1 - bx0) + 1
    CurDrawH = (by1 - by0) + 1
    Dim k As Integer = 0
    For py As Integer = by0 To by1
        Dim rowOff As Integer = py * ScrW
        For px As Integer = bx0 To bx1
            CurSave(k) = FbBuf(rowOff + px)
            k += 1
        Next
    Next
    CurDrawn = 1

    Dim cx As Integer = 0 : Dim cy As Integer = 0
    Dim overCanvas As Integer = 0
    If PreviewMode = 0 And OpenMenu = MENU_NONE And ActiveDlg = DLG_NONE Then
        If ScreenToCanvas(CurX, CurY, cx, cy, 0) <> 0 Then overCanvas = 1
    End If

    If overCanvas <> 0 Then
        For d As Integer = 2 To 4
            Fb_PutPx(CurX - d, CurY, UI_BLACK) : Fb_PutPx(CurX + d, CurY, UI_BLACK)
            Fb_PutPx(CurX, CurY - d, UI_BLACK) : Fb_PutPx(CurX, CurY + d, UI_BLACK)
        Next
        Fb_PutPx(CurX - 1, CurY, UI_WHITE) : Fb_PutPx(CurX + 1, CurY, UI_WHITE)
        Fb_PutPx(CurX, CurY - 1, UI_WHITE) : Fb_PutPx(CurX, CurY + 1, UI_WHITE)
        Fb_PutPx(CurX - 3, CurY, UI_WHITE) : Fb_PutPx(CurX + 3, CurY, UI_WHITE)
        Fb_PutPx(CurX, CurY - 3, UI_WHITE) : Fb_PutPx(CurX, CurY + 3, UI_WHITE)
    Else
        For i As Integer = 0 To 8
            Fb_PutPx(CurX, CurY + i, UI_BLACK)
            Fb_PutPx(CurX + i, CurY + i, UI_BLACK)
        Next
        For i As Integer = 1 To 7
            For j As Integer = 1 To i - 1
                Fb_PutPx(CurX + j, CurY + i, UI_WHITE)
            Next
        Next
        For j As Integer = 1 To 7
            Fb_PutPx(CurX + j, CurY + 7, UI_BLACK)
        Next
    End If
End Sub

Sub RenderCanvasViewport()
    Fb_FillRect(VpX, VpY, VpW, VpH, UI_WORKSPACE)

    Dim effZoom As Integer = ZoomLevel
    If PreviewMode <> 0 Then effZoom = 1

    Dim dispW As Integer = CanvasW * effZoom
    Dim dispH As Integer = CanvasH * effZoom
    ' Subtle frame border around the canvas when visible
    If DrawOffX > VpX Then Fb_FillRect(DrawOffX - 1, DrawOffY - 1, 1, dispH + 2, UI_BORDER)
    If DrawOffX + dispW < VpX + VpW Then Fb_FillRect(DrawOffX + dispW, DrawOffY - 1, 1, dispH + 2, UI_BORDER)
    If DrawOffY > VpY Then Fb_FillRect(DrawOffX - 1, DrawOffY - 1, dispW + 2, 1, UI_BORDER)
    If DrawOffY + dispH < VpY + VpH Then Fb_FillRect(DrawOffX - 1, DrawOffY + dispH, dispW + 2, 1, UI_BORDER)

    Dim xStart As Integer = 0
    If DrawOffX < VpX Then xStart = (VpX - DrawOffX) \ effZoom
    Dim xEnd As Integer = CanvasW - 1
    Dim maxVisX As Integer = ((VpX + VpW - 1) - DrawOffX) \ effZoom
    If maxVisX < xEnd Then xEnd = maxVisX

    Dim yStart As Integer = 0
    If DrawOffY < VpY Then yStart = (VpY - DrawOffY) \ effZoom
    Dim yEnd As Integer = CanvasH - 1
    Dim maxVisY As Integer = ((VpY + VpH - 1) - DrawOffY) \ effZoom
    If maxVisY < yEnd Then yEnd = maxVisY

    If xStart <= xEnd And yStart <= yEnd Then
        If effZoom = 1 Then
            For cy As Integer = yStart To yEnd
                Dim dstOff As Integer = ((DrawOffY + cy) * ScrW) + DrawOffX + xStart
                Dim srcOff As Integer = (cy * CanvasW) + xStart
                For k As Integer = 0 To (xEnd - xStart)
                    FbBuf(dstOff + k) = CanvasBuf(srcOff + k)
                Next
            Next
        Else
            For cy As Integer = yStart To yEnd
                Dim sy0 As Integer = DrawOffY + (cy * effZoom)
                Dim sy1 As Integer = sy0 + effZoom - 1
                If sy0 < VpY Then sy0 = VpY
                If sy1 >= VpY + VpH Then sy1 = VpY + VpH - 1
                Dim srcRow As Integer = cy * CanvasW
                For py As Integer = sy0 To sy1
                    Dim dstRow As Integer = py * ScrW
                    For cx As Integer = xStart To xEnd
                        Dim col As UByte = CanvasBuf(srcRow + cx)
                        Dim sx0 As Integer = DrawOffX + (cx * effZoom)
                        Dim sx1 As Integer = sx0 + effZoom - 1
                        If sx0 < VpX Then sx0 = VpX
                        If sx1 >= VpX + VpW Then sx1 = VpX + VpW - 1
                        For px As Integer = sx0 To sx1
                            FbBuf(dstRow + px) = col
                        Next
                    Next
                Next
            Next
        End If
    End If

    ' Live Rubber-Band Shape Preview (Shift-constrained when Shift is held)
    If PreviewMode = 0 And IsDrawing <> 0 And IsShapeTool(CurTool) <> 0 Then
        Dim tx As Integer = 0 : Dim ty As Integer = 0
        ScreenToCanvas(CurX, CurY, tx, ty, 1)
        ConstrainShapeEnd(CurTool, DrawStartX, DrawStartY, tx, ty)
        If CurTool = TOOL_LINE Then
            DrawLineTarget(DrawStartX, DrawStartY, tx, ty, CurColor, 0)
        ElseIf CurTool = TOOL_RECT Then
            DrawRectTarget(DrawStartX, DrawStartY, tx, ty, CurColor, 0)
        ElseIf CurTool = TOOL_OVAL Then
            DrawEllipseTarget(DrawStartX, DrawStartY, tx, ty, CurColor, 0)
        End If
    End If
End Sub

Sub RenderFrame()
    CurDrawn = 0
    ClampPan()
    RenderCanvasViewport()

    If PreviewMode = 0 Then
        RenderTopBar()
        RenderPaletteDock()
        RenderBottomBar()
        RenderPopupMenu()
        RenderDialog()
        Cursor_Stamp()
    End If

    BlitFull()
    NeedsRedraw = 0
End Sub

Sub UpdateCursorOnly()
    If PreviewMode <> 0 Then Exit Sub
    Dim oldY As Integer = CurDrawY
    Dim oldH As Integer = CurDrawH
    Cursor_Restore()

    Dim updBot As Integer = 0
    If StatusMsg(0) = 0 Then
        RenderBottomStatusArea()
        updBot = 1
    End If

    Cursor_Stamp()

    If GfxModeId = GFX_MODE_13H Then
        BlitFull()
    Else
        If oldH > 0 Then BlitBand(oldY, oldH)
        If CurDrawH > 0 Then BlitBand(CurDrawY, CurDrawH)
        If updBot <> 0 Then BlitBand(ScrH - BotBarH, BotBarH)
    End If
End Sub

' ============================================================================
' Input Handling (Mouse, Raw Shift Scancodes & Full Keyboard Parity)
' ============================================================================
Sub HandleLeftPress(ByVal mx As Integer, ByVal my As Integer)
    If PreviewMode <> 0 Then
        PreviewMode = 0
        ClampPan()
        NeedsRedraw = 1
        Exit Sub
    End If

    StatusMsg(0) = 0
    NeedsRedraw = 1

    ' 1. Active Modal Dialog Clicks
    If ActiveDlg = DLG_OPEN Then
        Dim dw As Integer = 236 : Dim dh As Integer = 140
        Dim dx As Integer = (ScrW - dw) \ 2 : Dim dy As Integer = (ScrH - dh) \ 2
        If mx >= dx + 8 And mx <= dx + 228 And my >= dy + 20 And my <= dy + 109 Then
            Dim row As Integer = (my - (dy + 20)) \ 11
            Dim fIdx As Integer = FileTop + row
            If fIdx >= 0 And fIdx < FileCount Then
                If fIdx = FileSel Then
                    ActiveDlg = DLG_NONE
                    LoadBmpFile(@DirEntries(FileSel).NameBuf(0))
                Else
                    FileSel = fIdx
                End If
            End If
            Exit Sub
        End If
        If mx >= dx + 114 And mx <= dx + 168 And my >= dy + 118 And my <= dy + 132 Then
            If FileCount > 0 Then
                ActiveDlg = DLG_NONE
                LoadBmpFile(@DirEntries(FileSel).NameBuf(0))
            End If
            Exit Sub
        End If
        If mx >= dx + 174 And mx <= dx + 228 And my >= dy + 118 And my <= dy + 132 Then
            ActiveDlg = DLG_NONE
            Exit Sub
        End If
        Exit Sub

    ElseIf ActiveDlg = DLG_SAVE Then
        Dim dw As Integer = 236 : Dim dh As Integer = 72
        Dim dx As Integer = (ScrW - dw) \ 2 : Dim dy As Integer = (ScrH - dh) \ 2
        If mx >= dx + 114 And mx <= dx + 168 And my >= dy + 48 And my <= dy + 62 Then
            CommitSaveAs() : Exit Sub
        End If
        If mx >= dx + 174 And mx <= dx + 228 And my >= dy + 48 And my <= dy + 62 Then
            ActiveDlg = DLG_NONE : Exit Sub
        End If
        Exit Sub

    ElseIf ActiveDlg = DLG_CONFIRM_NEW Then
        Dim dw As Integer = 236 : Dim dh As Integer = 72
        Dim dx As Integer = (ScrW - dw) \ 2 : Dim dy As Integer = (ScrH - dh) \ 2
        If mx >= dx + 114 And mx <= dx + 168 And my >= dy + 50 And my <= dy + 64 Then
            OpenNewSizeDialog() : Exit Sub
        End If
        If mx >= dx + 174 And mx <= dx + 228 And my >= dy + 50 And my <= dy + 64 Then
            ActiveDlg = DLG_NONE : Exit Sub
        End If
        Exit Sub

    ElseIf ActiveDlg = DLG_NEW_SIZE Then
        Dim dw As Integer = 264 : Dim dh As Integer = 114
        Dim dx As Integer = (ScrW - dw) \ 2 : Dim dy As Integer = (ScrH - dh) \ 2
        ' Preset buttons
        If my >= dy + 31 And my <= dy + 45 Then
            If mx >= dx + 8 And mx <= dx + 66 Then
                UIntToStrBuf(160, @NewWBuf(0), NewWLen) : UIntToStrBuf(120, @NewHBuf(0), NewHLen) : Exit Sub
            ElseIf mx >= dx + 71 And mx <= dx + 129 Then
                UIntToStrBuf(320, @NewWBuf(0), NewWLen) : UIntToStrBuf(200, @NewHBuf(0), NewHLen) : Exit Sub
            ElseIf mx >= dx + 134 And mx <= dx + 192 Then
                UIntToStrBuf(320, @NewWBuf(0), NewWLen) : UIntToStrBuf(240, @NewHBuf(0), NewHLen) : Exit Sub
            ElseIf mx >= dx + 197 And mx <= dx + 255 Then
                UIntToStrBuf(640, @NewWBuf(0), NewWLen) : UIntToStrBuf(480, @NewHBuf(0), NewHLen) : Exit Sub
            End If
        End If
        ' Width / Height input fields
        If my >= dy + 53 And my <= dy + 68 Then
            If mx >= dx + 48 And mx <= dx + 104 Then NewSizeField = 0 : Exit Sub
            If mx >= dx + 168 And mx <= dx + 224 Then NewSizeField = 1 : Exit Sub
        End If
        ' Create / Cancel buttons
        If my >= dy + 90 And my <= dy + 105 Then
            If mx >= dx + 132 And mx <= dx + 190 Then CommitNewSize() : Exit Sub
            If mx >= dx + 196 And mx <= dx + 254 Then ActiveDlg = DLG_NONE : Exit Sub
        End If
        Exit Sub

    ElseIf ActiveDlg = DLG_COLOR_PICK Then
        Dim cellW As Integer = 12 : Dim cellH As Integer = 9
        Dim dw As Integer = 272 : Dim dh As Integer = 166
        Dim btnH As Integer = 14
        If IsHiResUi() <> 0 Then
            cellW = 22 : cellH = 18
            dw = 468 : dh = 316
            btnH = 18
        End If
        Dim dx As Integer = (ScrW - dw) \ 2 : Dim dy As Integer = (ScrH - dh) \ 2
        Dim gx0 As Integer = dx + 8 : Dim gy0 As Integer = dy + 20
        Dim gridW As Integer = 16 * cellW : Dim gridH As Integer = 15 * cellH

        If mx >= gx0 And mx < gx0 + gridW And my >= gy0 And my < gy0 + gridH Then
            Dim gc As Integer = (mx - gx0) \ cellW
            Dim gr As Integer = (my - gy0) \ cellH
            Dim cIdx As Integer = (gr * 16) + gc
            If cIdx >= 0 And cIdx <= 239 Then
                If CUByte(cIdx) = PickerSelColor Then
                    CommitColorPick()
                Else
                    PickerSelColor = CUByte(cIdx)
                End If
            End If
            Exit Sub
        End If

        Dim px As Integer = gx0 + gridW + 8
        Dim pw As Integer = (dx + dw) - px - 8
        Dim setY As Integer = dy + dh - (btnH * 2) - 14
        Dim canY As Integer = dy + dh - btnH - 8
        If mx >= px And mx < px + pw Then
            If my >= setY And my < setY + btnH Then CommitColorPick() : Exit Sub
            If my >= canY And my < canY + btnH Then ActiveDlg = DLG_NONE : Exit Sub
        End If
        Exit Sub
    End If

    ' 2. Open Pop-Up Menu Clicks
    If OpenMenu <> MENU_NONE Then
        Dim cnt As Integer = MenuItemCount(OpenMenu)
        Dim bx As Integer = MenuBoxX(OpenMenu)
        Dim bw As Integer = MenuBoxW(OpenMenu)
        Dim rowH As Integer = 12
        If IsHiResUi() <> 0 Then rowH = 16
        Dim bh As Integer = (cnt * rowH) + 6
        Dim by As Integer = (ScrH - BotBarH) - bh
        If mx >= bx And mx < bx + bw And my >= by And my < by + bh Then
            Dim idx As Integer = (my - (by + 3)) \ rowH
            If idx >= 0 And idx < cnt Then
                ExecuteMenuItem(OpenMenu, idx)
                Exit Sub
            End If
        End If
    End If

    ' 3. Bottom Anchor Bar Clicks ([FILE] [EDIT] [VIEW])
    If my >= ScrH - BotBarH Then
        If IsHiResUi() <> 0 Then
            If mx >= 4 And mx < 52 Then
                If OpenMenu = MENU_FILE Then OpenMenu = MENU_NONE Else OpenMenu = MENU_FILE : MenuSel = 0
            ElseIf mx >= 56 And mx < 104 Then
                If OpenMenu = MENU_EDIT Then OpenMenu = MENU_NONE Else OpenMenu = MENU_EDIT : MenuSel = 0
            ElseIf mx >= 108 And mx < 156 Then
                If OpenMenu = MENU_VIEW Then OpenMenu = MENU_NONE Else OpenMenu = MENU_VIEW : MenuSel = 0
            Else
                OpenMenu = MENU_NONE
            End If
        Else
            If mx >= 2 And mx < 38 Then
                If OpenMenu = MENU_FILE Then OpenMenu = MENU_NONE Else OpenMenu = MENU_FILE : MenuSel = 0
            ElseIf mx >= 40 And mx < 76 Then
                If OpenMenu = MENU_EDIT Then OpenMenu = MENU_NONE Else OpenMenu = MENU_EDIT : MenuSel = 0
            ElseIf mx >= 78 And mx < 114 Then
                If OpenMenu = MENU_VIEW Then OpenMenu = MENU_NONE Else OpenMenu = MENU_VIEW : MenuSel = 0
            Else
                OpenMenu = MENU_NONE
            End If
        End If
        Exit Sub
    End If

    If OpenMenu <> MENU_NONE Then
        OpenMenu = MENU_NONE
        Exit Sub
    End If

    ' 4. Top Tool Bar Clicks
    If my < TopBarH Then
        If IsHiResUi() <> 0 Then
            If mx >= 4 And mx < 58 Then CurTool = TOOL_PENCIL : IsDrawing = 0
            If mx >= 62 And mx < 116 Then CurTool = TOOL_LINE : IsDrawing = 0
            If mx >= 120 And mx < 174 Then CurTool = TOOL_RECT : IsDrawing = 0
            If mx >= 178 And mx < 232 Then CurTool = TOOL_OVAL : IsDrawing = 0
            If mx >= 236 And mx < 290 Then CurTool = TOOL_FILL : IsDrawing = 0
            If mx >= 298 And mx < 346 Then Canvas_DoUndo()
            If mx >= 356 And mx < 380 Then SetZoomLevel(ZoomLevel \ 2)
            If mx >= 382 And mx < 414 Then CycleZoom()
            If mx >= 416 And mx < 440 Then SetZoomLevel(ZoomLevel * 2)
            If mx >= 450 And mx < 498 Then PreviewMode = 1 : ClampPan()
            If mx >= 504 And mx < 552 Then OpenColorPicker(ActiveCustomSlot)
        Else
            If mx >= 2 And mx < 37 Then CurTool = TOOL_PENCIL : IsDrawing = 0
            If mx >= 39 And mx < 74 Then CurTool = TOOL_LINE : IsDrawing = 0
            If mx >= 76 And mx < 111 Then CurTool = TOOL_RECT : IsDrawing = 0
            If mx >= 113 And mx < 148 Then CurTool = TOOL_OVAL : IsDrawing = 0
            If mx >= 150 And mx < 185 Then CurTool = TOOL_FILL : IsDrawing = 0
            If mx >= 189 And mx < 221 Then Canvas_DoUndo()
            If mx >= 224 And mx < 246 Then CycleZoom()
            If mx >= 249 And mx < 279 Then PreviewMode = 1 : ClampPan()
            If mx >= 282 And mx < 316 Then OpenColorPicker(ActiveCustomSlot)
        End If
        Exit Sub
    End If

    ' 5. Side Palette Dock Clicks (16 Base + 4 Custom + Pick Button)
    Dim dkX As Integer = DockOriginX()
    If mx >= dkX And mx < dkX + DockW Then
        If IsHiResUi() <> 0 Then
            Dim relX As Integer = mx - (dkX + 5)
            Dim relY As Integer = my - (TopBarH + 8)
            If relX >= 0 And relX < 56 And relY >= 0 And relY < 176 Then
                Dim col As Integer = relX \ 28
                Dim row As Integer = relY \ 22
                Dim cIdx As Integer = (row * 2) + col
                If cIdx >= 0 And cIdx <= 15 Then CurColor = CUByte(cIdx)
                Exit Sub
            End If
            Dim custY As Integer = my - (TopBarH + 202)
            If relX >= 0 And relX < 56 And custY >= 0 And custY < 48 Then
                Dim col As Integer = relX \ 28
                Dim row As Integer = custY \ 24
                Dim sIdx As Integer = (row * 2) + col
                If sIdx >= 0 And sIdx <= 3 Then
                    ActiveCustomSlot = sIdx
                    CurColor = CustomSwatch(sIdx)
                End If
                Exit Sub
            End If
            If mx >= dkX + 5 And mx < dkX + 59 And my >= TopBarH + 256 And my < TopBarH + 274 Then
                OpenColorPicker(ActiveCustomSlot)
                Exit Sub
            End If
            If mx >= dkX + 5 And mx < dkX + 59 And my >= TopBarH + 282 And my < TopBarH + 316 Then
                OpenColorPicker(ActiveCustomSlot)
                Exit Sub
            End If
        Else
            Dim relX As Integer = mx - (dkX + 2)
            Dim relY As Integer = my - (TopBarH + 3)
            If relX >= 0 And relX < 20 And relY >= 0 And relY < 112 Then
                Dim col As Integer = relX \ 10
                Dim row As Integer = relY \ 14
                Dim cIdx As Integer = (row * 2) + col
                If cIdx >= 0 And cIdx <= 15 Then CurColor = CUByte(cIdx)
                Exit Sub
            End If
            Dim custY As Integer = my - (TopBarH + 120)
            If relX >= 0 And relX < 20 And custY >= 0 And custY < 28 Then
                Dim col As Integer = relX \ 10
                Dim row As Integer = custY \ 14
                Dim sIdx As Integer = (row * 2) + col
                If sIdx >= 0 And sIdx <= 3 Then
                    ActiveCustomSlot = sIdx
                    CurColor = CustomSwatch(sIdx)
                End If
                Exit Sub
            End If
            If my >= TopBarH + 150 And my < TopBarH + 169 Then
                OpenColorPicker(ActiveCustomSlot)
                Exit Sub
            End If
        End If
        Exit Sub
    End If

    ' 6. Canvas Clicks
    Dim cx As Integer = 0 : Dim cy As Integer = 0
    If ScreenToCanvas(mx, my, cx, cy, 0) <> 0 Then
        If CurTool = TOOL_PENCIL Then
            Canvas_SaveUndo()
            Canvas_SetPx(cx, cy, CurColor)
            IsDrawing = 1
            LastDrawX = cx
            LastDrawY = cy
            DocDirty = 1
        ElseIf IsShapeTool(CurTool) <> 0 Then
            IsDrawing = 1
            DrawStartX = cx
            DrawStartY = cy
        ElseIf CurTool = TOOL_FILL Then
            Canvas_FloodFill(cx, cy, CurColor)
        End If
    End If
End Sub

Sub HandleRightPress(ByVal mx As Integer, ByVal my As Integer)
    If PreviewMode <> 0 Then
        PreviewMode = 0 : ClampPan() : NeedsRedraw = 1 : Exit Sub
    End If

    ' Right-clicking one of the 4 custom swatches opens the 240-color picker directly for that slot
    If OpenMenu = MENU_NONE And ActiveDlg = DLG_NONE Then
        Dim dkX As Integer = DockOriginX()
        If mx >= dkX And mx < dkX + DockW Then
            If IsHiResUi() <> 0 Then
                Dim relX As Integer = mx - (dkX + 5)
                Dim custY As Integer = my - (TopBarH + 202)
                If relX >= 0 And relX < 56 And custY >= 0 And custY < 48 Then
                    Dim sIdx As Integer = ((custY \ 24) * 2) + (relX \ 28)
                    If sIdx >= 0 And sIdx <= 3 Then
                        OpenColorPicker(sIdx)
                        Exit Sub
                    End If
                End If
            Else
                Dim relX As Integer = mx - (dkX + 2)
                Dim custY As Integer = my - (TopBarH + 120)
                If relX >= 0 And relX < 20 And custY >= 0 And custY < 28 Then
                    Dim sIdx As Integer = ((custY \ 14) * 2) + (relX \ 10)
                    If sIdx >= 0 And sIdx <= 3 Then
                        OpenColorPicker(sIdx)
                        Exit Sub
                    End If
                End If
            End If
        End If
    End If

    IsDrawing = 0
    OpenMenu = MENU_NONE
    ActiveDlg = DLG_NONE
    NeedsRedraw = 1
End Sub

Sub HandleLeftDrag(ByVal mx As Integer, ByVal my As Integer)
    If IsDrawing = 0 Then Exit Sub
    Dim cx As Integer = 0 : Dim cy As Integer = 0
    ScreenToCanvas(mx, my, cx, cy, 1)

    If CurTool = TOOL_PENCIL Then
        If cx <> LastDrawX Or cy <> LastDrawY Then
            DrawLineTarget(LastDrawX, LastDrawY, cx, cy, CurColor, 1)
            LastDrawX = cx
            LastDrawY = cy
            NeedsRedraw = 1
        End If
    ElseIf IsShapeTool(CurTool) <> 0 Then
        NeedsRedraw = 1
    End If
End Sub

Sub HandleLeftRelease(ByVal mx As Integer, ByVal my As Integer)
    If IsDrawing = 0 Then Exit Sub
    If IsShapeTool(CurTool) <> 0 Then
        Dim cx As Integer = 0 : Dim cy As Integer = 0
        ScreenToCanvas(mx, my, cx, cy, 1)
        ConstrainShapeEnd(CurTool, DrawStartX, DrawStartY, cx, cy)
        Canvas_SaveUndo()
        If CurTool = TOOL_LINE Then
            DrawLineTarget(DrawStartX, DrawStartY, cx, cy, CurColor, 1)
        ElseIf CurTool = TOOL_RECT Then
            DrawRectTarget(DrawStartX, DrawStartY, cx, cy, CurColor, 1)
        ElseIf CurTool = TOOL_OVAL Then
            DrawEllipseTarget(DrawStartX, DrawStartY, cx, cy, CurColor, 1)
        End If
        DocDirty = 1
    End If
    IsDrawing = 0
    NeedsRedraw = 1
End Sub

Sub HandleKey(ByVal k As UByte)
    If PreviewMode <> 0 Then
        If k = 9 Or k = 27 Or k = 32 Or k = 10 Then
            PreviewMode = 0 : ClampPan() : NeedsRedraw = 1
        ElseIf k = KEY_ARROW_LEFT Or k = 97 Or k = 65 Then
            PanX -= 16 : ClampPan() : NeedsRedraw = 1
        ElseIf k = KEY_ARROW_RIGHT Or k = 100 Or k = 68 Then
            PanX += 16 : ClampPan() : NeedsRedraw = 1
        ElseIf k = KEY_ARROW_UP Or k = 119 Or k = 87 Then
            PanY -= 16 : ClampPan() : NeedsRedraw = 1
        ElseIf k = KEY_ARROW_DOWN Or k = 115 Or k = 83 Then
            PanY += 16 : ClampPan() : NeedsRedraw = 1
        End If
        Exit Sub
    End If

    StatusMsg(0) = 0
    NeedsRedraw = 1

    ' 1. Modal Dialog Keyboard Controls
    If ActiveDlg = DLG_OPEN Then
        If k = 27 Then
            ActiveDlg = DLG_NONE
        ElseIf k = KEY_ARROW_UP Then
            If FileSel > 0 Then FileSel -= 1
            If FileSel < FileTop Then FileTop = FileSel
        ElseIf k = KEY_ARROW_DOWN Then
            If FileSel + 1 < FileCount Then FileSel += 1
            If FileSel >= FileTop + OPEN_VIS_ROWS Then FileTop = FileSel - OPEN_VIS_ROWS + 1
        ElseIf k = 10 Then
            If FileCount > 0 Then
                ActiveDlg = DLG_NONE
                LoadBmpFile(@DirEntries(FileSel).NameBuf(0))
            End If
        End If
        Exit Sub

    ElseIf ActiveDlg = DLG_SAVE Then
        If k = 27 Then
            ActiveDlg = DLG_NONE
        ElseIf k = 10 Then
            CommitSaveAs()
        ElseIf k = 8 Then
            If SaveInputLen > 0 Then
                SaveInputLen -= 1
                SaveInput(SaveInputLen) = 0
            End If
        ElseIf (k >= 48 And k <= 57) Or (k >= 65 And k <= 90) Or (k >= 97 And k <= 122) Or k = 46 Or k = 95 Or k = 45 Then
            If SaveInputLen < 20 Then
                SaveInput(SaveInputLen) = CharUpper(k)
                SaveInputLen += 1
                SaveInput(SaveInputLen) = 0
            End If
        End If
        Exit Sub

    ElseIf ActiveDlg = DLG_CONFIRM_NEW Then
        If k = 89 Or k = 121 Or k = 10 Then
            OpenNewSizeDialog()
        ElseIf k = 78 Or k = 110 Or k = 27 Then
            ActiveDlg = DLG_NONE
        End If
        Exit Sub

    ElseIf ActiveDlg = DLG_NEW_SIZE Then
        If k = 27 Then
            ActiveDlg = DLG_NONE
        ElseIf k = 10 Then
            CommitNewSize()
        ElseIf k = 9 Or k = KEY_ARROW_LEFT Or k = KEY_ARROW_RIGHT Then
            NewSizeField = NewSizeField Xor 1
        ElseIf k = 8 Then
            If NewSizeField = 0 Then
                If NewWLen > 0 Then NewWLen -= 1 : NewWBuf(NewWLen) = 0
            Else
                If NewHLen > 0 Then NewHLen -= 1 : NewHBuf(NewHLen) = 0
            End If
        ElseIf k >= 48 And k <= 57 Then
            If NewSizeField = 0 Then
                If NewWLen < 3 Then NewWBuf(NewWLen) = k : NewWLen += 1 : NewWBuf(NewWLen) = 0
            Else
                If NewHLen < 3 Then NewHBuf(NewHLen) = k : NewHLen += 1 : NewHBuf(NewHLen) = 0
            End If
        End If
        Exit Sub

    ElseIf ActiveDlg = DLG_COLOR_PICK Then
        Dim ci As Integer = CInt(PickerSelColor)
        If k = 27 Then
            ActiveDlg = DLG_NONE
        ElseIf k = 10 Or k = 32 Then
            CommitColorPick()
        ElseIf k = KEY_ARROW_LEFT Then
            If ci > 0 Then ci -= 1 Else ci = 239
            PickerSelColor = CUByte(ci)
        ElseIf k = KEY_ARROW_RIGHT Then
            If ci < 239 Then ci += 1 Else ci = 0
            PickerSelColor = CUByte(ci)
        ElseIf k = KEY_ARROW_UP Then
            ci -= 16 : If ci < 0 Then ci += 240
            PickerSelColor = CUByte(ci)
        ElseIf k = KEY_ARROW_DOWN Then
            ci += 16 : If ci >= 240 Then ci -= 240
            PickerSelColor = CUByte(ci)
        End If
        Exit Sub
    End If

    ' 2. Pop-Up Menu Keyboard Controls
    If OpenMenu <> MENU_NONE Then
        Dim cnt As Integer = MenuItemCount(OpenMenu)
        If k = 27 Then
            OpenMenu = MENU_NONE
        ElseIf k = KEY_ARROW_UP Then
            MenuSel = (MenuSel + cnt - 1) Mod cnt
        ElseIf k = KEY_ARROW_DOWN Then
            MenuSel = (MenuSel + 1) Mod cnt
        ElseIf k = KEY_ARROW_LEFT Then
            OpenMenu -= 1
            If OpenMenu < MENU_FILE Then OpenMenu = MENU_VIEW
            MenuSel = 0
        ElseIf k = KEY_ARROW_RIGHT Then
            OpenMenu += 1
            If OpenMenu > MENU_VIEW Then OpenMenu = MENU_FILE
            MenuSel = 0
        ElseIf k = 10 Then
            ExecuteMenuItem(OpenMenu, MenuSel)
        End If
        Exit Sub
    End If

    ' 3. Main Canvas Keyboard Controls & Shortcuts
    If k = 27 Then ' Esc: cancel active shape drag
        If IsDrawing <> 0 Then IsDrawing = 0
    ElseIf k = 9 Then ' Tab: toggle Full-Size Preview
        PreviewMode = 1 : ClampPan()
    ElseIf k = 113 Or k = 81 Then ' Q: quit
        Running = 0
    ElseIf k = 102 Or k = 70 Then ' F: File menu
        OpenMenu = MENU_FILE : MenuSel = 0
    ElseIf k = 101 Or k = 69 Then ' E: Edit menu
        OpenMenu = MENU_EDIT : MenuSel = 0
    ElseIf k = 118 Or k = 86 Then ' V: View menu
        OpenMenu = MENU_VIEW : MenuSel = 0
    ElseIf k = 49 Then ' 1: Pencil
        CurTool = TOOL_PENCIL : IsDrawing = 0
    ElseIf k = 50 Then ' 2: Line
        CurTool = TOOL_LINE : IsDrawing = 0
    ElseIf k = 51 Then ' 3: Rectangle
        CurTool = TOOL_RECT : IsDrawing = 0
    ElseIf k = 52 Then ' 4: Oval / Ellipse
        CurTool = TOOL_OVAL : IsDrawing = 0
    ElseIf k = 53 Then ' 5: Fill
        CurTool = TOOL_FILL : IsDrawing = 0
    ElseIf k = 122 Or k = 90 Or k = 117 Or k = 85 Then ' Z / U: Undo
        Canvas_DoUndo()
    ElseIf k = 99 Or k = 67 Then ' C: Open 240-color picker
        OpenColorPicker(ActiveCustomSlot)
    ElseIf k = 112 Or k = 80 Then ' P: Toggle Palette Dock Side
        ExecuteMenuItem(MENU_VIEW, 3)
    ElseIf k = 45 Or k = 91 Then ' - or [: Zoom Out
        SetZoomLevel(ZoomLevel \ 2)
    ElseIf k = 61 Or k = 43 Or k = 93 Then ' = / + / ]: Zoom In
        SetZoomLevel(ZoomLevel * 2)
    ElseIf k = 119 Or k = 87 Then ' W: Pan Up
        PanY -= 16 : ClampPan()
    ElseIf k = 115 Or k = 83 Then ' S: Pan Down
        PanY += 16 : ClampPan()
    ElseIf k = 97 Or k = 65 Then ' A: Pan Left
        PanX -= 16 : ClampPan()
    ElseIf k = 100 Or k = 68 Then ' D: Pan Right
        PanX += 16 : ClampPan()
    ElseIf k = KEY_HOME Then ' Home: Center Canvas
        PanX = 0 : PanY = 0 : ClampPan()
    ElseIf k = 44 Then ' ,: Prev Color
        If CurColor > 0 Then CurColor -= 1 Else CurColor = 15
    ElseIf k = 46 Then ' .: Next Color
        If CurColor < 15 Then CurColor += 1 Else CurColor = 0
    ElseIf k = KEY_ARROW_LEFT Then
        CurX -= KeyStep : If CurX < 0 Then CurX = 0
        If IsDrawing <> 0 Then HandleLeftDrag(CurX, CurY)
    ElseIf k = KEY_ARROW_RIGHT Then
        CurX += KeyStep : If CurX >= ScrW Then CurX = ScrW - 1
        If IsDrawing <> 0 Then HandleLeftDrag(CurX, CurY)
    ElseIf k = KEY_ARROW_UP Then
        CurY -= KeyStep : If CurY < 0 Then CurY = 0
        If IsDrawing <> 0 Then HandleLeftDrag(CurX, CurY)
    ElseIf k = KEY_ARROW_DOWN Then
        CurY += KeyStep : If CurY >= ScrH Then CurY = ScrH - 1
        If IsDrawing <> 0 Then HandleLeftDrag(CurX, CurY)
    ElseIf k = 32 Or k = 10 Then ' Space / Enter: click/plot/shape-toggle at cursor
        If IsShapeTool(CurTool) <> 0 And IsDrawing <> 0 Then
            HandleLeftRelease(CurX, CurY)
        Else
            HandleLeftPress(CurX, CurY)
            If CurTool = TOOL_PENCIL Then IsDrawing = 0
        End If
    End If
End Sub

Function PollScancodes() As Integer
    Dim changed As Integer = 0
    Do
        Dim ev As UInteger = CUInt(hxp_syscall3(SYS_GET_SCANCODE, 0, 0, 0))
        If ev = 0 Then Exit Do
        Dim code As UInteger = ev And &h7F
        Dim isRel As Integer = IIf((ev And &h80) <> 0, 1, 0)
        Dim isExt As Integer = IIf((ev And &h100) <> 0, 1, 0)
        If isExt = 0 Then
            Dim prevShift As Integer = ShiftHeld
            If code = &h2A Then ShiftL = IIf(isRel <> 0, 0, 1)
            If code = &h36 Then ShiftR = IIf(isRel <> 0, 0, 1)
            ShiftHeld = IIf((ShiftL <> 0) Or (ShiftR <> 0), 1, 0)
            If ShiftHeld <> prevShift Then
                changed = 1
                NeedsRedraw = 1
            End If
        End If
    Loop
    Return changed
End Function

' ============================================================================
' Entry Point
' ============================================================================
Sub hxp_main cdecl Alias "hxp_main" ()
    InitPalette256()

    ' Auto-select highest supported 8-bit mode: 1024x768 -> 800x600 -> Mode 13h
    If TrySetVideoMode(GFX_MODE_1024X768) = 0 Then
        If TrySetVideoMode(GFX_MODE_800X600) = 0 Then
            If TrySetVideoMode(GFX_MODE_13H) = 0 Then
                hxp_syscall3(SYS_EXIT, 1, 0, 0)
                Exit Sub
            End If
        End If
    End If

    ' Default 4 custom color swatches (Coral, Teal, Lavender, Warm Gold)
    CustomSwatch(0) = 203 ' Warm Coral
    CustomSwatch(1) = 44  ' Deep Teal
    CustomSwatch(2) = 147 ' Soft Lavender
    CustomSwatch(3) = 215 ' Goldenrod
    ActiveCustomSlot = 0
    PickerSelColor = CustomSwatch(0)

    CanvasW = DEF_CANVAS_W
    CanvasH = DEF_CANVAS_H
    UndoW = CanvasW
    UndoH = CanvasH
    ZoomLevel = 1
    PanX = 0 : PanY = 0
    PreviewMode = 0

    CurTool = TOOL_PENCIL
    CurColor = 0
    DockOnLeft = 0
    HasUndo = 0
    DocDirty = 0
    Running = 1
    KeyStep = 4
    ShiftL = 0 : ShiftR = 0 : ShiftHeld = 0
    CurX = ScrW \ 2
    CurY = ScrH \ 2
    PrevButtons = 0
    IsDrawing = 0
    OpenMenu = MENU_NONE
    ActiveDlg = DLG_NONE
    CurFileName(0) = 0
    StatusMsg(0) = 0

    ClampPan()
    Canvas_Clear(15, 0)

    ' Optional startup filename argument (e.g. RUN UTILITY:CANVAS.HXP TEST.BMP)
    Dim aLen As Integer = hxp_syscall3(SYS_GET_ARGS, Cast(UInteger, @ArgBuf(0)), 63, 0)
    If aLen > 0 Then
        If aLen > 6 And ArgBuf(5) = 58 Then
            LoadBmpFile(@ArgBuf(6))
        Else
            LoadBmpFile(@ArgBuf(0))
        End If
    End If

    NeedsRedraw = 1
    RenderFrame()

    Dim ms As HxpMouseState
    While Running <> 0
        Dim hadEvent As Integer = 0
        Dim mouseMovedOnly As Integer = 0

        ' 0. Poll raw scancodes for live Shift-lock state
        If PollScancodes() <> 0 Then hadEvent = 1

        ' 1. Poll Unified Mouse (PS/2, Serial, USB) via raw pixel deltas
        If hxp_syscall3(SYS_GET_MOUSE, Cast(UInteger, @ms), 0, 0) > 0 Then
            If ms.DX <> 0 Or ms.DY <> 0 Then
                CurX += ms.DX
                CurY += ms.DY
                If CurX < 0 Then CurX = 0
                If CurX >= ScrW Then CurX = ScrW - 1
                If CurY < 0 Then CurY = 0
                If CurY >= ScrH Then CurY = ScrH - 1
                If (ms.Buttons And 1) <> 0 And IsDrawing <> 0 Then
                    HandleLeftDrag(CurX, CurY)
                Else
                    mouseMovedOnly = 1
                End If
                hadEvent = 1
            End If

            Dim leftNow As UInteger = ms.Buttons And 1
            Dim leftPrev As UInteger = PrevButtons And 1
            Dim rightNow As UInteger = ms.Buttons And 2
            Dim rightPrev As UInteger = PrevButtons And 2

            If leftNow <> 0 And leftPrev = 0 Then
                HandleLeftPress(CurX, CurY)
                hadEvent = 1
            ElseIf leftNow = 0 And leftPrev <> 0 Then
                HandleLeftRelease(CurX, CurY)
                hadEvent = 1
            End If

            If rightNow <> 0 And rightPrev = 0 Then
                HandleRightPress(CurX, CurY)
                hadEvent = 1
            End If

            PrevButtons = ms.Buttons
        End If

        ' 2. Poll Keyboard (full backup for every UI & drawing action)
        Dim k As UByte = CUByte(hxp_syscall3(SYS_GET_KEY, 0, 0, 0) And &hFF)
        If k <> 0 Then
            HandleKey(k)
            hadEvent = 1
        End If

        If NeedsRedraw <> 0 Then
            RenderFrame()
        ElseIf mouseMovedOnly <> 0 Then
            UpdateCursorOnly()
        ElseIf hadEvent = 0 Then
            hxp_syscall3(SYS_YIELD, 0, 0, 0)
        End If
    Wend

    hxp_syscall3(SYS_GFX_SET_MODE, 0, 0, 0)
    hxp_syscall3(SYS_EXIT, 0, 0, 0)
End Sub
