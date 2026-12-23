' ============================================================================
' UTILITY:WEATHER.HXP - Home Graphical Weather Dashboard (v1.7 ABI)
' Freestanding 32-bit FreeBASIC (Zero libc, Zero libfb, Zero Float, Pure INT 0x80)
' Display: SYS_GFX_SET_MODE(3) -> VBE 800x600x8 (LFB or Banked 0xA0000)
' API: Open-Meteo Forecast (Past 7d + Today + Next 4d) & Geocoding over HTTP/1.0
' ============================================================================

#define SCR_W              800
#define SCR_H              600
#define TOP_BAR_H          28
#define BOT_BAR_H          24

' INT 0x80 Syscall Numbers (HXP Spec v1.7)
#define SYS_EXIT           0
#define SYS_PRINT          1
#define SYS_GET_TICKS      4
#define SYS_GET_KEY        5
#define SYS_YIELD          6
#define SYS_TCP_OPEN       25
#define SYS_TCP_SEND       26
#define SYS_TCP_RECV       27
#define SYS_TCP_CLOSE      28
#define SYS_DNS_RESOLVE    29
#define SYS_GET_MOUSE      39
#define SYS_GFX_SET_MODE   44
#define SYS_GFX_BLIT       45
#define SYS_GFX_PALETTE    46

' Extended Navigation Keys (SYS_GET_KEY)
#define KEY_UP             &h83
#define KEY_DOWN           &h84
#define KEY_LEFT           &h85
#define KEY_RIGHT          &h86

' Palette Indices (0..31)
#define COL_BG             0    ' Deep slate background
#define COL_BAR            1    ' Top/Bottom anchor bar
#define COL_PANEL          2    ' Card fill
#define COL_PANEL_HI       3    ' Selected card fill
#define COL_BORDER         4    ' Subtle border
#define COL_HILITE         5    ' Active blue highlight
#define COL_CYAN           6    ' Accent cyan
#define COL_WHITE          7    ' Primary text
#define COL_MUTED          8    ' Secondary text
#define COL_DARK           9    ' Drop shadow / dark outline
#define COL_SUN            10   ' Bright sun gold
#define COL_SUN_ORG        11   ' Sun rim / warm orange
#define COL_CLOUD_LT       12   ' Bright cumulus white-gray
#define COL_CLOUD_MD       13   ' Mid gray cloud
#define COL_CLOUD_DK       14   ' Dark storm / overcast cloud
#define COL_RAIN           15   ' Rain sky blue
#define COL_ICE            16   ' Freezing rain / hail ice cyan
#define COL_SNOW           17   ' Pure snow white
#define COL_BOLT           18   ' Lightning bright yellow
#define COL_DUST_LT        19   ' Light desert dust tan
#define COL_DUST_DK        20   ' Dark haboob ochre
#define COL_HAZE           21   ' Soft warm haze band
#define COL_WIND           22   ' Crisp wind streamline
#define COL_PAST_BAR       23   ' Past 7d chart bar (indigo)
#define COL_TODAY_BAR      24   ' Today chart bar (gold)
#define COL_FCST_BAR       25   ' Forecast chart bar (teal)
#define COL_OK             26   ' Status OK green
#define COL_WARN           27   ' Status Warn / Error amber

' Weather Icon / Condition IDs (12 Distinct Graphics)
#define WX_CLEAR           0
#define WX_PARTLY          1
#define WX_CLOUDY          2
#define WX_OVERCAST        3
#define WX_HAZY            4
#define WX_DUST            5
#define WX_WINDY           6
#define WX_RAIN            7
#define WX_FREEZING        8
#define WX_SNOW            9
#define WX_TSTORM          10
#define WX_HAIL            11

' Menus & Modals
#define MENU_NONE          0
#define MENU_LOC           1
#define MENU_VIEW          2
#define MENU_APP           3

#define MODAL_NONE         0
#define MODAL_SEARCH       1
#define MODAL_GALLERY      2
#define MODAL_ABOUT        3

#define DAY_COUNT          12   ' 0..6 = Past 7d, 7 = Today, 8..11 = Next 4d
#define HTTP_BUF_MAX       16384
#define MAX_GEO_RES        5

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

Type DailyWeather Field = 1
    DateStr(0 To 11) As UByte   ' "YYYY-MM-DD"
    WmoCode          As Integer
    WxType           As UByte
    Pad0             As UByte
    Pad1             As UShort
    MaxTemp10        As Integer ' Tenths of deg F (e.g. 784 = 78.4 F)
    MinTemp10        As Integer
    Precip100        As Integer ' Hundredths of inch
    WindMax10        As Integer ' Tenths of mph
End Type

Type GeoResult Field = 1
    Label(0 To 47)   As UByte
    LatStr(0 To 15)  As UByte
    LonStr(0 To 15)  As UByte
End Type

' ============================================================================
' Built-In 5x7 Core ASCII Bitmap Font (Chars 32..126)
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

' 32-Color Weather + Home Chrome Palette (R,G,B triplets, 8-bit)
Dim Shared PalRgb(0 To 95) As UByte = { _
    &h14,&h1B,&h24, _ ' 0  COL_BG
    &h0E,&h14,&h1C, _ ' 1  COL_BAR
    &h1E,&h28,&h36, _ ' 2  COL_PANEL
    &h28,&h37,&h4C, _ ' 3  COL_PANEL_HI
    &h36,&h47,&h5E, _ ' 4  COL_BORDER
    &h25,&h63,&hEB, _ ' 5  COL_HILITE
    &h22,&hD3,&hEE, _ ' 6  COL_CYAN
    &hF8,&hFA,&hFC, _ ' 7  COL_WHITE
    &h94,&hA3,&hB8, _ ' 8  COL_MUTED
    &h08,&h0C,&h12, _ ' 9  COL_DARK
    &hFD,&hE0,&h47, _ ' 10 COL_SUN
    &hF9,&h73,&h16, _ ' 11 COL_SUN_ORG
    &hE2,&hE8,&hF0, _ ' 12 COL_CLOUD_LT
    &h94,&hA3,&hB8, _ ' 13 COL_CLOUD_MD
    &h47,&h55,&h69, _ ' 14 COL_CLOUD_DK
    &h38,&hBD,&hF8, _ ' 15 COL_RAIN
    &hA5,&hF3,&hFC, _ ' 16 COL_ICE
    &hFF,&hFF,&hFF, _ ' 17 COL_SNOW
    &hFA,&hCC,&h15, _ ' 18 COL_BOLT
    &hD9,&hA0,&h66, _ ' 19 COL_DUST_LT
    &h9A,&h62,&h2A, _ ' 20 COL_DUST_DK
    &hC8,&hC2,&hA8, _ ' 21 COL_HAZE
    &hBA,&hE6,&hFD, _ ' 22 COL_WIND
    &h63,&h66,&hF1, _ ' 23 COL_PAST_BAR
    &hF5,&h9E,&h0B, _ ' 24 COL_TODAY_BAR
    &h14,&hB8,&hA6, _ ' 25 COL_FCST_BAR
    &h22,&hC5,&h5E, _ ' 26 COL_OK
    &hF5,&h9E,&h0B, _ ' 27 COL_WARN
    &h00,&h00,&h00, _ ' 28 spare
    &h00,&h00,&h00, _ ' 29 spare
    &h00,&h00,&h00, _ ' 30 spare
    &h00,&h00,&h00  _ ' 31 spare
}

' ============================================================================
' Global Buffers (.bss - 0 bytes on disk)
' ============================================================================
Dim Shared Fb(0 To (SCR_W * SCR_H) - 1) As UByte
Dim Shared BackFb(0 To (SCR_W * SCR_H) - 1) As UByte

Dim Shared HttpBuf(0 To HTTP_BUF_MAX - 1) As UByte
Dim Shared ReqBuf(0 To 767) As UByte
Dim Shared RxChunk(0 To 1023) As UByte

' Active Location & Weather Data
Dim Shared LocName(0 To 47) As UByte
Dim Shared LocLat(0 To 15) As UByte
Dim Shared LocLon(0 To 15) As UByte

Dim Shared HasData As UByte
Dim Shared UseCelsius As UByte
Dim Shared CurTemp10 As Integer
Dim Shared CurFeels10 As Integer
Dim Shared CurHumid As Integer
Dim Shared CurWind10 As Integer
Dim Shared CurGust10 As Integer
Dim Shared CurCloud As Integer
Dim Shared CurWmo As Integer
Dim Shared CurWxType As UByte

Dim Shared Days(0 To DAY_COUNT - 1) As DailyWeather
Dim Shared SelectedDay As Integer

' Search Modal State
Dim Shared SearchBuf(0 To 31) As UByte
Dim Shared SearchLen As Integer
Dim Shared GeoList(0 To MAX_GEO_RES - 1) As GeoResult
Dim Shared GeoCount As Integer
Dim Shared GeoSel As Integer

' UI / Mouse / Menu State
Dim Shared MouseX As Integer
Dim Shared MouseY As Integer
Dim Shared PrevMouseY As Integer
Dim Shared PrevButtons As UInteger
Dim Shared ActiveMenu As UByte
Dim Shared MenuSel As Integer
Dim Shared ActiveModal As UByte
Dim Shared StatusMsg(0 To 63) As UByte
Dim Shared StatusCol As UByte
Dim Shared NeedsRedraw As UByte
Dim Shared AppQuit As UByte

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

Function SysGetMouse(ByVal ms As HxpMouseState Ptr) As Integer
    Return hxp_syscall3(SYS_GET_MOUSE, Cast(UInteger, ms), 0, 0)
End Function

Function SysGfxSetMode(ByVal mode As UInteger) As Integer
    Return hxp_syscall3(SYS_GFX_SET_MODE, mode, 0, 0)
End Function

Sub SysGfxPalette(ByVal startIdx As UInteger, ByVal cnt As UInteger, ByVal rgbPtr As UByte Ptr)
    hxp_syscall3(SYS_GFX_PALETTE, startIdx, cnt, Cast(UInteger, rgbPtr))
End Sub

Sub SysGfxBlitBand(ByVal yStart As Integer, ByVal yCount As Integer)
    Dim flags As UInteger = 0
    If yCount > 0 Then
        If yStart < 0 Then yStart = 0
        If yStart + yCount > SCR_H Then yCount = SCR_H - yStart
        If yCount > 0 Then
            flags = (CUInt(yStart) Shl 8) Or (CUInt(yCount) Shl 20)
        End If
    End If
    hxp_syscall3(SYS_GFX_BLIT, Cast(UInteger, @Fb(0)), flags, 0)
End Sub

' ============================================================================
' Freestanding String & Integer Helpers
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
        StrAppendChar(dst, 45, maxLen) ' '-'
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

Sub StrAppendUrlEnc(ByVal dst As UByte Ptr, ByVal src As UByte Ptr, ByVal maxLen As Integer)
    Dim i As Integer = 0
    While src[i] <> 0
        Dim c As UByte = src[i]
        If c = 32 Then
            StrAppendZ(dst, @"%20", maxLen)
        ElseIf c = 44 Then
            StrAppendZ(dst, @"%2C", maxLen)
        ElseIf (c >= 48 And c <= 57) Or (c >= 65 And c <= 90) Or (c >= 97 And c <= 122) Or c = 45 Or c = 46 Or c = 95 Then
            StrAppendChar(dst, c, maxLen)
        End If
        i += 1
    Wend
End Sub

Function FindSubstr(ByVal hay As UByte Ptr, ByVal startPos As Integer, ByVal hayLen As Integer, ByVal needle As ZString Ptr) As Integer
    Dim np As UByte Ptr = Cast(UByte Ptr, needle)
    Dim nLen As Integer = StrLenZ(np)
    If nLen <= 0 Or startPos < 0 Then Return -1
    Dim lastPos As Integer = hayLen - nLen
    For i As Integer = startPos To lastPos
        Dim ok As Integer = 1
        For j As Integer = 0 To nLen - 1
            If hay[i + j] <> np[j] Then
                ok = 0
                Exit For
            End If
        Next
        If ok <> 0 Then Return i
    Next
    Return -1
End Function

Sub SetStatus(ByVal msg As ZString Ptr, ByVal col As UByte)
    StrCopyZ(@StatusMsg(0), msg, 64)
    StatusCol = col
End Sub

' Day-of-week lookup table (Sakamoto's algorithm, pure integer)
Dim Shared DowTable(0 To 11) As UByte = { 0, 3, 2, 5, 0, 3, 5, 1, 4, 6, 2, 4 }

Function DayOfWeekFromIso(ByVal iso As UByte Ptr) As Integer
    If iso[0] < 48 Or iso[4] <> 45 Or iso[7] <> 45 Then Return 0
    Dim y As Integer = (CInt(iso[0] - 48) * 1000) + (CInt(iso[1] - 48) * 100) + (CInt(iso[2] - 48) * 10) + CInt(iso[3] - 48)
    Dim m As Integer = (CInt(iso[5] - 48) * 10) + CInt(iso[6] - 48)
    Dim d As Integer = (CInt(iso[8] - 48) * 10) + CInt(iso[9] - 48)
    If m < 1 Or m > 12 Then Return 0
    If m < 3 Then y -= 1
    Return (y + (y \ 4) - (y \ 100) + (y \ 400) + CInt(DowTable(m - 1)) + d) Mod 7
End Function

Function DowNameFull(ByVal dow As Integer) As ZString Ptr
    If dow = 0 Then Return @"Sunday"
    If dow = 1 Then Return @"Monday"
    If dow = 2 Then Return @"Tuesday"
    If dow = 3 Then Return @"Wednesday"
    If dow = 4 Then Return @"Thursday"
    If dow = 5 Then Return @"Friday"
    If dow = 6 Then Return @"Saturday"
    Return @""
End Function

Function DowNameShort(ByVal dow As Integer) As ZString Ptr
    If dow = 0 Then Return @"Sun"
    If dow = 1 Then Return @"Mon"
    If dow = 2 Then Return @"Tue"
    If dow = 3 Then Return @"Wed"
    If dow = 4 Then Return @"Thu"
    If dow = 5 Then Return @"Fri"
    If dow = 6 Then Return @"Sat"
    Return @""
End Function

' Convert stored tenths-of-F into rounded whole display degrees (F or C)
Function DisplayTempWhole(ByVal tempF10 As Integer) As Integer
    Dim t10 As Integer = tempF10
    If UseCelsius <> 0 Then
        t10 = ((tempF10 - 320) * 5) \ 9
    End If
    If t10 >= 0 Then Return (t10 + 5) \ 10
    Return (t10 - 5) \ 10
End Function

' ============================================================================
' Weather Code Classification & Labels
' ============================================================================
Function ClassifyWeather(ByVal wmo As Integer, ByVal wind10 As Integer, ByVal gust10 As Integer, ByVal humid As Integer) As UByte
    ' Hail / Severe Thunderstorm
    If wmo = 96 Or wmo = 99 Then Return WX_HAIL
    ' Thunderstorm
    If wmo = 95 Then Return WX_TSTORM
    ' Freezing Drizzle / Freezing Rain
    If wmo = 56 Or wmo = 57 Or wmo = 66 Or wmo = 67 Then Return WX_FREEZING
    ' Snow / Snow Grains / Snow Showers
    If wmo = 71 Or wmo = 73 Or wmo = 75 Or wmo = 77 Or wmo = 85 Or wmo = 86 Then Return WX_SNOW
    ' Rain / Drizzle / Showers
    If wmo = 51 Or wmo = 53 Or wmo = 55 Or wmo = 61 Or wmo = 63 Or wmo = 65 Or wmo = 80 Or wmo = 81 Or wmo = 82 Then Return WX_RAIN
    ' Dust / Sandstorm (WMO dust codes or dry desert high-wind blowing dust)
    If (wmo >= 6 And wmo <= 9) Or (wmo >= 30 And wmo <= 35) Then Return WX_DUST
    If humid >= 0 And humid <= 18 And (wind10 >= 300 Or gust10 >= 400) Then Return WX_DUST
    ' High Winds on dry days
    If wind10 >= 220 Or gust10 >= 320 Then Return WX_WINDY
    ' Fog / Haze
    If wmo = 4 Or wmo = 5 Or wmo = 45 Or wmo = 48 Then Return WX_HAZY
    ' Overcast
    If wmo = 3 Then Return WX_OVERCAST
    ' Cloudy
    If wmo = 2 Then Return WX_CLOUDY
    ' Partly Cloudy
    If wmo = 1 Then Return WX_PARTLY
    ' Clear
    Return WX_CLEAR
End Function

Function WeatherLabel(ByVal wx As UByte) As ZString Ptr
    If wx = WX_CLEAR    Then Return @"CLEAR SKY"
    If wx = WX_PARTLY   Then Return @"PARTLY CLOUDY"
    If wx = WX_CLOUDY   Then Return @"CLOUDY"
    If wx = WX_OVERCAST Then Return @"OVERCAST"
    If wx = WX_HAZY     Then Return @"HAZY / FOG"
    If wx = WX_DUST     Then Return @"BLOWING DUST"
    If wx = WX_WINDY    Then Return @"WINDY"
    If wx = WX_RAIN     Then Return @"RAIN SHOWERS"
    If wx = WX_FREEZING Then Return @"FREEZING RAIN"
    If wx = WX_SNOW     Then Return @"SNOWFALL"
    If wx = WX_TSTORM   Then Return @"THUNDERSTORM"
    If wx = WX_HAIL     Then Return @"HAIL STORM"
    Return @"UNKNOWN"
End Function

' ============================================================================
' 8-Bit Indexed Framebuffer Primitives (800x600)
' ============================================================================
Sub PutPx(ByVal x As Integer, ByVal y As Integer, ByVal col As UByte)
    If x >= 0 And x < SCR_W And y >= 0 And y < SCR_H Then
        Fb((y * SCR_W) + x) = col
    End If
End Sub

Sub FillRect(ByVal x As Integer, ByVal y As Integer, ByVal w As Integer, ByVal h As Integer, ByVal col As UByte)
    Dim x0 As Integer = x
    Dim y0 As Integer = y
    Dim x1 As Integer = x + w - 1
    Dim y1 As Integer = y + h - 1
    If x0 < 0 Then x0 = 0
    If y0 < 0 Then y0 = 0
    If x1 >= SCR_W Then x1 = SCR_W - 1
    If y1 >= SCR_H Then y1 = SCR_H - 1
    If x0 > x1 Or y0 > y1 Then Exit Sub
    For py As Integer = y0 To y1
        Dim rowOff As Integer = py * SCR_W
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

Sub FillCircle(ByVal cx As Integer, ByVal cy As Integer, ByVal r As Integer, ByVal col As UByte)
    Dim r2 As Integer = r * r
    For dy As Integer = -r To r
        For dx As Integer = -r To r
            If (dx * dx) + (dy * dy) <= r2 Then
                PutPx(cx + dx, cy + dy, col)
            End If
        Next
    Next
End Sub

Sub DrawLine(ByVal x0 As Integer, ByVal y0 As Integer, ByVal x1 As Integer, ByVal y1 As Integer, ByVal col As UByte, ByVal thick As Integer)
    Dim dx As Integer = x1 - x0
    Dim dy As Integer = y1 - y0
    Dim sx As Integer = 1
    Dim sy As Integer = 1
    If dx < 0 Then dx = -dx : sx = -1
    If dy < 0 Then dy = -dy : sy = -1
    Dim errVal As Integer = dx - dy
    Dim cx As Integer = x0
    Dim cy As Integer = y0
    Do
        If thick <= 1 Then
            PutPx(cx, cy, col)
        Else
            FillRect(cx, cy, thick, thick, col)
        End If
        If cx = x1 And cy = y1 Then Exit Do
        Dim e2 As Integer = errVal * 2
        If e2 > -dy Then
            errVal -= dy
            cx += sx
        End If
        If e2 < dx Then
            errVal += dx
            cy += sy
        End If
    Loop
End Sub

Sub DrawTextScale(ByVal x As Integer, ByVal y As Integer, ByVal s As ZString Ptr, ByVal col As UByte, ByVal scale As Integer)
    Dim p As UByte Ptr = Cast(UByte Ptr, s)
    Dim cx As Integer = x
    Dim i As Integer = 0
    While p[i] <> 0
        Dim ch As UByte = p[i]
        If ch >= 32 And ch <= 126 Then
            Dim gBase As Integer = (CInt(ch) - 32) * 7
            For gy As Integer = 0 To 6
                Dim bits As UByte = Font5x7(gBase + gy)
                For gx As Integer = 0 To 4
                    If (bits And (CUByte(&h10) Shr gx)) <> 0 Then
                        If scale <= 1 Then
                            PutPx(cx + gx, y + gy, col)
                        Else
                            FillRect(cx + (gx * scale), y + (gy * scale), scale, scale, col)
                        End If
                    End If
                Next
            Next
        End If
        cx += 6 * scale
        i += 1
    Wend
End Sub

Sub DrawText(ByVal x As Integer, ByVal y As Integer, ByVal s As ZString Ptr, ByVal col As UByte)
    DrawTextScale(x, y, s, col, 1)
End Sub

' ============================================================================
' Custom Weather Icon Renderer (12 Distinct Graphics, Scale 1=28x28 or 2=56x56)
' ============================================================================
Sub DrawCloudShape(ByVal ox As Integer, ByVal oy As Integer, ByVal s As Integer, ByVal colFill As UByte, ByVal colBase As UByte)
    ' Puffy 3-lobe cloud anchored in logical 28x28 grid scaled by s
    FillCircle(ox + (9 * s),  oy + (13 * s), 5 * s, colFill)
    FillCircle(ox + (15 * s), oy + (10 * s), 6 * s, colFill)
    FillCircle(ox + (20 * s), oy + (13 * s), 4 * s, colFill)
    FillRect(ox + (8 * s), oy + (13 * s), 13 * s, 5 * s, colFill)
    FillRect(ox + (8 * s), oy + (16 * s), 13 * s, 2 * s, colBase)
End Sub

Sub DrawSunShape(ByVal cx As Integer, ByVal cy As Integer, ByVal r As Integer, ByVal s As Integer)
    ' Radiating sunbeams
    Dim rOut As Integer = r + (4 * s)
    Dim rDiag As Integer = r + (3 * s)
    DrawLine(cx, cy - rOut, cx, cy + rOut, COL_SUN_ORG, s)
    DrawLine(cx - rOut, cy, cx + rOut, cy, COL_SUN_ORG, s)
    DrawLine(cx - rDiag, cy - rDiag, cx + rDiag, cy + rDiag, COL_SUN_ORG, s)
    DrawLine(cx - rDiag, cy + rDiag, cx + rDiag, cy - rDiag, COL_SUN_ORG, s)
    ' Sun body
    FillCircle(cx, cy, r + s, COL_SUN_ORG)
    FillCircle(cx, cy, r, COL_SUN)
End Sub

Sub DrawWeatherIcon(ByVal ox As Integer, ByVal oy As Integer, ByVal s As Integer, ByVal wx As UByte)
    If wx = WX_CLEAR Then
        DrawSunShape(ox + (14 * s), oy + (14 * s), 6 * s, s)

    ElseIf wx = WX_PARTLY Then
        DrawSunShape(ox + (10 * s), oy + (10 * s), 4 * s, s)
        DrawCloudShape(ox + (2 * s), oy + (4 * s), s, COL_CLOUD_LT, COL_CLOUD_MD)

    ElseIf wx = WX_CLOUDY Then
        DrawCloudShape(ox - (2 * s), oy + (1 * s), s, COL_CLOUD_MD, COL_CLOUD_DK)
        DrawCloudShape(ox + (2 * s), oy + (5 * s), s, COL_CLOUD_LT, COL_CLOUD_MD)

    ElseIf wx = WX_OVERCAST Then
        ' Heavy flat-bottomed dark layered overcast deck
        FillCircle(ox + (8 * s),  oy + (11 * s), 5 * s, COL_CLOUD_DK)
        FillCircle(ox + (14 * s), oy + (9 * s),  6 * s, COL_CLOUD_DK)
        FillCircle(ox + (20 * s), oy + (11 * s), 5 * s, COL_CLOUD_DK)
        FillRect(ox + (4 * s), oy + (12 * s), 20 * s, 6 * s, COL_CLOUD_DK)
        FillRect(ox + (3 * s), oy + (16 * s), 22 * s, 3 * s, COL_CLOUD_MD)
        FillRect(ox + (5 * s), oy + (19 * s), 18 * s, 2 * s, COL_CLOUD_DK)

    ElseIf wx = WX_HAZY Then
        ' Soft muted sun behind horizontal haze bands
        FillCircle(ox + (14 * s), oy + (9 * s), 5 * s, COL_SUN)
        FillRect(ox + (4 * s),  oy + (12 * s), 20 * s, 2 * s, COL_HAZE)
        FillRect(ox + (2 * s),  oy + (16 * s), 24 * s, 2 * s, COL_CLOUD_MD)
        FillRect(ox + (5 * s),  oy + (20 * s), 18 * s, 2 * s, COL_HAZE)
        FillRect(ox + (3 * s),  oy + (24 * s), 22 * s, 2 * s, COL_CLOUD_MD)

    ElseIf wx = WX_DUST Then
        ' Desert dust wall / haboob + swirling sand particles
        FillCircle(ox + (9 * s),  oy + (14 * s), 6 * s, COL_DUST_DK)
        FillCircle(ox + (16 * s), oy + (12 * s), 7 * s, COL_DUST_LT)
        FillCircle(ox + (21 * s), oy + (16 * s), 5 * s, COL_DUST_DK)
        FillRect(ox + (4 * s), oy + (17 * s), 20 * s, 4 * s, COL_DUST_DK)
        ' Sweeping dust streaks & particles
        DrawLine(ox + (3 * s), oy + (23 * s), ox + (22 * s), oy + (23 * s), COL_DUST_LT, s)
        DrawLine(ox + (6 * s), oy + (25 * s), ox + (25 * s), oy + (25 * s), COL_HAZE, s)
        FillRect(ox + (4 * s),  oy + (7 * s),  2 * s, 2 * s, COL_DUST_LT)
        FillRect(ox + (23 * s), oy + (8 * s),  2 * s, 2 * s, COL_DUST_LT)
        FillRect(ox + (2 * s),  oy + (18 * s), 2 * s, 2 * s, COL_HAZE)
        FillRect(ox + (24 * s), oy + (20 * s), 2 * s, 2 * s, COL_DUST_LT)

    ElseIf wx = WX_WINDY Then
        ' Three sweeping wind streamlines with curled gusts
        DrawLine(ox + (3 * s), oy + (8 * s),  ox + (20 * s), oy + (8 * s),  COL_WIND, s)
        DrawLine(ox + (20 * s), oy + (8 * s), ox + (22 * s), oy + (6 * s),  COL_WIND, s)
        DrawLine(ox + (22 * s), oy + (6 * s), ox + (19 * s), oy + (4 * s),  COL_CYAN, s)

        DrawLine(ox + (2 * s), oy + (14 * s), ox + (24 * s), oy + (14 * s), COL_WHITE, s)
        DrawLine(ox + (24 * s), oy + (14 * s), ox + (25 * s), oy + (12 * s), COL_CYAN, s)
        DrawLine(ox + (25 * s), oy + (12 * s), ox + (22 * s), oy + (10 * s), COL_CYAN, s)

        DrawLine(ox + (5 * s), oy + (20 * s), ox + (19 * s), oy + (20 * s), COL_WIND, s)
        DrawLine(ox + (19 * s), oy + (20 * s), ox + (21 * s), oy + (22 * s), COL_WIND, s)
        DrawLine(ox + (21 * s), oy + (22 * s), ox + (18 * s), oy + (24 * s), COL_CYAN, s)

    ElseIf wx = WX_RAIN Then
        DrawCloudShape(ox, oy - (2 * s), s, COL_CLOUD_MD, COL_CLOUD_DK)
        DrawLine(ox + (9 * s),  oy + (18 * s), ox + (7 * s),  oy + (24 * s), COL_RAIN, s)
        DrawLine(ox + (14 * s), oy + (18 * s), ox + (12 * s), oy + (25 * s), COL_RAIN, s)
        DrawLine(ox + (19 * s), oy + (18 * s), ox + (17 * s), oy + (24 * s), COL_RAIN, s)

    ElseIf wx = WX_FREEZING Then
        ' Cloud + icy rain streaks + crystalline glaze ticks at bottom
        DrawCloudShape(ox, oy - (2 * s), s, COL_CLOUD_MD, COL_CLOUD_DK)
        DrawLine(ox + (8 * s),  oy + (17 * s), ox + (6 * s),  oy + (22 * s), COL_ICE, s)
        DrawLine(ox + (15 * s), oy + (17 * s), ox + (13 * s), oy + (22 * s), COL_RAIN, s)
        DrawLine(ox + (21 * s), oy + (17 * s), ox + (19 * s), oy + (22 * s), COL_ICE, s)
        ' Ice crystals / glaze bar
        FillRect(ox + (5 * s), oy + (24 * s), 18 * s, 2 * s, COL_ICE)
        PutPx(ox + (9 * s),  oy + (23 * s), COL_SNOW)
        PutPx(ox + (14 * s), oy + (23 * s), COL_SNOW)
        PutPx(ox + (19 * s), oy + (23 * s), COL_SNOW)
        If s >= 2 Then
            FillRect(ox + (8 * s),  oy + (22 * s), 2, 6, COL_SNOW)
            FillRect(ox + (18 * s), oy + (22 * s), 2, 6, COL_SNOW)
        End If

    ElseIf wx = WX_SNOW Then
        DrawCloudShape(ox, oy - (2 * s), s, COL_CLOUD_LT, COL_CLOUD_MD)
        ' Three crisp snowflakes
        Dim fx(0 To 2) As Integer
        Dim fy(0 To 2) As Integer
        fx(0) = ox + (8 * s)  : fy(0) = oy + (21 * s)
        fx(1) = ox + (14 * s) : fy(1) = oy + (24 * s)
        fx(2) = ox + (20 * s) : fy(2) = oy + (20 * s)
        For k As Integer = 0 To 2
            DrawLine(fx(k) - (2 * s), fy(k), fx(k) + (2 * s), fy(k), COL_SNOW, 1)
            DrawLine(fx(k), fy(k) - (2 * s), fx(k), fy(k) + (2 * s), COL_SNOW, 1)
            PutPx(fx(k) - s, fy(k) - s, COL_ICE)
            PutPx(fx(k) + s, fy(k) + s, COL_ICE)
            PutPx(fx(k) - s, fy(k) + s, COL_ICE)
            PutPx(fx(k) + s, fy(k) - s, COL_ICE)
        Next

    ElseIf wx = WX_TSTORM Then
        DrawCloudShape(ox, oy - (2 * s), s, COL_CLOUD_DK, COL_DARK)
        ' Jagged yellow lightning bolt
        DrawLine(ox + (15 * s), oy + (15 * s), ox + (11 * s), oy + (21 * s), COL_BOLT, s)
        DrawLine(ox + (11 * s), oy + (21 * s), ox + (16 * s), oy + (21 * s), COL_BOLT, s)
        DrawLine(ox + (16 * s), oy + (21 * s), ox + (12 * s), oy + (26 * s), COL_BOLT, s)
        ' Side rain streaks
        DrawLine(ox + (7 * s),  oy + (18 * s), ox + (6 * s),  oy + (23 * s), COL_RAIN, s)
        DrawLine(ox + (21 * s), oy + (18 * s), ox + (20 * s), oy + (23 * s), COL_RAIN, s)

    ElseIf wx = WX_HAIL Then
        DrawCloudShape(ox, oy - (2 * s), s, COL_CLOUD_DK, COL_DARK)
        ' Small bolt + solid icy hailstones
        DrawLine(ox + (14 * s), oy + (15 * s), ox + (12 * s), oy + (19 * s), COL_BOLT, s)
        DrawLine(ox + (12 * s), oy + (19 * s), ox + (15 * s), oy + (19 * s), COL_BOLT, s)
        FillCircle(ox + (8 * s),  oy + (21 * s), 2 * s, COL_ICE)
        PutPx(ox + (8 * s),  oy + (21 * s), COL_SNOW)
        FillCircle(ox + (14 * s), oy + (24 * s), 2 * s, COL_ICE)
        PutPx(ox + (14 * s), oy + (24 * s), COL_SNOW)
        FillCircle(ox + (20 * s), oy + (21 * s), 2 * s, COL_ICE)
        PutPx(ox + (20 * s), oy + (21 * s), COL_SNOW)
    End If
End Sub

' ============================================================================
' HTTP/1.0 Plain TCP Client & Integer JSON Parsers
' ============================================================================
Function HttpGetBody(ByVal host As ZString Ptr, ByVal path As UByte Ptr, ByRef outBodyStart As Integer, ByRef outBodyLen As Integer) As Integer
    outBodyStart = 0
    outBodyLen = 0

    Dim ip As UInteger = SysDnsResolve(host)
    If ip = 0 Then Return -1

    Dim sock As Integer = SysTcpOpen(ip, 80)
    If sock < 0 Then Return -2

    ' Build HTTP/1.0 request (avoids Transfer-Encoding: chunked)
    ReqBuf(0) = 0
    StrAppendZ(@ReqBuf(0), @"GET ", 768)
    StrAppendZ(@ReqBuf(0), Cast(ZString Ptr, path), 768)
    StrAppendZ(@ReqBuf(0), @!" HTTP/1.0\r\nHost: ", 768)
    StrAppendZ(@ReqBuf(0), host, 768)
    StrAppendZ(@ReqBuf(0), @!"\r\nUser-Agent: HomeWeather/1.0\r\nConnection: close\r\n\r\n", 768)

    Dim reqLen As Integer = StrLenZ(@ReqBuf(0))
    Dim sent As Integer = SysTcpSend(sock, @ReqBuf(0), CUInt(reqLen))
    If sent <= 0 Then
        SysTcpClose(sock)
        Return -3
    End If

    Dim total As Integer = 0
    Dim startT As UInteger = SysGetTicks()
    Do
        Dim r As Integer = SysTcpRecv(sock, @RxChunk(0), 1024)
        If r > 0 Then
            For i As Integer = 0 To r - 1
                If total < (HTTP_BUF_MAX - 1) Then
                    HttpBuf(total) = RxChunk(i)
                    total += 1
                End If
            Next
            startT = SysGetTicks()
        ElseIf r < 0 Then
            Exit Do
        Else
            If (SysGetTicks() - startT) > 800 Then Exit Do ' 8s timeout
            SysYield()
        End If
    Loop
    SysTcpClose(sock)
    HttpBuf(total) = 0

    If total < 16 Then Return -4

    ' Locate "\r\n\r\n" header terminator
    Dim sep As Integer = -1
    For i As Integer = 0 To total - 4
        If HttpBuf(i) = 13 And HttpBuf(i + 1) = 10 And HttpBuf(i + 2) = 13 And HttpBuf(i + 3) = 10 Then
            sep = i + 4
            Exit For
        End If
    Next
    If sep < 0 Then Return -5

    outBodyStart = sep
    outBodyLen = total - sep
    Return 0
End Function

' Parse a decimal number at HttpBuf(pos) into scaled integer (scalePow = 10 or 100 or 1)
Function ParseJsonScaled(ByVal posIdx As Integer, ByVal endIdx As Integer, ByVal scalePow As Integer, ByRef nextPos As Integer) As Integer
    Dim i As Integer = posIdx
    While i < endIdx And (HttpBuf(i) = 32 Or HttpBuf(i) = 9 Or HttpBuf(i) = 58 Or HttpBuf(i) = 44)
        i += 1
    Wend
    Dim neg As Integer = 0
    If i < endIdx And HttpBuf(i) = 45 Then
        neg = 1
        i += 1
    End If
    Dim whole As Integer = 0
    While i < endIdx And HttpBuf(i) >= 48 And HttpBuf(i) <= 57
        whole = (whole * 10) + CInt(HttpBuf(i) - 48)
        i += 1
    Wend
    Dim fracVal As Integer = 0
    Dim fracMul As Integer = scalePow \ 10
    If i < endIdx And HttpBuf(i) = 46 Then
        i += 1
        While i < endIdx And HttpBuf(i) >= 48 And HttpBuf(i) <= 57
            If fracMul > 0 Then
                fracVal += CInt(HttpBuf(i) - 48) * fracMul
                fracMul = fracMul \ 10
            End If
            i += 1
        Wend
    End If
    nextPos = i
    Dim res As Integer = (whole * scalePow) + fracVal
    If neg <> 0 Then res = -res
    Return res
End Function

Function ParseJsonKeyScaled(ByVal objStart As Integer, ByVal objEnd As Integer, ByVal keyStr As ZString Ptr, ByVal scalePow As Integer) As Integer
    Dim kPos As Integer = FindSubstr(@HttpBuf(0), objStart, objEnd, keyStr)
    If kPos < 0 Then Return 0
    Dim nPos As Integer = 0
    Return ParseJsonScaled(kPos + StrLenZ(Cast(UByte Ptr, keyStr)), objEnd, scalePow, nPos)
End Function

Sub ParseJsonArrayScaled(ByVal objStart As Integer, ByVal objEnd As Integer, ByVal keyStr As ZString Ptr, ByVal scalePow As Integer, ByVal outArr As Integer Ptr, ByVal maxCnt As Integer)
    Dim kPos As Integer = FindSubstr(@HttpBuf(0), objStart, objEnd, keyStr)
    If kPos < 0 Then Exit Sub
    Dim p As Integer = FindSubstr(@HttpBuf(0), kPos, objEnd, @"[")
    If p < 0 Then Exit Sub
    p += 1
    For idx As Integer = 0 To maxCnt - 1
        While p < objEnd And (HttpBuf(p) = 32 Or HttpBuf(p) = 44)
            p += 1
        Wend
        If p >= objEnd Or HttpBuf(p) = 93 Then Exit For ' ']'
        Dim np As Integer = p
        outArr[idx] = ParseJsonScaled(p, objEnd, scalePow, np)
        p = np
    Next
End Sub

Sub ParseJsonDateArray(ByVal objStart As Integer, ByVal objEnd As Integer, ByVal keyStr As ZString Ptr)
    Dim kPos As Integer = FindSubstr(@HttpBuf(0), objStart, objEnd, keyStr)
    If kPos < 0 Then Exit Sub
    Dim p As Integer = FindSubstr(@HttpBuf(0), kPos, objEnd, @"[")
    If p < 0 Then Exit Sub
    p += 1
    For idx As Integer = 0 To DAY_COUNT - 1
        While p < objEnd And HttpBuf(p) <> 34 And HttpBuf(p) <> 93
            p += 1
        Wend
        If p >= objEnd Or HttpBuf(p) = 93 Then Exit For
        p += 1 ' skip opening quote
        Dim c As Integer = 0
        While p < objEnd And HttpBuf(p) <> 34 And c < 10
            Days(idx).DateStr(c) = HttpBuf(p)
            c += 1
            p += 1
        Wend
        Days(idx).DateStr(c) = 0
        If p < objEnd And HttpBuf(p) = 34 Then p += 1
    Next
End Sub

' Extract JSON string value after key into dst
Function ParseJsonStrVal(ByVal objStart As Integer, ByVal objEnd As Integer, ByVal keyStr As ZString Ptr, ByVal dst As UByte Ptr, ByVal maxLen As Integer) As Integer
    dst[0] = 0
    Dim kPos As Integer = FindSubstr(@HttpBuf(0), objStart, objEnd, keyStr)
    If kPos < 0 Then Return 0
    Dim p As Integer = kPos + StrLenZ(Cast(UByte Ptr, keyStr))
    While p < objEnd And HttpBuf(p) <> 34 And HttpBuf(p) <> 125
        p += 1
    Wend
    If p >= objEnd Or HttpBuf(p) <> 34 Then Return 0
    p += 1
    Dim c As Integer = 0
    While p < objEnd And HttpBuf(p) <> 34 And c < (maxLen - 1)
        Dim ch As UByte = HttpBuf(p)
        If ch >= 32 And ch <= 126 Then
            dst[c] = ch
            c += 1
        End If
        p += 1
    Wend
    dst[c] = 0
    Return c
End Function

' Extract raw JSON numeric token as ASCII string (for latitude/longitude)
Function ParseJsonRawNum(ByVal objStart As Integer, ByVal objEnd As Integer, ByVal keyStr As ZString Ptr, ByVal dst As UByte Ptr, ByVal maxLen As Integer) As Integer
    dst[0] = 0
    Dim kPos As Integer = FindSubstr(@HttpBuf(0), objStart, objEnd, keyStr)
    If kPos < 0 Then Return 0
    Dim p As Integer = kPos + StrLenZ(Cast(UByte Ptr, keyStr))
    While p < objEnd And (HttpBuf(p) = 32 Or HttpBuf(p) = 58)
        p += 1
    Wend
    Dim c As Integer = 0
    While p < objEnd And c < (maxLen - 1)
        Dim ch As UByte = HttpBuf(p)
        If (ch >= 48 And ch <= 57) Or ch = 45 Or ch = 46 Then
            dst[c] = ch
            c += 1
            p += 1
        Else
            Exit While
        End If
    Wend
    dst[c] = 0
    Return c
End Function

' ============================================================================
' Fetch Weather Data from Open-Meteo
' ============================================================================
Sub FetchWeather()
    SetStatus(@"Connecting to api.open-meteo.com...", COL_CYAN)
    NeedsRedraw = 1
    ' Quick draw of bottom bar status before blocking network call
    FillRect(0, SCR_H - BOT_BAR_H, SCR_W, BOT_BAR_H, COL_BAR)
    DrawText(320, SCR_H - BOT_BAR_H + 8, Cast(ZString Ptr, @StatusMsg(0)), StatusCol)
    SysGfxBlitBand(SCR_H - BOT_BAR_H, BOT_BAR_H)

    Dim urlPath(0 To 511) As UByte
    urlPath(0) = 0
    StrAppendZ(@urlPath(0), @"/v1/forecast?latitude=", 512)
    StrAppendZ(@urlPath(0), Cast(ZString Ptr, @LocLat(0)), 512)
    StrAppendZ(@urlPath(0), @"&longitude=", 512)
    StrAppendZ(@urlPath(0), Cast(ZString Ptr, @LocLon(0)), 512)
    StrAppendZ(@urlPath(0), @"&current=temperature_2m,relative_humidity_2m,apparent_temperature,weather_code,wind_speed_10m,wind_gusts_10m,cloud_cover", 512)
    StrAppendZ(@urlPath(0), @"&daily=weather_code,temperature_2m_max,temperature_2m_min,precipitation_sum,wind_speed_10m_max", 512)
    StrAppendZ(@urlPath(0), @"&past_days=7&forecast_days=5&temperature_unit=fahrenheit&wind_speed_unit=mph&precipitation_unit=inch&timezone=auto", 512)

    Dim bStart As Integer = 0
    Dim bLen As Integer = 0
    Dim rc As Integer = HttpGetBody(@"api.open-meteo.com", @urlPath(0), bStart, bLen)
    If rc <> 0 Then
        If rc = -1 Then
            SetStatus(@"DNS failed (check NIC / QEMU net)", COL_WARN)
        ElseIf rc = -2 Then
            SetStatus(@"TCP connect failed (port 80)", COL_WARN)
        Else
            SetStatus(@"HTTP fetch failed (timeout/empty)", COL_WARN)
        End If
        NeedsRedraw = 1
        Exit Sub
    End If

    Dim bEnd As Integer = bStart + bLen

    ' Locate "current":{...} block (skipping "current_units")
    Dim curPos As Integer = FindSubstr(@HttpBuf(0), bStart, bEnd, @"""current"":{")
    Dim dayPos As Integer = FindSubstr(@HttpBuf(0), bStart, bEnd, @"""daily"":{")
    If curPos < 0 Or dayPos < 0 Then
        SetStatus(@"Unexpected JSON from Open-Meteo", COL_WARN)
        NeedsRedraw = 1
        Exit Sub
    End If

    Dim curEnd As Integer = FindSubstr(@HttpBuf(0), curPos, bEnd, @"}")
    If curEnd < 0 Then curEnd = bEnd

    CurTemp10  = ParseJsonKeyScaled(curPos, curEnd, @"""temperature_2m"":", 10)
    CurFeels10 = ParseJsonKeyScaled(curPos, curEnd, @"""apparent_temperature"":", 10)
    CurHumid   = ParseJsonKeyScaled(curPos, curEnd, @"""relative_humidity_2m"":", 1)
    CurWmo     = ParseJsonKeyScaled(curPos, curEnd, @"""weather_code"":", 1)
    CurWind10  = ParseJsonKeyScaled(curPos, curEnd, @"""wind_speed_10m"":", 10)
    CurGust10  = ParseJsonKeyScaled(curPos, curEnd, @"""wind_gusts_10m"":", 10)
    CurCloud   = ParseJsonKeyScaled(curPos, curEnd, @"""cloud_cover"":", 1)
    CurWxType  = ClassifyWeather(CurWmo, CurWind10, CurGust10, CurHumid)

    ' Parse 12 daily entries (0..6 Past 7d, 7 Today, 8..11 Next 4d)
    Dim dWmo(0 To DAY_COUNT - 1) As Integer
    Dim dMax(0 To DAY_COUNT - 1) As Integer
    Dim dMin(0 To DAY_COUNT - 1) As Integer
    Dim dPrc(0 To DAY_COUNT - 1) As Integer
    Dim dWnd(0 To DAY_COUNT - 1) As Integer

    ParseJsonDateArray(dayPos, bEnd, @"""time"":")
    ParseJsonArrayScaled(dayPos, bEnd, @"""weather_code"":", 1, @dWmo(0), DAY_COUNT)
    ParseJsonArrayScaled(dayPos, bEnd, @"""temperature_2m_max"":", 10, @dMax(0), DAY_COUNT)
    ParseJsonArrayScaled(dayPos, bEnd, @"""temperature_2m_min"":", 10, @dMin(0), DAY_COUNT)
    ParseJsonArrayScaled(dayPos, bEnd, @"""precipitation_sum"":", 100, @dPrc(0), DAY_COUNT)
    ParseJsonArrayScaled(dayPos, bEnd, @"""wind_speed_10m_max"":", 10, @dWnd(0), DAY_COUNT)

    For i As Integer = 0 To DAY_COUNT - 1
        Days(i).WmoCode   = dWmo(i)
        Days(i).MaxTemp10 = dMax(i)
        Days(i).MinTemp10 = dMin(i)
        Days(i).Precip100 = dPrc(i)
        Days(i).WindMax10 = dWnd(i)
        Days(i).WxType    = ClassifyWeather(dWmo(i), dWnd(i), dWnd(i), -1)
    Next

    HasData = 1
    SelectedDay = 7 ' Default focus on Today
    SetStatus(@"Updated via Open-Meteo (Past 7d + Next 4d)", COL_OK)
    NeedsRedraw = 1
End Sub

' ============================================================================
' City Search via Open-Meteo Geocoding API
' ============================================================================
Sub PerformCitySearch()
    If SearchLen < 2 Then
        SetStatus(@"Type at least 2 letters to search", COL_WARN)
        NeedsRedraw = 1
        Exit Sub
    End If

    GeoCount = 0
    GeoSel = 0
    SetStatus(@"Searching geocoding-api.open-meteo.com...", COL_CYAN)
    FillRect(0, SCR_H - BOT_BAR_H, SCR_W, BOT_BAR_H, COL_BAR)
    DrawText(320, SCR_H - BOT_BAR_H + 8, Cast(ZString Ptr, @StatusMsg(0)), StatusCol)
    SysGfxBlitBand(SCR_H - BOT_BAR_H, BOT_BAR_H)

    Dim urlPath(0 To 255) As UByte
    urlPath(0) = 0
    StrAppendZ(@urlPath(0), @"/v1/search?name=", 256)
    StrAppendUrlEnc(@urlPath(0), @SearchBuf(0), 256)
    StrAppendZ(@urlPath(0), @"&count=5&language=en&format=json", 256)

    Dim bStart As Integer = 0
    Dim bLen As Integer = 0
    Dim rc As Integer = HttpGetBody(@"geocoding-api.open-meteo.com", @urlPath(0), bStart, bLen)
    If rc <> 0 Then
        SetStatus(@"City search failed (check network)", COL_WARN)
        NeedsRedraw = 1
        Exit Sub
    End If

    Dim bEnd As Integer = bStart + bLen
    Dim rPos As Integer = FindSubstr(@HttpBuf(0), bStart, bEnd, @"""results"":[")
    If rPos < 0 Then
        SetStatus(@"No matching cities found", COL_WARN)
        NeedsRedraw = 1
        Exit Sub
    End If

    Dim p As Integer = rPos + 11
    While GeoCount < MAX_GEO_RES And p < bEnd
        Dim objStart As Integer = FindSubstr(@HttpBuf(0), p, bEnd, @"{")
        If objStart < 0 Then Exit While
        Dim objEnd As Integer = FindSubstr(@HttpBuf(0), objStart, bEnd, @"}")
        If objEnd < 0 Then Exit While

        Dim cName(0 To 27) As UByte
        Dim cAdm(0 To 23) As UByte
        Dim cCtry(0 To 7) As UByte
        ParseJsonStrVal(objStart, objEnd, @"""name"":", @cName(0), 28)
        ParseJsonStrVal(objStart, objEnd, @"""admin1"":", @cAdm(0), 24)
        ParseJsonStrVal(objStart, objEnd, @"""country_code"":", @cCtry(0), 8)
        ParseJsonRawNum(objStart, objEnd, @"""latitude"":", @GeoList(GeoCount).LatStr(0), 16)
        ParseJsonRawNum(objStart, objEnd, @"""longitude"":", @GeoList(GeoCount).LonStr(0), 16)

        If cName(0) <> 0 And GeoList(GeoCount).LatStr(0) <> 0 Then
            GeoList(GeoCount).Label(0) = 0
            StrAppendZ(@GeoList(GeoCount).Label(0), Cast(ZString Ptr, @cName(0)), 48)
            If cAdm(0) <> 0 Then
                StrAppendZ(@GeoList(GeoCount).Label(0), @", ", 48)
                StrAppendZ(@GeoList(GeoCount).Label(0), Cast(ZString Ptr, @cAdm(0)), 48)
            End If
            If cCtry(0) <> 0 Then
                StrAppendZ(@GeoList(GeoCount).Label(0), @", ", 48)
                StrAppendZ(@GeoList(GeoCount).Label(0), Cast(ZString Ptr, @cCtry(0)), 48)
            End If
            GeoCount += 1
        End If
        p = objEnd + 1
    Wend

    If GeoCount = 0 Then
        SetStatus(@"No matching cities found", COL_WARN)
    Else
        SetStatus(@"Select a city and press Enter", COL_OK)
    End If
    NeedsRedraw = 1
End Sub

Sub SetLocationAndFetch(ByVal title As ZString Ptr, ByVal latS As ZString Ptr, ByVal lonS As ZString Ptr)
    StrCopyZ(@LocName(0), title, 48)
    StrCopyZ(@LocLat(0), latS, 16)
    StrCopyZ(@LocLon(0), lonS, 16)
    FetchWeather()
End Sub

' ============================================================================
' Rendering: Top Bar, Hero + Detail Cards, 12-Day Chart, Day Strip, Menus
' ============================================================================
Sub DrawBtn(ByVal x As Integer, ByVal y As Integer, ByVal w As Integer, ByVal h As Integer, ByVal lbl As ZString Ptr, ByVal active As Integer)
    Dim bg As UByte = COL_PANEL
    If active <> 0 Then bg = COL_HILITE
    FillRect(x, y, w, h, bg)
    DrawRect(x, y, w, h, COL_BORDER)
    DrawText(x + 6, y + ((h - 7) \ 2), lbl, COL_WHITE)
End Sub

Sub RenderTopBar()
    FillRect(0, 0, SCR_W, TOP_BAR_H, COL_BAR)
    FillRect(0, TOP_BAR_H - 1, SCR_W, 1, COL_BORDER)

    DrawTextScale(12, 7, @"HOME WEATHER", COL_CYAN, 2)
    DrawText(176, 10, Cast(ZString Ptr, @LocName(0)), COL_WHITE)

    ' Quick right-side toolbar buttons
    If UseCelsius <> 0 Then
        DrawBtn(552, 4, 54, 20, @"DEG:C", 1)
    Else
        DrawBtn(552, 4, 54, 20, @"DEG:F", 0)
    End If
    DrawBtn(612, 4, 62, 20, @"ICONS", IIf(ActiveModal = MODAL_GALLERY, 1, 0))
    DrawBtn(680, 4, 54, 20, @"CITY",  IIf(ActiveModal = MODAL_SEARCH, 1, 0))
    DrawBtn(740, 4, 52, 20, @"SYNC",  0)
End Sub

Sub RenderHeroAndDetail()
    ' --- Left Hero Card: Current Conditions (x=12..460, y=36..232) ---
    FillRect(12, 36, 448, 196, COL_PANEL)
    DrawRect(12, 36, 448, 196, COL_BORDER)
    DrawText(24, 46, @"CURRENT CONDITIONS", COL_CYAN)

    If HasData = 0 Then
        DrawWeatherIcon(34, 78, 2, WX_PARTLY)
        DrawTextScale(116, 98, @"NO DATA YET", COL_WARN, 2)
        DrawText(116, 126, @"Press [R] or click SYNC to fetch", COL_MUTED)
        DrawText(116, 142, @"weather for Mesa, AZ.", COL_MUTED)
    Else
        DrawWeatherIcon(26, 74, 2, CurWxType)

        Dim tBuf(0 To 15) As UByte
        tBuf(0) = 0
        StrAppendInt(@tBuf(0), DisplayTempWhole(CurTemp10), 16)
        If UseCelsius <> 0 Then
            StrAppendZ(@tBuf(0), @" C", 16)
        Else
            StrAppendZ(@tBuf(0), @" F", 16)
        End If
        DrawTextScale(112, 74, Cast(ZString Ptr, @tBuf(0)), COL_WHITE, 4)
        DrawTextScale(112, 114, WeatherLabel(CurWxType), COL_CYAN, 2)

        ' Metrics grid
        Dim mBuf(0 To 47) As UByte
        mBuf(0) = 0
        StrAppendZ(@mBuf(0), @"Feels Like: ", 48)
        StrAppendInt(@mBuf(0), DisplayTempWhole(CurFeels10), 48)
        If UseCelsius <> 0 Then StrAppendZ(@mBuf(0), @" C", 48) Else StrAppendZ(@mBuf(0), @" F", 48)
        DrawText(24, 156, Cast(ZString Ptr, @mBuf(0)), COL_WHITE)

        mBuf(0) = 0
        StrAppendZ(@mBuf(0), @"Humidity:   ", 48)
        StrAppendInt(@mBuf(0), CurHumid, 48)
        StrAppendZ(@mBuf(0), @"%", 48)
        DrawText(24, 172, Cast(ZString Ptr, @mBuf(0)), COL_WHITE)

        mBuf(0) = 0
        StrAppendZ(@mBuf(0), @"Cloud Cover: ", 48)
        StrAppendInt(@mBuf(0), CurCloud, 48)
        StrAppendZ(@mBuf(0), @"%", 48)
        DrawText(24, 188, Cast(ZString Ptr, @mBuf(0)), COL_MUTED)

        mBuf(0) = 0
        StrAppendZ(@mBuf(0), @"Wind:  ", 48)
        StrAppendInt(@mBuf(0), (CurWind10 + 5) \ 10, 48)
        StrAppendZ(@mBuf(0), @" mph", 48)
        DrawText(240, 156, Cast(ZString Ptr, @mBuf(0)), COL_WHITE)

        mBuf(0) = 0
        StrAppendZ(@mBuf(0), @"Gusts: ", 48)
        StrAppendInt(@mBuf(0), (CurGust10 + 5) \ 10, 48)
        StrAppendZ(@mBuf(0), @" mph", 48)
        DrawText(240, 172, Cast(ZString Ptr, @mBuf(0)), COL_WHITE)

        mBuf(0) = 0
        StrAppendZ(@mBuf(0), @"Coord: ", 48)
        StrAppendZ(@mBuf(0), Cast(ZString Ptr, @LocLat(0)), 48)
        StrAppendZ(@mBuf(0), @", ", 48)
        StrAppendZ(@mBuf(0), Cast(ZString Ptr, @LocLon(0)), 48)
        DrawText(240, 188, Cast(ZString Ptr, @mBuf(0)), COL_MUTED)
    End If

    ' --- Right Selected Day Card (x=472..788, y=36..232) ---
    FillRect(472, 36, 316, 196, COL_PANEL)
    DrawRect(472, 36, 316, 196, COL_BORDER)

    Dim tagBuf(0 To 31) As UByte
    tagBuf(0) = 0
    If SelectedDay < 7 Then
        StrAppendZ(@tagBuf(0), @"PAST WEATHER (-", 32)
        StrAppendInt(@tagBuf(0), 7 - SelectedDay, 32)
        StrAppendZ(@tagBuf(0), @"D)", 32)
        DrawText(484, 46, Cast(ZString Ptr, @tagBuf(0)), COL_PAST_BAR)
    ElseIf SelectedDay = 7 Then
        DrawText(484, 46, @"TODAY SUMMARY", COL_TODAY_BAR)
    Else
        StrAppendZ(@tagBuf(0), @"FORECAST (+", 32)
        StrAppendInt(@tagBuf(0), SelectedDay - 7, 32)
        StrAppendZ(@tagBuf(0), @"D)", 32)
        DrawText(484, 46, Cast(ZString Ptr, @tagBuf(0)), COL_FCST_BAR)
    End If

    If HasData <> 0 Then
        Dim dtBuf(0 To 31) As UByte
        dtBuf(0) = 0
        StrAppendZ(@dtBuf(0), DowNameFull(DayOfWeekFromIso(@Days(SelectedDay).DateStr(0))), 32)
        StrAppendZ(@dtBuf(0), @" ", 32)
        StrAppendZ(@dtBuf(0), Cast(ZString Ptr, @Days(SelectedDay).DateStr(0)), 32)
        DrawText(600, 46, Cast(ZString Ptr, @dtBuf(0)), COL_WHITE)
        DrawWeatherIcon(486, 72, 2, Days(SelectedDay).WxType)
        DrawText(562, 82, WeatherLabel(Days(SelectedDay).WxType), COL_WHITE)

        Dim dBuf(0 To 47) As UByte
        dBuf(0) = 0
        StrAppendZ(@dBuf(0), @"High: ", 48)
        StrAppendInt(@dBuf(0), DisplayTempWhole(Days(SelectedDay).MaxTemp10), 48)
        If UseCelsius <> 0 Then StrAppendZ(@dBuf(0), @" C", 48) Else StrAppendZ(@dBuf(0), @" F", 48)
        DrawTextScale(562, 102, Cast(ZString Ptr, @dBuf(0)), COL_SUN, 2)

        dBuf(0) = 0
        StrAppendZ(@dBuf(0), @"Low:  ", 48)
        StrAppendInt(@dBuf(0), DisplayTempWhole(Days(SelectedDay).MinTemp10), 48)
        If UseCelsius <> 0 Then StrAppendZ(@dBuf(0), @" C", 48) Else StrAppendZ(@dBuf(0), @" F", 48)
        DrawTextScale(562, 124, Cast(ZString Ptr, @dBuf(0)), COL_CYAN, 2)

        dBuf(0) = 0
        StrAppendZ(@dBuf(0), @"Max Wind: ", 48)
        StrAppendInt(@dBuf(0), (Days(SelectedDay).WindMax10 + 5) \ 10, 48)
        StrAppendZ(@dBuf(0), @" mph", 48)
        DrawText(484, 162, Cast(ZString Ptr, @dBuf(0)), COL_WHITE)

        dBuf(0) = 0
        StrAppendZ(@dBuf(0), @"Precip:   ", 48)
        StrAppendInt(@dBuf(0), Days(SelectedDay).Precip100 \ 100, 48)
        StrAppendChar(@dBuf(0), 46, 48)
        Dim remP As Integer = Days(SelectedDay).Precip100 Mod 100
        If remP < 10 Then StrAppendChar(@dBuf(0), 48, 48)
        StrAppendInt(@dBuf(0), remP, 48)
        StrAppendZ(@dBuf(0), @" in", 48)
        DrawText(484, 180, Cast(ZString Ptr, @dBuf(0)), COL_WHITE)

        DrawText(484, 204, @"Click any day below or Left/Right", COL_MUTED)
    End If
End Sub

Sub RenderTempChart()
    ' Temperature range chart across all 12 days (x=12..788, y=242..382)
    FillRect(12, 242, 776, 140, COL_PANEL)
    DrawRect(12, 242, 776, 140, COL_BORDER)
    DrawText(24, 250, @"12-DAY HIGH / LOW TEMPERATURE TREND", COL_CYAN)

    ' Legend
    FillRect(510, 251, 10, 6, COL_PAST_BAR)  : DrawText(524, 250, @"PAST 7D", COL_MUTED)
    FillRect(590, 251, 10, 6, COL_TODAY_BAR) : DrawText(604, 250, @"TODAY", COL_MUTED)
    FillRect(660, 251, 10, 6, COL_FCST_BAR)  : DrawText(674, 250, @"NEXT 4D", COL_MUTED)

    If HasData = 0 Then Exit Sub

    ' Compute min/max range across all 12 days
    Dim minT As Integer = Days(0).MinTemp10
    Dim maxT As Integer = Days(0).MaxTemp10
    For i As Integer = 1 To DAY_COUNT - 1
        If Days(i).MinTemp10 < minT Then minT = Days(i).MinTemp10
        If Days(i).MaxTemp10 > maxT Then maxT = Days(i).MaxTemp10
    Next
    Dim spanT As Integer = maxT - minT
    If spanT < 50 Then spanT = 50

    Dim chartTop As Integer = 276
    Dim chartH As Integer = 82

    ' Subtle horizontal guide lines
    FillRect(22, chartTop, 756, 1, COL_BORDER)
    FillRect(22, chartTop + (chartH \ 2), 756, 1, COL_BORDER)
    FillRect(22, chartTop + chartH, 756, 1, COL_BORDER)

    ' Vertical divider between Past 7d and Today
    Dim divX As Integer = 16 + (7 * 64) - 2
    For dy As Integer = chartTop To chartTop + chartH Step 4
        PutPx(divX, dy, COL_MUTED)
        PutPx(divX, dy + 1, COL_MUTED)
    Next

    For i As Integer = 0 To DAY_COUNT - 1
        Dim cx As Integer = 16 + (i * 64) + 22
        Dim yHi As Integer = chartTop + chartH - (((Days(i).MaxTemp10 - minT) * chartH) \ spanT)
        Dim yLo As Integer = chartTop + chartH - (((Days(i).MinTemp10 - minT) * chartH) \ spanT)
        Dim barH As Integer = yLo - yHi
        If barH < 4 Then barH = 4

        Dim bCol As UByte = COL_PAST_BAR
        If i = 7 Then bCol = COL_TODAY_BAR
        If i > 7 Then bCol = COL_FCST_BAR

        If i = SelectedDay Then
            FillRect(cx - 4, chartTop - 2, 26, chartH + 4, COL_PANEL_HI)
        End If
        FillRect(cx, yHi, 18, barH, bCol)
        DrawRect(cx, yHi, 18, barH, COL_WHITE)

        Dim hiS(0 To 7) As UByte : hiS(0) = 0
        StrAppendInt(@hiS(0), DisplayTempWhole(Days(i).MaxTemp10), 8)
        DrawText(cx + 1, yHi - 10, Cast(ZString Ptr, @hiS(0)), COL_WHITE)

        Dim loS(0 To 7) As UByte : loS(0) = 0
        StrAppendInt(@loS(0), DisplayTempWhole(Days(i).MinTemp10), 8)
        DrawText(cx + 1, yHi + barH + 3, Cast(ZString Ptr, @loS(0)), COL_MUTED)
    Next
End Sub

Sub RenderDayStrip()
    ' 12 Clickable Daily Cards (x=16..784, y=392..566)
    For i As Integer = 0 To DAY_COUNT - 1
        Dim cx As Integer = 16 + (i * 64)
        Dim cy As Integer = 392
        Dim cw As Integer = 60
        Dim ch As Integer = 172

        Dim bg As UByte = COL_PANEL
        Dim bd As UByte = COL_BORDER
        If i = SelectedDay Then
            bg = COL_PANEL_HI
            bd = COL_CYAN
        End If
        FillRect(cx, cy, cw, ch, bg)
        DrawRect(cx, cy, cw, ch, bd)

        ' Relative tag bar
        Dim tagCol As UByte = COL_PAST_BAR
        Dim tagTxt(0 To 7) As UByte
        tagTxt(0) = 0
        If i < 7 Then
            StrAppendZ(@tagTxt(0), @"-", 8)
            StrAppendInt(@tagTxt(0), 7 - i, 8)
            StrAppendZ(@tagTxt(0), @"d", 8)
        ElseIf i = 7 Then
            tagCol = COL_TODAY_BAR
            StrCopyZ(@tagTxt(0), @"TODAY", 8)
        Else
            tagCol = COL_FCST_BAR
            StrAppendZ(@tagTxt(0), @"+", 8)
            StrAppendInt(@tagTxt(0), i - 7, 8)
            StrAppendZ(@tagTxt(0), @"d", 8)
        End If
        FillRect(cx + 1, cy + 1, cw - 2, 16, tagCol)
        DrawText(cx + 10, cy + 5, Cast(ZString Ptr, @tagTxt(0)), COL_DARK)

        If HasData <> 0 Then
            ' Day-of-week + MM-DD (e.g. "Mon 12-21")
            Dim dowMmdd(0 To 11) As UByte
            dowMmdd(0) = 0
            StrAppendZ(@dowMmdd(0), DowNameShort(DayOfWeekFromIso(@Days(i).DateStr(0))), 12)
            StrAppendChar(@dowMmdd(0), 32, 12)
            For k As Integer = 0 To 4
                StrAppendChar(@dowMmdd(0), Days(i).DateStr(5 + k), 12)
            Next
            DrawText(cx + 3, cy + 24, Cast(ZString Ptr, @dowMmdd(0)), COL_MUTED)

            ' 28x28 Weather Graphic
            DrawWeatherIcon(cx + 16, cy + 44, 1, Days(i).WxType)

            ' High / Low
            Dim tS(0 To 11) As UByte
            tS(0) = 0
            StrAppendZ(@tS(0), @"H ", 12)
            StrAppendInt(@tS(0), DisplayTempWhole(Days(i).MaxTemp10), 12)
            DrawText(cx + 12, cy + 92, Cast(ZString Ptr, @tS(0)), COL_WHITE)

            tS(0) = 0
            StrAppendZ(@tS(0), @"L ", 12)
            StrAppendInt(@tS(0), DisplayTempWhole(Days(i).MinTemp10), 12)
            DrawText(cx + 12, cy + 108, Cast(ZString Ptr, @tS(0)), COL_CYAN)

            ' Wind mph
            tS(0) = 0
            StrAppendInt(@tS(0), (Days(i).WindMax10 + 5) \ 10, 12)
            StrAppendZ(@tS(0), @"mph", 12)
            DrawText(cx + 10, cy + 132, Cast(ZString Ptr, @tS(0)), COL_MUTED)

            ' Precip indicator if > 0
            If Days(i).Precip100 > 0 Then
                tS(0) = 0
                StrAppendInt(@tS(0), Days(i).Precip100 \ 100, 12)
                StrAppendChar(@tS(0), 46, 12)
                Dim rp As Integer = Days(i).Precip100 Mod 100
                If rp < 10 Then StrAppendChar(@tS(0), 48, 12)
                StrAppendInt(@tS(0), rp, 12)
                StrAppendZ(@tS(0), @"in", 12)
                DrawText(cx + 10, cy + 148, Cast(ZString Ptr, @tS(0)), COL_RAIN)
            End If
        End If
    Next
End Sub

Sub RenderBottomBar()
    Dim by As Integer = SCR_H - BOT_BAR_H
    FillRect(0, by, SCR_W, BOT_BAR_H, COL_BAR)
    FillRect(0, by, SCR_W, 1, COL_BORDER)

    DrawBtn(6,   by + 3, 72, 18, @"LOCATION", IIf(ActiveMenu = MENU_LOC, 1, 0))
    DrawBtn(82,  by + 3, 46, 18, @"VIEW",     IIf(ActiveMenu = MENU_VIEW, 1, 0))
    DrawBtn(132, by + 3, 42, 18, @"APP",      IIf(ActiveMenu = MENU_APP, 1, 0))

    DrawText(192, by + 8, Cast(ZString Ptr, @StatusMsg(0)), StatusCol)
    DrawText(572, by + 8, @"Esc:Menu L:City R:Sync G:Icons Q:Quit", COL_MUTED)
End Sub

Function MenuCount(ByVal m As UByte) As Integer
    If m = MENU_LOC  Then Return 7
    If m = MENU_VIEW Then Return 3
    If m = MENU_APP  Then Return 2
    Return 0
End Function

Function MenuX(ByVal m As UByte) As Integer
    If m = MENU_LOC  Then Return 6
    If m = MENU_VIEW Then Return 82
    If m = MENU_APP  Then Return 132
    Return 6
End Function

Function MenuLabel(ByVal m As UByte, ByVal idx As Integer) As ZString Ptr
    If m = MENU_LOC Then
        If idx = 0 Then Return @"Search Any City...   [L]"
        If idx = 1 Then Return @"Mesa, AZ (Default)"
        If idx = 2 Then Return @"Flagstaff, AZ"
        If idx = 3 Then Return @"Denver, CO"
        If idx = 4 Then Return @"Seattle, WA"
        If idx = 5 Then Return @"Chicago, IL"
        If idx = 6 Then Return @"New York, NY"
    ElseIf m = MENU_VIEW Then
        If idx = 0 Then Return @"Refresh Weather      [R]"
        If idx = 1 Then Return @"Toggle Deg F / C     [U]"
        If idx = 2 Then Return @"Weather Icon Gallery [G]"
    ElseIf m = MENU_APP Then
        If idx = 0 Then Return @"About & API Info"
        If idx = 1 Then Return @"Quit Weather         [Q]"
    End If
    Return @""
End Function

Sub RenderUpwardMenu()
    If ActiveMenu = MENU_NONE Then Exit Sub
    Dim cnt As Integer = MenuCount(ActiveMenu)
    Dim mw As Integer = 186
    Dim ih As Integer = 20
    Dim mh As Integer = (cnt * ih) + 8
    Dim mx As Integer = MenuX(ActiveMenu)
    Dim my As Integer = SCR_H - BOT_BAR_H - mh - 2

    FillRect(mx + 4, my + 4, mw, mh, COL_DARK)
    FillRect(mx, my, mw, mh, COL_PANEL)
    DrawRect(mx, my, mw, mh, COL_CYAN)

    For i As Integer = 0 To cnt - 1
        Dim iy As Integer = my + 4 + (i * ih)
        If i = MenuSel Then FillRect(mx + 3, iy, mw - 6, ih, COL_HILITE)
        DrawText(mx + 10, iy + 6, MenuLabel(ActiveMenu, i), COL_WHITE)
    Next
End Sub

Sub RenderModal()
    If ActiveModal = MODAL_NONE Then Exit Sub

    If ActiveModal = MODAL_SEARCH Then
        Dim mw As Integer = 420
        Dim mh As Integer = 246
        Dim mx As Integer = (SCR_W - mw) \ 2
        Dim my As Integer = (SCR_H - BOT_BAR_H - mh) \ 2

        FillRect(mx + 6, my + 6, mw, mh, COL_DARK)
        FillRect(mx, my, mw, mh, COL_PANEL)
        DrawRect(mx, my, mw, mh, COL_CYAN)
        FillRect(mx + 1, my + 1, mw - 2, 22, COL_BAR)
        DrawText(mx + 10, my + 8, @"SEARCH LOCATION (OPEN-METEO GEOCODING)", COL_CYAN)

        DrawText(mx + 14, my + 34, @"City Name (e.g. Phoenix, Denver, London):", COL_MUTED)
        FillRect(mx + 14, my + 48, 304, 22, COL_BG)
        DrawRect(mx + 14, my + 48, 304, 22, COL_CYAN)
        DrawText(mx + 20, my + 55, Cast(ZString Ptr, @SearchBuf(0)), COL_WHITE)
        DrawBtn(mx + 324, my + 48, 82, 22, @"SEARCH", 1)

        FillRect(mx + 14, my + 80, mw - 28, 120, COL_BG)
        DrawRect(mx + 14, my + 80, mw - 28, 120, COL_BORDER)
        If GeoCount = 0 Then
            DrawText(mx + 24, my + 96, @"Type a city and press Enter to search.", COL_MUTED)
        Else
            For i As Integer = 0 To GeoCount - 1
                Dim ry As Integer = my + 86 + (i * 22)
                If i = GeoSel Then FillRect(mx + 16, ry, mw - 32, 20, COL_HILITE)
                DrawText(mx + 22, ry + 6, Cast(ZString Ptr, @GeoList(i).Label(0)), COL_WHITE)
            Next
        End If

        DrawBtn(mx + 14,  my + mh - 32, 92, 22, @"SELECT", 1)
        DrawBtn(mx + 114, my + mh - 32, 80, 22, @"CLOSE",  0)
        DrawText(mx + 206, my + mh - 24, @"Up/Dn Pick  Enter Go  Esc Close", COL_MUTED)

    ElseIf ActiveModal = MODAL_GALLERY Then
        Dim mw As Integer = 660
        Dim mh As Integer = 420
        Dim mx As Integer = (SCR_W - mw) \ 2
        Dim my As Integer = (SCR_H - BOT_BAR_H - mh) \ 2

        FillRect(mx + 6, my + 6, mw, mh, COL_DARK)
        FillRect(mx, my, mw, mh, COL_PANEL)
        DrawRect(mx, my, mw, mh, COL_CYAN)
        FillRect(mx + 1, my + 1, mw - 2, 22, COL_BAR)
        DrawText(mx + 10, my + 8, @"WEATHER GRAPHICS GALLERY (ALL 12 CONDITIONS)", COL_CYAN)

        For idx As Integer = 0 To 11
            Dim col As Integer = idx Mod 4
            Dim row As Integer = idx \ 4
            Dim bx As Integer = mx + 18 + (col * 158)
            Dim by As Integer = my + 34 + (row * 114)
            FillRect(bx, by, 148, 102, COL_BG)
            DrawRect(bx, by, 148, 102, COL_BORDER)
            DrawWeatherIcon(bx + 46, by + 10, 2, CUByte(idx))
            DrawText(bx + 12, by + 80, WeatherLabel(CUByte(idx)), COL_WHITE)
        Next

        DrawBtn(mx + 18, my + mh - 32, 92, 22, @"CLOSE", 1)
        DrawText(mx + 124, my + mh - 24, @"Press Esc or click anywhere to return", COL_MUTED)

    ElseIf ActiveModal = MODAL_ABOUT Then
        Dim mw As Integer = 440
        Dim mh As Integer = 190
        Dim mx As Integer = (SCR_W - mw) \ 2
        Dim my As Integer = (SCR_H - BOT_BAR_H - mh) \ 2

        FillRect(mx + 6, my + 6, mw, mh, COL_DARK)
        FillRect(mx, my, mw, mh, COL_PANEL)
        DrawRect(mx, my, mw, mh, COL_CYAN)
        FillRect(mx + 1, my + 1, mw - 2, 22, COL_BAR)
        DrawText(mx + 10, my + 8, @"ABOUT HOME WEATHER (UTILITY:WEATHER.HXP)", COL_CYAN)

        DrawText(mx + 16, my + 38, @"Display:  VBE 800x600x8 (Home UI Standard)", COL_WHITE)
        DrawText(mx + 16, my + 56, @"Data API: Open-Meteo (NOAA/ECMWF/DWD models)", COL_WHITE)
        DrawText(mx + 16, my + 74, @"License:  Free non-commercial CC BY 4.0", COL_MUTED)
        DrawText(mx + 16, my + 92, @"Window:   Past 7 Days + Today + Next 4 Days", COL_CYAN)
        DrawText(mx + 16, my + 110, @"Default:  Mesa, Arizona (33.4152, -111.8315)", COL_OK)
        DrawBtn(mx + 16, my + mh - 34, 88, 22, @"CLOSE", 1)
    End If
End Sub

Sub DrawCursorOverlay(ByVal mx As Integer, ByVal my As Integer)
    For dy As Integer = 0 To 11
        For dx As Integer = 0 To dy
            If dx <= 8 Then
                Dim c As UByte = COL_WHITE
                If dx = 0 Or dx = dy Or dy = 11 Then c = COL_DARK
                PutPx(mx + dx, my + dy, c)
            End If
        Next
    Next
End Sub

Sub RenderFullFrame()
    FillRect(0, 0, SCR_W, SCR_H, COL_BG)
    RenderTopBar()
    RenderHeroAndDetail()
    RenderTempChart()
    RenderDayStrip()
    RenderBottomBar()
    RenderUpwardMenu()
    RenderModal()

    ' Snapshot clean scene into BackFb for fast dirty-row cursor updates
    For i As Integer = 0 To (SCR_W * SCR_H) - 1
        BackFb(i) = Fb(i)
    Next

    DrawCursorOverlay(MouseX, MouseY)
    SysGfxBlitBand(0, 0) ' Full blit
    PrevMouseY = MouseY
    NeedsRedraw = 0
End Sub

Sub UpdateMouseCursorOnly()
    Dim yMin As Integer = PrevMouseY
    Dim yMax As Integer = PrevMouseY + 12
    If MouseY < yMin Then yMin = MouseY
    If MouseY + 12 > yMax Then yMax = MouseY + 12
    If yMin < 0 Then yMin = 0
    If yMax >= SCR_H Then yMax = SCR_H - 1

    ' Restore clean scanlines from BackFb
    For py As Integer = yMin To yMax
        Dim rowOff As Integer = py * SCR_W
        For px As Integer = 0 To SCR_W - 1
            Fb(rowOff + px) = BackFb(rowOff + px)
        Next
    Next

    DrawCursorOverlay(MouseX, MouseY)
    SysGfxBlitBand(yMin, (yMax - yMin) + 1)
    PrevMouseY = MouseY
End Sub

' ============================================================================
' Input & Menu Dispatch
' ============================================================================
Function HitRect(ByVal px As Integer, ByVal py As Integer, ByVal x As Integer, ByVal y As Integer, ByVal w As Integer, ByVal h As Integer) As Integer
    If px >= x And px < (x + w) And py >= y And py < (y + h) Then Return 1
    Return 0
End Function

Sub ExecMenu(ByVal m As UByte, ByVal idx As Integer)
    ActiveMenu = MENU_NONE
    If m = MENU_LOC Then
        If idx = 0 Then
            ActiveModal = MODAL_SEARCH
            SearchBuf(0) = 0
            SearchLen = 0
            GeoCount = 0
            GeoSel = 0
        ElseIf idx = 1 Then
            SetLocationAndFetch(@"Mesa, AZ, US", @"33.4152", @"-111.8315")
        ElseIf idx = 2 Then
            SetLocationAndFetch(@"Flagstaff, AZ, US", @"35.1983", @"-111.6513")
        ElseIf idx = 3 Then
            SetLocationAndFetch(@"Denver, CO, US", @"39.7392", @"-104.9903")
        ElseIf idx = 4 Then
            SetLocationAndFetch(@"Seattle, WA, US", @"47.6062", @"-122.3321")
        ElseIf idx = 5 Then
            SetLocationAndFetch(@"Chicago, IL, US", @"41.8781", @"-87.6298")
        ElseIf idx = 6 Then
            SetLocationAndFetch(@"New York, NY, US", @"40.7128", @"-74.0060")
        End If
    ElseIf m = MENU_VIEW Then
        If idx = 0 Then
            FetchWeather()
        ElseIf idx = 1 Then
            UseCelsius = UseCelsius Xor 1
        ElseIf idx = 2 Then
            ActiveModal = MODAL_GALLERY
        End If
    ElseIf m = MENU_APP Then
        If idx = 0 Then
            ActiveModal = MODAL_ABOUT
        ElseIf idx = 1 Then
            AppQuit = 1
        End If
    End If
    NeedsRedraw = 1
End Sub

Sub HandleClick(ByVal px As Integer, ByVal py As Integer)
    ' 1. Modal clicks
    If ActiveModal = MODAL_SEARCH Then
        Dim mw As Integer = 420, mh As Integer = 246
        Dim mx As Integer = (SCR_W - mw) \ 2
        Dim my As Integer = (SCR_H - BOT_BAR_H - mh) \ 2
        If HitRect(px, py, mx + 324, my + 48, 82, 22) <> 0 Then
            PerformCitySearch() : Exit Sub
        End If
        If HitRect(px, py, mx + 14, my + 80, mw - 28, 120) <> 0 Then
            Dim rIdx As Integer = (py - (my + 86)) \ 22
            If rIdx >= 0 And rIdx < GeoCount Then
                GeoSel = rIdx : NeedsRedraw = 1
            End If
            Exit Sub
        End If
        If HitRect(px, py, mx + 14, my + mh - 32, 92, 22) <> 0 Then
            If GeoCount > 0 Then
                ActiveModal = MODAL_NONE
                SetLocationAndFetch(Cast(ZString Ptr, @GeoList(GeoSel).Label(0)), Cast(ZString Ptr, @GeoList(GeoSel).LatStr(0)), Cast(ZString Ptr, @GeoList(GeoSel).LonStr(0)))
            End If
            Exit Sub
        End If
        If HitRect(px, py, mx + 114, my + mh - 32, 80, 22) <> 0 Then
            ActiveModal = MODAL_NONE : NeedsRedraw = 1 : Exit Sub
        End If
        Exit Sub
    ElseIf ActiveModal <> MODAL_NONE Then
        ActiveModal = MODAL_NONE : NeedsRedraw = 1 : Exit Sub
    End If

    ' 2. Upward popup menu clicks
    If ActiveMenu <> MENU_NONE Then
        Dim cnt As Integer = MenuCount(ActiveMenu)
        Dim mw As Integer = 186, ih As Integer = 20
        Dim mh As Integer = (cnt * ih) + 8
        Dim mx As Integer = MenuX(ActiveMenu)
        Dim my As Integer = SCR_H - BOT_BAR_H - mh - 2
        If HitRect(px, py, mx, my, mw, mh) <> 0 Then
            Dim sel As Integer = (py - (my + 4)) \ ih
            If sel >= 0 And sel < cnt Then
                ExecMenu(ActiveMenu, sel) : Exit Sub
            End If
        End If
        ActiveMenu = MENU_NONE : NeedsRedraw = 1
    End If

    ' 3. Bottom anchor bar buttons
    Dim by As Integer = SCR_H - BOT_BAR_H
    If py >= by Then
        If HitRect(px, py, 6,   by + 3, 72, 18) <> 0 Then ActiveMenu = MENU_LOC  : MenuSel = 0 : NeedsRedraw = 1 : Exit Sub
        If HitRect(px, py, 82,  by + 3, 46, 18) <> 0 Then ActiveMenu = MENU_VIEW : MenuSel = 0 : NeedsRedraw = 1 : Exit Sub
        If HitRect(px, py, 132, by + 3, 42, 18) <> 0 Then ActiveMenu = MENU_APP  : MenuSel = 0 : NeedsRedraw = 1 : Exit Sub
        Exit Sub
    End If

    ' 4. Top bar quick buttons
    If py < TOP_BAR_H Then
        If HitRect(px, py, 552, 4, 54, 20) <> 0 Then UseCelsius = UseCelsius Xor 1 : NeedsRedraw = 1 : Exit Sub
        If HitRect(px, py, 612, 4, 62, 20) <> 0 Then ActiveModal = MODAL_GALLERY   : NeedsRedraw = 1 : Exit Sub
        If HitRect(px, py, 680, 4, 54, 20) <> 0 Then
            ActiveModal = MODAL_SEARCH : SearchBuf(0) = 0 : SearchLen = 0 : GeoCount = 0 : GeoSel = 0 : NeedsRedraw = 1 : Exit Sub
        End If
        If HitRect(px, py, 740, 4, 52, 20) <> 0 Then FetchWeather() : Exit Sub
        Exit Sub
    End If

    ' 5. 12-Day card strip & chart clicks
    If py >= 242 And py <= 564 Then
        For i As Integer = 0 To DAY_COUNT - 1
            Dim cx As Integer = 16 + (i * 64)
            If px >= cx And px < (cx + 60) Then
                SelectedDay = i
                NeedsRedraw = 1
                Exit Sub
            End If
        Next
    End If
End Sub

Sub HandleKey(ByVal k As UByte)
    If ActiveModal = MODAL_SEARCH Then
        If k = 27 Then
            ActiveModal = MODAL_NONE : NeedsRedraw = 1 : Exit Sub
        ElseIf k = 8 Then
            If SearchLen > 0 Then
                SearchLen -= 1
                SearchBuf(SearchLen) = 0
                GeoCount = 0
                NeedsRedraw = 1
            End If
        ElseIf k = KEY_UP Then
            If GeoSel > 0 Then GeoSel -= 1 : NeedsRedraw = 1
        ElseIf k = KEY_DOWN Then
            If GeoSel + 1 < GeoCount Then GeoSel += 1 : NeedsRedraw = 1
        ElseIf k = 10 Then
            If GeoCount > 0 Then
                ActiveModal = MODAL_NONE
                SetLocationAndFetch(Cast(ZString Ptr, @GeoList(GeoSel).Label(0)), Cast(ZString Ptr, @GeoList(GeoSel).LatStr(0)), Cast(ZString Ptr, @GeoList(GeoSel).LonStr(0)))
            Else
                PerformCitySearch()
            End If
        ElseIf k >= 32 And k <= 126 And SearchLen < 30 Then
            SearchBuf(SearchLen) = k
            SearchLen += 1
            SearchBuf(SearchLen) = 0
            GeoCount = 0
            NeedsRedraw = 1
        End If
        Exit Sub
    ElseIf ActiveModal <> MODAL_NONE Then
        If k = 27 Or k = 10 Or k = 32 Then
            ActiveModal = MODAL_NONE : NeedsRedraw = 1
        End If
        Exit Sub
    End If

    If ActiveMenu <> MENU_NONE Then
        Dim cnt As Integer = MenuCount(ActiveMenu)
        If k = 27 Then
            ActiveMenu = MENU_NONE : NeedsRedraw = 1
        ElseIf k = KEY_UP Then
            MenuSel = (MenuSel + cnt - 1) Mod cnt : NeedsRedraw = 1
        ElseIf k = KEY_DOWN Then
            MenuSel = (MenuSel + 1) Mod cnt : NeedsRedraw = 1
        ElseIf k = KEY_LEFT Then
            If ActiveMenu > 1 Then ActiveMenu -= 1 Else ActiveMenu = MENU_APP
            MenuSel = 0 : NeedsRedraw = 1
        ElseIf k = KEY_RIGHT Then
            If ActiveMenu < MENU_APP Then ActiveMenu += 1 Else ActiveMenu = MENU_LOC
            MenuSel = 0 : NeedsRedraw = 1
        ElseIf k = 10 Then
            ExecMenu(ActiveMenu, MenuSel)
        End If
        Exit Sub
    End If

    ' Main dashboard keys
    If k = 27 Then
        ActiveMenu = MENU_LOC : MenuSel = 0 : NeedsRedraw = 1
    ElseIf k = 113 Or k = 81 Or k = 17 Then ' q / Q / Ctrl+Q
        AppQuit = 1
    ElseIf k = 114 Or k = 82 Then ' r / R
        FetchWeather()
    ElseIf k = 117 Or k = 85 Then ' u / U
        UseCelsius = UseCelsius Xor 1 : NeedsRedraw = 1
    ElseIf k = 103 Or k = 71 Then ' g / G
        ActiveModal = MODAL_GALLERY : NeedsRedraw = 1
    ElseIf k = 108 Or k = 76 Then ' l / L
        ActiveModal = MODAL_SEARCH : SearchBuf(0) = 0 : SearchLen = 0 : GeoCount = 0 : GeoSel = 0 : NeedsRedraw = 1
    ElseIf k = KEY_LEFT Then
        If SelectedDay > 0 Then SelectedDay -= 1 : NeedsRedraw = 1
    ElseIf k = KEY_RIGHT Then
        If SelectedDay + 1 < DAY_COUNT Then SelectedDay += 1 : NeedsRedraw = 1
    End If
End Sub

' ============================================================================
' Entry Point
' ============================================================================
Sub hxp_main cdecl Alias "hxp_main" ()
    If SysGfxSetMode(3) <> 0 Then
        SysPrint(@!"WEATHER.HXP requires VBE 800x600x8 graphics mode.\n")
        SysExit(1)
    End If

    SysGfxPalette(0, 32, @PalRgb(0))

    MouseX = SCR_W \ 2
    MouseY = SCR_H \ 2
    PrevMouseY = MouseY
    PrevButtons = 0
    ActiveMenu = MENU_NONE
    ActiveModal = MODAL_NONE
    UseCelsius = 0
    HasData = 0
    SelectedDay = 7
    AppQuit = 0

    ' Default location: Mesa, Arizona
    StrCopyZ(@LocName(0), @"Mesa, AZ, US", 48)
    StrCopyZ(@LocLat(0), @"33.4152", 16)
    StrCopyZ(@LocLon(0), @"-111.8315", 16)
    SetStatus(@"Starting Home Weather...", COL_CYAN)

    RenderFullFrame()
    FetchWeather()
    RenderFullFrame()

    Do While AppQuit = 0
        Dim ms As HxpMouseState
        Dim mouseMoved As Integer = 0
        If SysGetMouse(@ms) > 0 Then
            If ms.DX <> 0 Or ms.DY <> 0 Then
                MouseX += ms.DX
                MouseY += ms.DY
                If MouseX < 0 Then MouseX = 0
                If MouseX >= SCR_W Then MouseX = SCR_W - 1
                If MouseY < 0 Then MouseY = 0
                If MouseY >= SCR_H Then MouseY = SCR_H - 1
                mouseMoved = 1
            End If
            If (ms.Buttons And 1) <> 0 And (PrevButtons And 1) = 0 Then
                HandleClick(MouseX, MouseY)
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
            RenderFullFrame()
        ElseIf mouseMoved <> 0 Then
            UpdateMouseCursorOnly()
        End If
        SysYield()
    Loop

    SysGfxSetMode(0)
    SysExit(0)
End Sub
