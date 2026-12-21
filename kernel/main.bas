' ============================================================================
' Home Kernel - Milestone 5
' Freestanding 32-bit x86 FreeBASIC (No C runtime / No OS libs)
' Subsystems:
'   - Higher-Half 4 KB Paging (0xC0000000+, 0x00000000..0x003FFFFF unmapped)
'   - 32 MB Physical Memory Manager (4 KB Frame Bitmap) & VMM
'   - Preemptive Priority Scheduler, Per-Task Virtual Consoles & Alt+T TaskMgr
'   - IDE/ATA PIO LBA28 Disk Driver (Primary Master 0x1F0..0x1F7)
'   - MBR Partition Table Reader & HouseFS (4 Enforced Floors, 8 Rooms)
'   - Ring 3 .HXP Program Loader (Isolated Page Directories + INT 0x80 Syscalls)
'   - Main Shell (Task 0) TeleBASIC Interpreter, Core Utilities & Full-Screen Editor
' ============================================================================

#define KERNEL_VIRT_BASE &hC0000000
#define VGA_MEMORY       &hC00B8000
#define VGA_COLS         80
#define VGA_ROWS         25
#define ACTIVE_ROW       24
#define PROMPT_LEN       6

' Standard VGA 16-color attributes
#define COLOR_BLACK      0
#define COLOR_BLUE       1
#define COLOR_GREEN      2
#define COLOR_CYAN       3
#define COLOR_RED        4
#define COLOR_MAGENTA    5
#define COLOR_BROWN      6
#define COLOR_LGRAY      7
#define COLOR_DGRAY      8
#define COLOR_LBLUE      9
#define COLOR_LGREEN     10
#define COLOR_LCYAN      11
#define COLOR_LRED       12
#define COLOR_LMAGENTA   13
#define COLOR_YELLOW     14
#define COLOR_WHITE      15

#define MAKE_COLOR(fg, bg) (((bg) Shl 4) Or ((fg) And &h0F))

' 8259A PIC Ports
#define PIC1_CMD         &h20
#define PIC1_DATA        &h21
#define PIC2_CMD         &hA0
#define PIC2_DATA        &hA1
#define PIC_EOI          &h20

' 8253/8254 PIT Ports & Frequency
#define PIT_CH0_DATA     &h40
#define PIT_CMD          &h43
#define PIT_BASE_HZ      1193182
#define PIT_TARGET_HZ    100

' PS/2 Keyboard Port
#define KBD_DATA_PORT    &h60

' 16550 UART Serial Port (COM1, IRQ4)
#define COM1_BASE        &h3F8
#define COM1_DATA        &h3F8
#define COM1_IER         &h3F9
#define COM1_FCR         &h3FA
#define COM1_LCR         &h3FB
#define COM1_MCR         &h3FC
#define COM1_LSR         &h3FD
#define COM1_MSR         &h3FE
#define COM1_SCR         &h3FF
#define SER_RX_BUF_SIZE  2048

' Primary IDE/ATA PIO Ports
#define ATA_DATA         &h1F0
#define ATA_ERROR        &h1F1
#define ATA_SECCOUNT     &h1F2
#define ATA_LBA_LO       &h1F3
#define ATA_LBA_MID      &h1F4
#define ATA_LBA_HI       &h1F5
#define ATA_DRIVE_HEAD   &h1F6
#define ATA_STATUS       &h1F7
#define ATA_CMD          &h1F7
#define ATA_ALT_STATUS   &h3F6

#define ATA_SR_BSY       &h80
#define ATA_SR_DRDY      &h40
#define ATA_SR_DF        &h20
#define ATA_SR_DRQ       &h08
#define ATA_SR_ERR       &h01

#define ATA_CMD_READ     &h20
#define ATA_CMD_WRITE    &h30
#define ATA_CMD_FLUSH    &hE7
#define ATA_CMD_IDENTIFY &hEC

#define ATA_SEC_BASE     &h170
#define ATA_SEC_CTRL     &h376
#define MAX_IDE_DRIVES   4

' Loadable Ring 0 Driver (.DRV) ABI & Blueprint Manifest (home.md Section 5.2)
#define DRV_MAX_MANIFEST 16
#define DRV_API_VERSION  1
#define DRV_ST_NONE      0
#define DRV_ST_OK        1
#define DRV_ST_MISSING   2
#define DRV_ST_BAD_ABI   3
#define DRV_ST_LOADED    4
#define DRV_ST_NO_HW     5
#define DRV_LOAD_BASE    &hD0000000
#define DRV_LOAD_LIMIT   &hD0400000
#define MMIO_VIRT_BASE   &hD0800000
#define MMIO_VIRT_LIMIT  &hD1000000

' PCI Configuration Space (Mechanism #1) & NIC Bridge
#define PCI_CONFIG_ADDR  &hCF8
#define PCI_CONFIG_DATA  &hCFC
#define PCI_MAX_DEVICES  32
#define NIC_MAX_FRAME    1518

' Special Keyboard Tokens (queued by IRQ1)
#define KEY_HOTKEY_HOME    &h81
#define KEY_HOTKEY_TASKMGR &h82
#define KEY_ARROW_UP       &h83
#define KEY_ARROW_DOWN     &h84
#define KEY_ARROW_LEFT     &h85
#define KEY_ARROW_RIGHT    &h86
#define KEY_HOME           &h87
#define KEY_END            &h88
#define KEY_DELETE         &h89
#define KEY_PGUP           &h8A
#define KEY_PGDN           &h8B
#define KEY_HOTKEY_CYCLE   &h8C

' Physical Memory Manager (Dynamic 4 MB..4 GB via BIOS E820 / INT 15h AH=0x88)
#define PMM_MAX_FRAMES     1048576
#define PMM_BITMAP_DWORDS  32768
#define PMM_LOW_LIMIT      8191
#define PMM_RESERVED_LOW   256
#define KMAP_TEMP_FRAME    8191
#define KMAP_TEMP_VIRT     &hC1FFF000
#define BOOT_MEM_INFO_VIRT &hC0005000
#define BOOT_E820_VIRT     &hC0005020
#define BOOT_MEM_MAGIC     &h4D454D48
#define PAGE_SIZE          4096

' Page Table Entry Flags
#define PAGE_PRESENT       &h01
#define PAGE_WRITABLE      &h02
#define PAGE_USER          &h04
#define PAGE_PWT           &h08
#define PAGE_PCD           &h10

' User Virtual Address Layout (home.md Section 4)
#define USER_LOAD_BASE     &h00400000
#define USER_STACK_BASE    &h00800000
#define USER_STACK_PAGES   8
#define USER_STACK_TOP     &h00807FF0

' Scheduler & Task Limits
#define MAX_TASKS          8
#define TASK_UNUSED        0
#define TASK_READY         1
#define TASK_RUNNING       2
#define TASK_DEAD          3

#define PRI_LOW            1
#define PRI_NORMAL         2
#define PRI_HIGH           3

' HouseFS Floors & Rooms (home.md Section 5)
#define NUM_FLOORS         4
#define NUM_ROOMS          8
#define HFS_MAX_DIR_SECTORS 32
#define HFS_MAX_DIR_BYTES   16384
#define HFS_MAX_FILE_BYTES  16384

#define ROOM_UTILITY       0
#define ROOM_BASEMENT      1
#define ROOM_SHELF         2
#define ROOM_DRAWER        3
#define ROOM_MEDIA         4
#define ROOM_ATTIC         5
#define ROOM_ENTRY         6
#define ROOM_GARAGE        7

#define HFS_FLAG_IN_USE    &h01
#define HFS_FLAG_READONLY  &h02
#define HFS_FLAG_NO_EXEC   &h04
#define HFS_FLAG_HIDDEN    &h08

' Room Policy Bits
#define RPOL_READONLY      &h01
#define RPOL_NO_EXEC       &h02
#define RPOL_HIDDEN        &h04
#define RPOL_QUARANTINE    &h08

' Input & Queue Capacities
#define KBD_QUEUE_SIZE     64
#define INPUT_MAX_LEN      116

' Syscall Numbers (INT 0x80)
#define SYS_EXIT             0
#define SYS_PRINT            1
#define SYS_PRINT_UINT       2
#define SYS_CLEAR            3
#define SYS_GET_TICKS        4
#define SYS_GET_KEY          5
#define SYS_YIELD            6
#define SYS_READ_FILE        7
#define SYS_WRITE_FILE       8
#define SYS_DELETE_FILE      9
#define SYS_GET_FILE_INFO    10
#define SYS_LIST_ROOM        11
#define SYS_GET_ARGS         12
#define SYS_SET_CURSOR       13
#define SYS_WRITE_AT         14
#define SYS_FILL_ROW         15
#define SYS_BLIT_SCREEN      16
#define SYS_GET_CONSOLE_INFO 17
#define SYS_DISK_INFO        18
#define SYS_DISK_WRITE_SEC   19
#define SYS_DISK_READ_SEC    20
#define SYS_REMOUNT_HFS      21
#define SYS_NET_INFO         22
#define SYS_NET_SEND         23
#define SYS_NET_RECV         24
#define SYS_TCP_OPEN         25
#define SYS_TCP_SEND         26
#define SYS_TCP_RECV         27
#define SYS_TCP_CLOSE        28
#define SYS_DNS_RESOLVE      29
#define SYS_MEM_INFO         30
#define SYS_TASK_INFO        31
#define SYS_FLOOR_INFO       32
#define SYS_BLIT_TRUECOLOR   33
#define SYS_FILE_OPEN        34
#define SYS_FILE_READ        35
#define SYS_FILE_WRITE       36
#define SYS_FILE_SEEK        37
#define SYS_FILE_CLOSE       38
#define SYS_GET_MOUSE        39
#define SYS_AUDIO_WRITE      40
#define SYS_AUDIO_STOP       41
#define SYS_AUDIO_FM         42
#define SYS_AUDIO_STATUS     43
#define SYS_GFX_SET_MODE     44
#define SYS_GFX_BLIT         45
#define SYS_GFX_PALETTE      46
#define SYS_GET_SCANCODE     47

#define HFS_MAX_OPEN_FILES   16
#define HFS_MODE_READ        1
#define HFS_MODE_WRITE       2
#define HFS_SEEK_SET         0
#define HFS_SEEK_CUR         1
#define HFS_SEEK_END         2
#define FLOPPY_RD_PHYS       &h00200000
#define FLOPPY_RD_VIRT       &hC0200000
#define FLOPPY_RD_F0_LBA     393
#define FLOPPY_RD_F1_LBA     793

' Syscall Validation Limits (hxp_dev_guide.md Section 5.1)
#define SYS_MAX_PATH_LEN     64
#define SYS_MAX_PRINT_LEN    4096
#define SYS_SCREEN_BYTES     4000
#define TASK_ARGS_MAX        80

' ============================================================================
' External NASM Symbols (kernel/entry.asm & kernel/isr.asm)
' ============================================================================
Declare Sub idt_load cdecl Alias "idt_load" (ByVal idtrPtr As UInteger)
Declare Function get_stub_addr cdecl Alias "get_stub_addr" (ByVal idx As UInteger) As UInteger
Declare Function get_syscall_stub_addr cdecl Alias "get_syscall_stub_addr" () As UInteger
Declare Function get_cr2 cdecl Alias "get_cr2" () As UInteger
Declare Function get_cr3 cdecl Alias "get_cr3" () As UInteger
Declare Sub load_cr3 cdecl Alias "load_cr3" (ByVal pdPhys As UInteger)
Declare Sub invlpg_addr cdecl Alias "invlpg_addr" (ByVal virtAddr As UInteger)
Declare Sub tss_init cdecl Alias "tss_init" ()
Declare Sub tss_set_esp0 cdecl Alias "tss_set_esp0" (ByVal esp0 As UInteger)
Declare Function get_boot_kstack_top cdecl Alias "get_boot_kstack_top" () As UInteger
Declare Function get_kernel_end_phys cdecl Alias "get_kernel_end_phys" () As UInteger
Declare Function get_boot_pt_virt cdecl Alias "get_boot_pt_virt" () As UInteger
Declare Sub Tcp_ReleaseOwner(ByVal tid As Integer)   ' kernel/net.bas (M8B Pass 4)
Declare Function Net_ParseIp(ByVal s As UByte Ptr, ByRef outIp As UInteger) As Integer

' ============================================================================
' Packed Hardware, Filesystem, and .HXP Structures
' ============================================================================
Type BootMemInfo Field = 1
    Magic       As UInteger
    Method      As UInteger
    EntryCount  As UInteger
    BootDrive   As UInteger
    ExtMemKb    As UInteger
    RamdiskSecs As UInteger
    RamdiskBase As UInteger
End Type

Type HxpDriveInfo Field = 1
    Present      As UInteger
    Letter       As UInteger
    TotalSectors As UInteger
    BootDrive    As UInteger
End Type

Type E820Entry Field = 1
    BaseLo    As UInteger
    BaseHi    As UInteger
    LenLo     As UInteger
    LenHi     As UInteger
    EntryType As UInteger
    AcpiAttr  As UInteger
End Type

Type IdtEntry Field = 1
    BaseLow  As UShort
    Selector As UShort
    Zero     As UByte
    Flags    As UByte
    BaseHigh As UShort
End Type

Type IdtPtr Field = 1
    Limit As UShort
    Base  As UInteger
End Type

Type InterruptFrame Field = 1
    gs        As UInteger
    fs        As UInteger
    es        As UInteger
    ds        As UInteger
    edi       As UInteger
    esi       As UInteger
    ebp       As UInteger
    esp_dummy As UInteger
    ebx       As UInteger
    edx       As UInteger
    ecx       As UInteger
    eax       As UInteger
    int_no    As UInteger
    err_code  As UInteger
    eip       As UInteger
    cs        As UInteger
    eflags    As UInteger
End Type

Type MbrPartEntry Field = 1
    BootFlag    As UByte
    ChsStart0   As UByte
    ChsStart1   As UByte
    ChsStart2   As UByte
    PartType    As UByte
    ChsEnd0     As UByte
    ChsEnd1     As UByte
    ChsEnd2     As UByte
    StartLba    As UInteger
    SectorCount As UInteger
End Type

Type HouseFsSuperblock Field = 1
    Magic(0 To 7)      As UByte
    Version            As UShort
    FloorId            As UByte
    FloorFlags         As UByte
    TotalSectors       As UInteger
    DirStartSector     As UInteger
    DirSectorCount     As UInteger
    DataStartSector    As UInteger
    NextFreeSector     As UInteger
    FloorName(0 To 15) As UByte
    BitmapStartSector  As UInteger
    BitmapSectorCount  As UInteger
    DirChecksum        As UInteger
    SbChecksum         As UInteger
End Type

Type HouseFsEntry Field = 1
    Flags           As UByte
    RoomId          As UByte
    Reserved        As UShort
    StartSector     As UInteger
    SectorCount     As UInteger
    ByteSize        As UInteger
    NameBuf(0 To 31) As UByte
    Pad(0 To 15)    As UByte
End Type

Type HxpHeader Field = 1
    Magic(0 To 3)   As UByte
    Version         As UShort
    Flags           As UShort
    EntryOffset     As UInteger
    CodeSize        As UInteger
    DataSize        As UInteger
    BssSize         As UInteger
    RoomPermissions As UInteger
    Priority        As UInteger
End Type

Type HxpFileInfo Field = 1
    ByteSize As UInteger
    Flags    As UInteger
    RoomId   As UInteger
    Policy   As UInteger
End Type

Type HxpDirEntry Field = 1
    NameBuf(0 To 31) As UByte
    ByteSize         As UInteger
    Flags            As UInteger
End Type

Type DrvHeader Field = 1
    Magic(0 To 3) As UByte
    Version       As UShort
    Flags         As UShort
    EntryOffset   As UInteger
    CodeSize      As UInteger
    DataSize      As UInteger
    BssSize       As UInteger
    ApiVersion    As UInteger
    LoadBase      As UInteger   ' 0 = default 0xD0000000
End Type

Type IdeDriveInfo
    Present      As UByte
    Letter       As UByte
    IsSlave      As UByte
    Pad0         As UByte
    IoBase       As UShort
    CtrlBase     As UShort
    TotalSectors As UInteger
    Model(0 To 40) As UByte
End Type

Type DrvManifestEntry
    Status        As UByte
    NameBuf(0 To 31) As UByte
    CodeSize      As UInteger
    ApiVersion    As UInteger
    LoadBase      As UInteger
    PageCount     As UInteger
End Type

Type PciDeviceInfo
    Bus       As UByte
    Dev       As UByte
    Func      As UByte
    IrqLine   As UByte
    VendorId  As UShort
    DeviceId  As UShort
    ClassCode As UByte
    SubClass  As UByte
    ProgIf    As UByte
    HeaderTyp As UByte
    Bar0      As UInteger
End Type

Type NicOps Field = 1
    NameBuf(0 To 15) As UByte
    Mac(0 To 5)      As UByte
    IrqLine          As UByte
    Flags            As UByte
    SendFn           As UInteger
    PollFn           As UInteger
End Type

Type AudioOps Field = 1
    NameBuf(0 To 15) As UByte
    IrqLine          As UByte
    DmaChannel       As UByte
    Flags            As UShort
    WritePcmFn       As UInteger
    StopFn           As UInteger
    FmWriteFn        As UInteger
    StatusFn         As UInteger
End Type

Type DrvKernelApi Field = 1
    ApiVersion    As UInteger  ' +0
    PciRead32     As UInteger  ' +4
    PciWrite32    As UInteger  ' +8
    AllocDmaPage  As UInteger  ' +12
    FreeDmaPage   As UInteger  ' +16
    RegisterNic   As UInteger  ' +20
    GetTicks      As UInteger  ' +24
    RegisterIrq   As UInteger  ' +28
    InjectMouse   As UInteger  ' +32
    InjectKey     As UInteger  ' +36
    RegisterAudio As UInteger  ' +40
    RegisterUsb   As UInteger  ' +44
    MapMmio       As UInteger  ' +48
End Type

Type UsbOps Field = 1
    NameBuf(0 To 15) As UByte
    IrqLine          As UByte
    DevCount         As UByte
    Flags            As UShort
    PollFn           As UInteger
    ReadSecFn        As UInteger
    WriteSecFn       As UInteger
    InfoFn           As UInteger
End Type

Type HxpTermCell Field = 1
    Ch    As UByte
    Flags As UByte
    Pad0  As UShort
    FgRgb As UInteger
    BgRgb As UInteger
End Type

Type HxpNetInfo Field = 1
    Present   As UInteger
    Mac(0 To 5) As UByte
    Pad0      As UShort
    TxPackets As UInteger
    RxPackets As UInteger
    NameBuf(0 To 15) As UByte
End Type

Type HxpMemInfo Field = 1
    TotalFrames As UInteger
    FreeFrames  As UInteger
    UsedFrames  As UInteger
    MaxFrame    As UInteger
    Cr3Phys     As UInteger
    Ticks       As UInteger
    Method      As UInteger
    Reserved    As UInteger
End Type

Type HxpTaskInfo Field = 1
    Id          As UInteger
    State       As UInteger
    Priority    As UInteger
    IsUser      As UInteger
    PdPhys      As UInteger
    CpuTicks    As UInteger
    NameBuf(0 To 15) As UByte
End Type

Type HxpFloorInfo Field = 1
    FloorIdx     As UInteger
    Mounted      As UInteger
    PartType     As UInteger
    FsVersion    As UInteger
    StartLba     As UInteger
    TotalSectors As UInteger
    UsedSectors  As UInteger
    DirChecksum  As UInteger
    NameBuf(0 To 15) As UByte
End Type

Type HxpMouseState Field = 1
    X       As Integer
    Y       As Integer
    DX      As Integer
    DY      As Integer
    Buttons As UInteger
    Wheel   As Integer
End Type

Type FloorMount
    Mounted           As UByte
    PartType          As UByte
    FloorId           As UByte
    FsVersion         As UByte
    StartLba          As UInteger
    TotalSectors      As UInteger
    DirStartSector    As UInteger
    DirSectorCount    As UInteger
    DataStartSector   As UInteger
    NextFreeSector    As UInteger
    BitmapStartSector As UInteger
    BitmapSectorCount As UInteger
    DirChecksum       As UInteger
    UsedSectors       As UInteger
    FloorName(0 To 15) As UByte
End Type

Type TaskControlBlock
    Id              As Integer
    State           As UByte
    Priority        As UByte
    SliceLeft       As UByte
    IsUser          As UByte
    VConRow         As UByte
    VConCol         As UByte
    VConAttr        As UByte
    KeyHead         As UByte
    KeyTail         As UByte
    ScanHead        As UByte
    ScanTail        As UByte
    SavedEsp        As UInteger
    KernelStackTop  As UInteger
    StackPhys       As UInteger
    VConPhys        As UInteger
    VConBuf         As UShort Ptr
    PdPhys          As UInteger
    RoomPermissions As UInteger
    CpuTicks        As UInteger
    NameBuf(0 To 15) As UByte
    KeyBuf(0 To 15)  As UByte
    ScanBuf(0 To 31) As UShort
    ArgsBuf(0 To TASK_ARGS_MAX - 1) As UByte
End Type

' ============================================================================
' Global Kernel State (.bss, zeroed by entry.asm)
' ============================================================================
Dim Shared IdtTable(0 To 255) As IdtEntry
Dim Shared IdtDescriptor As IdtPtr

Dim Shared SystemTicks As UInteger

' Physical Memory Manager Bitmap (Up to 4 GB RAM = 128 KB in .bss)
Dim Shared PmmBitmap(0 To PMM_BITMAP_DWORDS - 1) As UInteger
Dim Shared PmmTotalFrames As UInteger
Dim Shared PmmFreeFrames As UInteger
Dim Shared PmmUsedFrames As UInteger
Dim Shared PmmMaxFrame As UInteger
Dim Shared PmmMethod As UInteger
Dim Shared BootDriveNum As UByte
Dim Shared RamdiskSecs As UInteger
Dim Shared RamdiskBasePhys As UInteger
Dim Shared FloppyFloor0 As UByte
Dim Shared KernelPdPhys As UInteger
Dim Shared KernelPdVirt As UInteger Ptr
Dim Shared BootPtVirt As UInteger Ptr

' Multitasking & Virtual Console State
Dim Shared Tasks(0 To MAX_TASKS - 1) As TaskControlBlock
Dim Shared CurrentTask As Integer
Dim Shared FocusedTask As Integer
Dim Shared SchedEnabled As UByte

' ASCII Task Manager UI State
Dim Shared TaskMgrOpen As UByte
Dim Shared TaskMgrSelected As Integer
Dim Shared TaskMgrDirty As UByte
Dim Shared TaskMgrLastRefresh As UInteger
Dim Shared TaskMgrBuf(0 To (VGA_COLS * VGA_ROWS) - 1) As UShort

' Keyboard Ring Buffer & Modifier Flags
Dim Shared KbdQueue(0 To KBD_QUEUE_SIZE - 1) As UByte
Dim Shared KbdHead As UByte
Dim Shared KbdTail As UByte
Dim Shared KbdShift As UByte
Dim Shared KbdCtrl As UByte
Dim Shared KbdAlt As UByte
Dim Shared KbdCapsLock As UByte
Dim Shared KbdNumLock As UByte
Dim Shared KbdExtended As UByte

' PS/2 Mouse State (IRQ12)
Dim Shared MousePresent As UByte
Dim Shared MouseCycle   As UByte
Dim Shared MousePkt(0 To 2) As UByte
Dim Shared MousePxX     As Integer
Dim Shared MousePxY     As Integer
Dim Shared MouseCellX   As Integer
Dim Shared MouseCellY   As Integer
Dim Shared MouseDX      As Integer
Dim Shared MouseDY      As Integer
Dim Shared MouseButtons As UInteger
Dim Shared MouseIrqCount As UInteger
Dim Shared MouseLastRaw  As UByte
Dim Shared MouseDbgCfg   As UByte
Dim Shared MouseDbgF6    As UByte
Dim Shared MouseDbgF4    As UByte

' 82077AA Floppy Controller State (IRQ6)
Dim Shared FdcIrqFlag      As UByte
Dim Shared FdcInited       As UByte
Dim Shared FdcMotorRunning As UByte
Dim Shared FdcCurCyl       As Integer
Dim Shared FdcMotorTimer   As UInteger


' 16550 UART COM1 State (IRQ4)
Dim Shared SerialPresent As UByte
Dim Shared SerRxBuf(0 To SER_RX_BUF_SIZE - 1) As UByte
Dim Shared SerRxHead     As UInteger
Dim Shared SerRxTail     As UInteger
Dim Shared SerRxBytes    As UInteger
Dim Shared SerTxBytes    As UInteger

' Task 0 Bottom-Line Input Buffer (Row 24)
Dim Shared InputBuf(0 To INPUT_MAX_LEN) As UByte
Dim Shared InputLen As UByte

' ATA PIO & HouseFS Mount State
Dim Shared AtaPresent As UByte
Dim Shared AtaTotalSectors As UInteger
Dim Shared AtaModel(0 To 40) As UByte
Dim Shared Floors(0 To NUM_FLOORS - 1) As FloorMount
Dim Shared IdeDrives(0 To MAX_IDE_DRIVES - 1) As IdeDriveInfo

' DRAWER:BLUEPRNT.TXT System Configuration & Driver Allow-List (.bss)
Dim Shared BlueprintLoaded As UByte
Dim Shared HouseName(0 To 23) As UByte
Dim Shared PatioEnabled As UByte
Dim Shared MailboxEnabled As UByte
Dim Shared ConsoleHiResCfg As UByte
Dim Shared BpNetModeDhcp   As UByte
Dim Shared BpNetHasIp      As UByte
Dim Shared BpNetHasMask    As UByte
Dim Shared BpNetHasGw      As UByte
Dim Shared BpNetHasDns     As UByte
Dim Shared BpNetIp         As UInteger
Dim Shared BpNetMask       As UInteger
Dim Shared BpNetGw         As UInteger
Dim Shared BpNetDns        As UInteger
Dim Shared HiResActive As UByte
Dim Shared HiResShadowMode As UByte
Dim Shared GfxOwnerTask As Integer
Dim Shared GfxMode As UByte
Dim Shared GfxActive As UByte
Dim Shared ConCols As UByte
Dim Shared ConRows As UByte
Dim Shared ConActiveRow As UByte
Dim Shared VConMem(0 To MAX_TASKS - 1, 0 To 6143) As UShort
Dim Shared DrvCount As Integer
Dim Shared DrvList(0 To DRV_MAX_MANIFEST - 1) As DrvManifestEntry
Dim Shared DrvLoadedPages As UInteger
Dim Shared MmioNextVirt As UInteger

' PCI & Active NIC Bridge State (.bss)
Dim Shared PciCount As Integer
Dim Shared PciDevs(0 To PCI_MAX_DEVICES - 1) As PciDeviceInfo
Dim Shared NicPresent As UByte
Dim Shared NicCur As NicOps
Dim Shared NicTxPackets As UInteger
Dim Shared NicRxPackets As UInteger
Dim Shared NetFrameBuf(0 To 1535) As UByte
Dim Shared KernelDrvApi As DrvKernelApi
Dim Shared DrvIrqHandlers(0 To 15) As UInteger
Dim Shared AudioPresent As UByte
Dim Shared AudioCur As AudioOps
Dim Shared UsbPresent As UByte
Dim Shared UsbCur As UsbOps

' Shared Kernel Sector & File I/O Scratch Buffers (.bss)
Dim Shared SectorBuf(0 To 511) As UByte
Dim Shared DirBuf(0 To HFS_MAX_DIR_BYTES - 1) As UByte
Dim Shared FileIoBuf(0 To HFS_MAX_FILE_BYTES - 1) As UByte

Type HfsFileHandle
    InUse        As UByte
    Mode         As UByte
    RoomId       As UByte
    FloorIdx     As UByte
    OwnerTask    As Integer
    DirSlot      As Integer
    StartSector  As UInteger
    AllocSectors As UInteger
    FileSize     As UInteger
    Pos          As UInteger
    OldStart     As UInteger
    OldCount     As UInteger
    NameBuf(0 To 31) As UByte
End Type

Dim Shared HfsHandles(0 To HFS_MAX_OPEN_FILES - 1) As HfsFileHandle

' ============================================================================
' Scancode Set 1 Lookup Tables (.data)
' ============================================================================
Dim Shared KeyMapLower(0 To 57) As UByte = { _
    0, 27, 49, 50, 51, 52, 53, 54, 55, 56, 57, 48, _
    45, 61, 8, 9, 113, 119, 101, 114, 116, 121, 117, 105, _
    111, 112, 91, 93, 10, 0, 97, 115, 100, 102, 103, 104, _
    106, 107, 108, 59, 39, 96, 0, 92, 122, 120, 99, 118, _
    98, 110, 109, 44, 46, 47, 0, 42, 0, 32 _
}

Dim Shared KeyMapUpper(0 To 57) As UByte = { _
    0, 27, 33, 64, 35, 36, 37, 94, 38, 42, 40, 41, _
    95, 43, 8, 9, 81, 87, 69, 82, 84, 89, 85, 73, _
    79, 80, 123, 125, 10, 0, 65, 83, 68, 70, 71, 72, _
    74, 75, 76, 58, 34, 126, 0, 124, 90, 88, 67, 86, _
    66, 78, 77, 60, 62, 63, 0, 42, 0, 32 _
}

' ============================================================================
' Low-Level CPU & Port I/O Helpers
' ============================================================================
Sub OutB(ByVal port As UShort, ByVal value As UByte)
    Asm
        mov dx, [port]
        mov al, [value]
        out dx, al
    End Asm
End Sub

Function InB(ByVal port As UShort) As UByte
    Dim valOut As UByte
    Asm
        mov dx, [port]
        in al, dx
        mov [valOut], al
    End Asm
    Return valOut
End Function

Sub OutW(ByVal port As UShort, ByVal value As UShort)
    Asm
        mov dx, [port]
        mov ax, [value]
        out dx, ax
    End Asm
End Sub

Function InW(ByVal port As UShort) As UShort
    Dim valOut As UShort
    Asm
        mov dx, [port]
        in ax, dx
        mov [valOut], ax
    End Asm
    Return valOut
End Function

Sub OutL(ByVal port As UShort, ByVal value As UInteger)
    Asm
        mov dx, [port]
        mov eax, [value]
        out dx, eax
    End Asm
End Sub

Function InL(ByVal port As UShort) As UInteger
    Dim valOut As UInteger
    Asm
        mov dx, [port]
        in eax, dx
        mov [valOut], eax
    End Asm
    Return valOut
End Function

Sub IoWait()
    OutB(&h80, 0)
End Sub

Sub Cpu_EnableInterrupts()
    Asm
        sti
    End Asm
End Sub

Sub Cpu_DisableInterrupts()
    Asm
        cli
    End Asm
End Sub

Function Cpu_SaveFlagsCli() As UInteger
    Dim flagsOut As UInteger
    Asm
        pushfd
        pop eax
        cli
        mov [flagsOut], eax
    End Asm
    Return flagsOut
End Function

Sub Cpu_RestoreFlags(ByVal savedFlags As UInteger)
    Asm
        mov eax, [savedFlags]
        push eax
        popfd
    End Asm
End Sub

Sub Cpu_Halt()
    Asm
        hlt
    End Asm
End Sub

Sub MemZero32(ByVal dst As UInteger Ptr, ByVal dwordCount As UInteger)
    For i As UInteger = 0 To dwordCount - 1
        dst[i] = 0
    Next
End Sub

Sub MemCopyBytes(ByVal dst As UByte Ptr, ByVal src As UByte Ptr, ByVal byteCount As UInteger)
    For i As UInteger = 0 To byteCount - 1
        dst[i] = src[i]
    Next
End Sub

Sub CopyName(ByVal dst As UByte Ptr, ByVal src As ZString Ptr)
    Dim sp As UByte Ptr = Cast(UByte Ptr, src)
    Dim i As Integer = 0
    While i < 15 And sp[i] <> 0
        dst[i] = sp[i]
        i += 1
    Wend
    dst[i] = 0
End Sub

Sub CopyName32Upper(ByVal dst As UByte Ptr, ByVal src As UByte Ptr)
    Dim i As Integer = 0
    While i < 31 And src[i] <> 0
        Dim ch As UByte = src[i]
        If ch >= 97 And ch <= 122 Then ch -= 32
        dst[i] = ch
        i += 1
    Wend
    While i < 32
        dst[i] = 0
        i += 1
    Wend
End Sub

' ============================================================================
' Physical Memory Manager (Dynamic 4 MB..4 GB via BIOS E820 / INT 15h AH=0x88)
' ============================================================================
Sub Pmm_SetBit(ByVal frameIdx As UInteger)
    If frameIdx >= PMM_MAX_FRAMES Then Exit Sub
    Dim dIdx As UInteger = frameIdx Shr 5
    Dim bIdx As UInteger = frameIdx And 31
    PmmBitmap(dIdx) = PmmBitmap(dIdx) Or (CUInt(1) Shl bIdx)
End Sub

Sub Pmm_ClearBit(ByVal frameIdx As UInteger)
    If frameIdx >= PMM_MAX_FRAMES Then Exit Sub
    Dim dIdx As UInteger = frameIdx Shr 5
    Dim bIdx As UInteger = frameIdx And 31
    PmmBitmap(dIdx) = PmmBitmap(dIdx) And (Not (CUInt(1) Shl bIdx))
End Sub

Function Pmm_TestBit(ByVal frameIdx As UInteger) As Integer
    If frameIdx >= PMM_MAX_FRAMES Then Return 1
    Dim dIdx As UInteger = frameIdx Shr 5
    Dim bIdx As UInteger = frameIdx And 31
    If (PmmBitmap(dIdx) And (CUInt(1) Shl bIdx)) <> 0 Then Return 1
    Return 0
End Function

Function Vmm_MapTemp(ByVal physAddr As UInteger) As UByte Ptr
    BootPtVirt[KMAP_TEMP_FRAME] = (physAddr And &hFFFFF000) Or PAGE_PRESENT Or PAGE_WRITABLE
    invlpg_addr(KMAP_TEMP_VIRT)
    Return Cast(UByte Ptr, KMAP_TEMP_VIRT)
End Function

Sub Pmm_ZeroPhysFrame(ByVal physAddr As UInteger)
    If physAddr < &h01FFF000 Then
        MemZero32(Cast(UInteger Ptr, KERNEL_VIRT_BASE + physAddr), 1024)
    Else
        Dim savedFlags As UInteger = Cpu_SaveFlagsCli()
        Dim tmp As UInteger Ptr = Cast(UInteger Ptr, Vmm_MapTemp(physAddr))
        MemZero32(tmp, 1024)
        Cpu_RestoreFlags(savedFlags)
    End If
End Sub

Sub Pmm_CopyToPhysFrame(ByVal physAddr As UInteger, ByVal srcBuf As UByte Ptr, ByVal byteCount As UInteger)
    If byteCount = 0 Then Exit Sub
    If byteCount > PAGE_SIZE Then byteCount = PAGE_SIZE
    If physAddr < &h01FFF000 Then
        MemCopyBytes(Cast(UByte Ptr, KERNEL_VIRT_BASE + physAddr), srcBuf, byteCount)
    Else
        Dim savedFlags As UInteger = Cpu_SaveFlagsCli()
        Dim tmp As UByte Ptr = Vmm_MapTemp(physAddr)
        MemCopyBytes(tmp, srcBuf, byteCount)
        Cpu_RestoreFlags(savedFlags)
    End If
End Sub

Sub Pmm_FreeRegion(ByVal startFrame As UInteger, ByVal endFrame As UInteger)
    If endFrame > PMM_MAX_FRAMES Then endFrame = PMM_MAX_FRAMES
    If startFrame >= endFrame Then Exit Sub
    For f As UInteger = startFrame To endFrame - 1
        Pmm_ClearBit(f)
    Next
    If endFrame > PmmMaxFrame Then PmmMaxFrame = endFrame
End Sub

Sub Pmm_ReserveRegion(ByVal startFrame As UInteger, ByVal endFrame As UInteger)
    If endFrame > PMM_MAX_FRAMES Then endFrame = PMM_MAX_FRAMES
    If startFrame >= endFrame Then Exit Sub
    For f As UInteger = startFrame To endFrame - 1
        Pmm_SetBit(f)
    Next
End Sub

Sub Pmm_Init()
    ' 1. Mark ALL 4 GB (1,048,576 frames) reserved by default
    For i As UInteger = 0 To PMM_BITMAP_DWORDS - 1
        PmmBitmap(i) = &hFFFFFFFF
    Next

    KernelPdPhys = get_cr3()
    KernelPdVirt = Cast(UInteger Ptr, KERNEL_VIRT_BASE + KernelPdPhys)
    BootPtVirt   = Cast(UInteger Ptr, get_boot_pt_virt())
    PmmMaxFrame  = PMM_RESERVED_LOW
    PmmMethod    = 0
    BootDriveNum = &h80

    Dim info As BootMemInfo Ptr = Cast(BootMemInfo Ptr, BOOT_MEM_INFO_VIRT)
    If info->Magic = BOOT_MEM_MAGIC Then
        PmmMethod    = info->Method
        BootDriveNum = CUByte(info->BootDrive And &hFF)
        RamdiskSecs     = info->RamdiskSecs
        RamdiskBasePhys = info->RamdiskBase
        If RamdiskBasePhys = 0 Then RamdiskBasePhys = FLOPPY_RD_PHYS

        If info->Method = 1 And info->EntryCount > 0 Then
            Dim ents As E820Entry Ptr = Cast(E820Entry Ptr, BOOT_E820_VIRT)
            Dim cnt As UInteger = info->EntryCount
            If cnt > 64 Then cnt = 64

            ' Pass A: Free verified usable (Type = 1) regions clamped to 4 GB
            For i As UInteger = 0 To cnt - 1
                If ents[i].EntryType = 1 And ents[i].BaseHi = 0 Then
                    Dim regStart As UInteger = ents[i].BaseLo
                    Dim regEnd   As UInteger
                    If ents[i].LenHi <> 0 Then
                        regEnd = &hFFFFFFFF
                    Else
                        regEnd = regStart + ents[i].LenLo
                        If regEnd < regStart Then regEnd = &hFFFFFFFF
                    End If
                    Dim fStart As UInteger = (regStart + 4095) Shr 12
                    If regStart > &hFFFFF000 Then fStart = PMM_MAX_FRAMES
                    Dim fEnd   As UInteger = regEnd Shr 12
                    If regEnd = &hFFFFFFFF Then fEnd = PMM_MAX_FRAMES
                    Pmm_FreeRegion(fStart, fEnd)
                End If
            Next

            ' Pass B: Re-reserve any non-usable (Type != 1) overlapping firmware regions
            For i As UInteger = 0 To cnt - 1
                If ents[i].EntryType <> 1 And ents[i].BaseHi = 0 Then
                    Dim regStart As UInteger = ents[i].BaseLo
                    Dim regEnd   As UInteger
                    If ents[i].LenHi <> 0 Then
                        regEnd = &hFFFFFFFF
                    Else
                        regEnd = regStart + ents[i].LenLo
                        If regEnd < regStart Then regEnd = &hFFFFFFFF
                    End If
                    Dim fStart As UInteger = regStart Shr 12
                    Dim fEnd   As UInteger = (regEnd + 4095) Shr 12
                    If regEnd > &hFFFFF000 Then fEnd = PMM_MAX_FRAMES
                    Pmm_ReserveRegion(fStart, fEnd)
                End If
            Next
        ElseIf info->Method = 2 And info->ExtMemKb > 0 Then
            ' Legacy INT 15h AH=0x88: ExtMemKb above 1 MB
            Dim extFrames As UInteger = info->ExtMemKb \ 4
            Pmm_FreeRegion(PMM_RESERVED_LOW, PMM_RESERVED_LOW + extFrames)
        Else
            ' Safe 4 MB fallback
            Pmm_FreeRegion(PMM_RESERVED_LOW, 1024)
        End If
    Else
        Pmm_FreeRegion(PMM_RESERVED_LOW, 1024)
    End If

    ' Explicitly re-reserve low 1 MB, kernel + .bss end, and KMAP_TEMP_FRAME
    Dim kEndFrames As UInteger = (get_kernel_end_phys() + 4095) Shr 12
    If kEndFrames < PMM_RESERVED_LOW Then kEndFrames = PMM_RESERVED_LOW
    Pmm_ReserveRegion(0, kEndFrames)
    Pmm_SetBit(KMAP_TEMP_FRAME)
    If RamdiskSecs > 0 Then
        If RamdiskBasePhys = 0 Then RamdiskBasePhys = FLOPPY_RD_PHYS
        Dim rdFrames As UInteger = ((RamdiskSecs * 512) + 4095) Shr 12
        Pmm_ReserveRegion(RamdiskBasePhys Shr 12, (RamdiskBasePhys Shr 12) + rdFrames)
    End If

    ' Count exact free frames
    PmmFreeFrames = 0
    Dim scanDwords As UInteger = (PmmMaxFrame + 31) Shr 5
    If scanDwords > PMM_BITMAP_DWORDS Then scanDwords = PMM_BITMAP_DWORDS
    For d As UInteger = 0 To scanDwords - 1
        If PmmBitmap(d) <> &hFFFFFFFF Then
            For b As UInteger = 0 To 31
                Dim fIdx As UInteger = (d Shl 5) + b
                If fIdx < PmmMaxFrame Then
                    If (PmmBitmap(d) And (CUInt(1) Shl b)) = 0 Then
                        PmmFreeFrames += 1
                    End If
                End If
            Next
        End If
    Next

    PmmUsedFrames  = kEndFrames
    PmmTotalFrames = PmmFreeFrames + PmmUsedFrames
End Sub

Function Pmm_AllocRange(ByVal maxDwords As UInteger) As UInteger
    Dim limitD As UInteger = (PmmMaxFrame + 31) Shr 5
    If maxDwords < limitD Then limitD = maxDwords
    If limitD > PMM_BITMAP_DWORDS Then limitD = PMM_BITMAP_DWORDS

    For d As UInteger = 0 To limitD - 1
        If PmmBitmap(d) <> &hFFFFFFFF Then
            For b As UInteger = 0 To 31
                Dim mask As UInteger = CUInt(1) Shl b
                If (PmmBitmap(d) And mask) = 0 Then
                    Dim fIdx As UInteger = (d Shl 5) + b
                    If fIdx < PmmMaxFrame Then
                        PmmBitmap(d) = PmmBitmap(d) Or mask
                        PmmUsedFrames += 1
                        If PmmFreeFrames > 0 Then PmmFreeFrames -= 1
                        Dim physAddr As UInteger = fIdx Shl 12
                        Pmm_ZeroPhysFrame(physAddr)
                        Return physAddr
                    End If
                End If
            Next
        End If
    Next
    Return 0
End Function

' Allocates strictly inside the 32 MB direct-mapped kernel window (for PDs, PTs, kstacks, vcons)
Function Pmm_AllocLowFrame() As UInteger
    Return Pmm_AllocRange(256)
End Function

' Allocates from anywhere in detected physical RAM (4 MB..4 GB) for Ring 3 user pages
Function Pmm_AllocFrame() As UInteger
    Return Pmm_AllocRange(PMM_BITMAP_DWORDS)
End Function

Sub Pmm_FreeFrame(ByVal physAddr As UInteger)
    Dim frameIdx As UInteger = physAddr Shr 12
    If frameIdx < PMM_RESERVED_LOW Or frameIdx >= PmmMaxFrame Or frameIdx = KMAP_TEMP_FRAME Then Exit Sub
    If Pmm_TestBit(frameIdx) <> 0 Then
        Pmm_ClearBit(frameIdx)
        If PmmUsedFrames > 0 Then PmmUsedFrames -= 1
        PmmFreeFrames += 1
    End If
End Sub

' ============================================================================
' Virtual Memory Manager (4 KB Paging & Isolated Per-Task Address Spaces)
' ============================================================================
Function Vmm_MapPage(ByVal pdVirt As UInteger Ptr, ByVal virtAddr As UInteger, ByVal physAddr As UInteger, ByVal flags As UInteger) As Integer
    Dim pdeIdx As UInteger = virtAddr Shr 22
    Dim pteIdx As UInteger = (virtAddr Shr 12) And &h3FF
    Dim ptVirt As UInteger Ptr

    If (pdVirt[pdeIdx] And PAGE_PRESENT) = 0 Then
        Dim newPtPhys As UInteger = Pmm_AllocLowFrame()
        If newPtPhys = 0 Then Return 0
        pdVirt[pdeIdx] = newPtPhys Or (flags And &h07) Or PAGE_PRESENT Or PAGE_WRITABLE
        ptVirt = Cast(UInteger Ptr, KERNEL_VIRT_BASE + newPtPhys)
    Else
        Dim existingPtPhys As UInteger = pdVirt[pdeIdx] And &hFFFFF000
        ptVirt = Cast(UInteger Ptr, KERNEL_VIRT_BASE + existingPtPhys)
    End If

    ptVirt[pteIdx] = (physAddr And &hFFFFF000) Or (flags And &hFFF) Or PAGE_PRESENT
    invlpg_addr(virtAddr)
    Return 1
End Function

Sub Vmm_UnmapPage(ByVal pdVirt As UInteger Ptr, ByVal virtAddr As UInteger)
    Dim pdeIdx As UInteger = virtAddr Shr 22
    Dim pteIdx As UInteger = (virtAddr Shr 12) And &h3FF

    If (pdVirt[pdeIdx] And PAGE_PRESENT) = 0 Then Exit Sub
    Dim ptPhys As UInteger = pdVirt[pdeIdx] And &hFFFFF000
    Dim ptVirt As UInteger Ptr = Cast(UInteger Ptr, KERNEL_VIRT_BASE + ptPhys)
    ptVirt[pteIdx] = 0
    invlpg_addr(virtAddr)
End Sub

Function Vmm_GetPhysAddr(ByVal pdVirt As UInteger Ptr, ByVal virtAddr As UInteger) As UInteger
    Dim pdeIdx As UInteger = virtAddr Shr 22
    Dim pteIdx As UInteger = (virtAddr Shr 12) And &h3FF

    If (pdVirt[pdeIdx] And PAGE_PRESENT) = 0 Then Return 0
    Dim ptPhys As UInteger = pdVirt[pdeIdx] And &hFFFFF000
    Dim ptVirt As UInteger Ptr = Cast(UInteger Ptr, KERNEL_VIRT_BASE + ptPhys)
    If (ptVirt[pteIdx] And PAGE_PRESENT) = 0 Then Return 0

    Return (ptVirt[pteIdx] And &hFFFFF000) Or (virtAddr And &hFFF)
End Function

Function Vmm_CreateUserPd() As UInteger
    Dim newPdPhys As UInteger = Pmm_AllocLowFrame()
    If newPdPhys = 0 Then Return 0

    Dim newPdVirt As UInteger Ptr = Cast(UInteger Ptr, KERNEL_VIRT_BASE + newPdPhys)
    ' Copy higher-half kernel mappings (PDE 768..1023 = 0xC0000000..0xFFFFFFFF)
    For pde As Integer = 768 To 1023
        newPdVirt[pde] = KernelPdVirt[pde]
    Next
    Return newPdPhys
End Function

Sub Vmm_DestroyUserPd(ByVal pdPhys As UInteger)
    If pdPhys = 0 Or pdPhys = KernelPdPhys Then Exit Sub
    Dim pdVirt As UInteger Ptr = Cast(UInteger Ptr, KERNEL_VIRT_BASE + pdPhys)

    ' Reclaim all user-space frames and user page tables (PDE 1..767)
    For pde As Integer = 1 To 767
        If (pdVirt[pde] And PAGE_PRESENT) <> 0 Then
            Dim ptPhys As UInteger = pdVirt[pde] And &hFFFFF000
            Dim ptVirt As UInteger Ptr = Cast(UInteger Ptr, KERNEL_VIRT_BASE + ptPhys)
            For pte As Integer = 0 To 1023
                If (ptVirt[pte] And PAGE_PRESENT) <> 0 Then
                    Pmm_FreeFrame(ptVirt[pte] And &hFFFFF000)
                End If
            Next
            Pmm_FreeFrame(ptPhys)
            pdVirt[pde] = 0
        End If
    Next

    Pmm_FreeFrame(pdPhys)
End Sub

Sub Vmm_SyncKernelPde(ByVal virtAddr As UInteger)
    Dim pdeIdx As UInteger = virtAddr Shr 22
    If pdeIdx < 768 Then Exit Sub
    Dim kPde As UInteger = KernelPdVirt[pdeIdx]
    For i As Integer = 1 To MAX_TASKS - 1
        If Tasks(i).IsUser <> 0 And Tasks(i).PdPhys <> 0 And Tasks(i).PdPhys <> KernelPdPhys Then
            Dim uPd As UInteger Ptr = Cast(UInteger Ptr, KERNEL_VIRT_BASE + Tasks(i).PdPhys)
            uPd[pdeIdx] = kPde
        End If
    Next
    load_cr3(get_cr3())
End Sub

' ============================================================================
' Kernel User-Memory Validation Primitives (INT 0x80 Ring 3 Safety Contract)
' ============================================================================
Function ValidateUserRange(ByVal pdPhys As UInteger, ByVal userPtr As UInteger, ByVal length As UInteger, ByVal requireWritable As Integer) As Integer
    If pdPhys = 0 Or pdPhys = KernelPdPhys Then Return 0
    If userPtr < USER_LOAD_BASE Or userPtr >= KERNEL_VIRT_BASE Then Return 0
    If length = 0 Then Return 1

    Dim endAddr As UInteger = userPtr + length
    If endAddr < userPtr Or endAddr > KERNEL_VIRT_BASE Then Return 0

    Dim pdVirt As UInteger Ptr = Cast(UInteger Ptr, KERNEL_VIRT_BASE + pdPhys)
    Dim curPage As UInteger = userPtr And &hFFFFF000
    Dim lastPage As UInteger = (endAddr - 1) And &hFFFFF000

    Do
        Dim pdeIdx As UInteger = curPage Shr 22
        Dim pteIdx As UInteger = (curPage Shr 12) And &h3FF

        Dim pde As UInteger = pdVirt[pdeIdx]
        If (pde And (PAGE_PRESENT Or PAGE_USER)) <> (PAGE_PRESENT Or PAGE_USER) Then Return 0
        If requireWritable <> 0 And (pde And PAGE_WRITABLE) = 0 Then Return 0

        Dim ptVirt As UInteger Ptr = Cast(UInteger Ptr, KERNEL_VIRT_BASE + (pde And &hFFFFF000))
        Dim pte As UInteger = ptVirt[pteIdx]
        If (pte And (PAGE_PRESENT Or PAGE_USER)) <> (PAGE_PRESENT Or PAGE_USER) Then Return 0
        If requireWritable <> 0 And (pte And PAGE_WRITABLE) = 0 Then Return 0

        If curPage = lastPage Then Exit Do
        curPage += PAGE_SIZE
    Loop

    Return 1
End Function

Function ValidateUserString(ByVal pdPhys As UInteger, ByVal userPtr As UInteger, ByVal maxBytes As UInteger) As Integer
    If maxBytes = 0 Then Return -1
    If pdPhys = 0 Or pdPhys = KernelPdPhys Then Return -1
    If userPtr < USER_LOAD_BASE Or userPtr >= KERNEL_VIRT_BASE Then Return -1

    Dim lastCheckedPage As UInteger = &hFFFFFFFF
    Dim sLen As UInteger = 0
    While sLen < maxBytes
        Dim curAddr As UInteger = userPtr + sLen
        If curAddr < userPtr Or curAddr >= KERNEL_VIRT_BASE Then Return -1
        Dim pageAddr As UInteger = curAddr And &hFFFFF000
        If pageAddr <> lastCheckedPage Then
            If ValidateUserRange(pdPhys, pageAddr, 1, 0) = 0 Then Return -1
            lastCheckedPage = pageAddr
        End If
        Dim ch As UByte = Cast(UByte Ptr, curAddr)[0]
        If ch = 0 Then Return CInt(sLen)
        sLen += 1
    Wend
    Return -1
End Function

Function CopyFromUser(ByVal dstKernel As UByte Ptr, ByVal userSrc As UInteger, ByVal length As UInteger, ByVal pdPhys As UInteger) As Integer
    If length = 0 Then Return 1
    If dstKernel = 0 Then Return 0
    If ValidateUserRange(pdPhys, userSrc, length, 0) = 0 Then Return 0
    MemCopyBytes(dstKernel, Cast(UByte Ptr, userSrc), length)
    Return 1
End Function

Function CopyToUser(ByVal userDst As UInteger, ByVal srcKernel As UByte Ptr, ByVal length As UInteger, ByVal pdPhys As UInteger) As Integer
    If length = 0 Then Return 1
    If srcKernel = 0 Then Return 0
    If ValidateUserRange(pdPhys, userDst, length, 1) = 0 Then Return 0
    MemCopyBytes(Cast(UByte Ptr, userDst), srcKernel, length)
    Return 1
End Function

Function CopyUserString(ByVal dstKernel As UByte Ptr, ByVal userSrc As UInteger, ByVal maxBytes As UInteger, ByVal pdPhys As UInteger) As Integer
    If dstKernel = 0 Or maxBytes = 0 Then Return -1
    Dim sLen As Integer = ValidateUserString(pdPhys, userSrc, maxBytes)
    If sLen < 0 Then Return -1
    MemCopyBytes(dstKernel, Cast(UByte Ptr, userSrc), CUInt(sLen + 1))
    Return sLen
End Function

' ============================================================================
' Hardware VGA Direct Helpers (0xC00B8000) & Per-Task Virtual 80x25 Consoles
' ============================================================================
Sub Vga_SetCursor(ByVal row As UByte, ByVal col As UByte)
    Dim cursorPos As UShort = (CUShort(row) * VGA_COLS) + CUShort(col)
    OutB(&h3D4, &h0F)
    OutB(&h3D5, CUByte(cursorPos And &hFF))
    OutB(&h3D4, &h0E)
    OutB(&h3D5, CUByte((cursorPos Shr 8) And &hFF))
End Sub

Declare Sub HiRes_BlitGrid(ByVal srcBuf As UShort Ptr, ByVal cols As Integer, ByVal rows As Integer)
Declare Sub HiRes_Blit80x25Centered(ByVal srcBuf As UShort Ptr)
Declare Sub HiRes_DrawCell(ByVal row As Integer, ByVal col As Integer, ByVal cell As UShort)
Declare Sub HiRes_DrawCursor(ByVal row As UByte, ByVal col As UByte)
Declare Function HiRes_NearestVga16(ByVal rgbVal As UInteger) As UByte
Declare Sub HiRes_BlitTrueColor(ByVal cells As HxpTermCell Ptr, ByVal cols As Integer, ByVal rows As Integer, ByVal curR As UByte, ByVal curC As UByte)
Declare Sub Gfx_InitState()
Declare Sub Gfx_SuspendForConsole()
Declare Sub Gfx_ResumeForTask()
Declare Sub Gfx_RestoreConsole()
Declare Function Gfx_SetMode(ByVal tid As Integer, ByVal reqMode As UInteger) As Integer
Declare Function Gfx_Blit(ByVal tid As Integer, ByVal userSrc As UInteger, ByVal flags As UInteger, ByVal pdPhys As UInteger) As Integer
Declare Function Gfx_SetPalette(ByVal tid As Integer, ByVal startIdx As UInteger, ByVal count As UInteger, ByVal userRgb As UInteger, ByVal pdPhys As UInteger) As Integer
Declare Function Gfx_TaskHasMode(ByVal tid As Integer) As Integer
Declare Sub Gfx_ReleaseTask(ByVal tid As Integer)

Sub Vga_BlitTask(ByVal taskId As Integer)
    If taskId < 0 Or taskId >= MAX_TASKS Then Exit Sub
    If Tasks(taskId).VConBuf = 0 Then Exit Sub

    Dim src As UShort Ptr = Tasks(taskId).VConBuf
    If HiResActive <> 0 Then
        HiRes_BlitGrid(src, CInt(ConCols), CInt(ConRows))
        HiRes_DrawCursor(Tasks(taskId).VConRow, Tasks(taskId).VConCol)
    Else
        Dim vga As UShort Ptr = Cast(UShort Ptr, VGA_MEMORY)
        For i As Integer = 0 To (VGA_COLS * VGA_ROWS) - 1
            vga[i] = src[i]
        Next
        Vga_SetCursor(Tasks(taskId).VConRow, Tasks(taskId).VConCol)
    End If
End Sub

Sub Console_SwitchFocus(ByVal taskId As Integer)
    If taskId < 0 Or taskId >= MAX_TASKS Then Exit Sub
    If Tasks(taskId).State = TASK_UNUSED Or Tasks(taskId).State = TASK_DEAD Then Exit Sub

    If GfxActive <> 0 And Gfx_TaskHasMode(taskId) = 0 Then
        Gfx_SuspendForConsole()
    End If

    FocusedTask = taskId
    TaskMgrOpen = 0

    If Gfx_TaskHasMode(taskId) <> 0 Then
        Gfx_ResumeForTask()
    Else
        Vga_BlitTask(FocusedTask)
    End If
End Sub

Sub VCon_Clear(ByVal taskId As Integer)
    Dim buf As UShort Ptr = Tasks(taskId).VConBuf
    If buf = 0 Then Exit Sub

    Dim blank As UShort = (Cast(UShort, Tasks(taskId).VConAttr) Shl 8) Or 32
    Dim totalCells As Integer = CInt(ConCols) * CInt(ConRows)
    For i As Integer = 0 To totalCells - 1
        buf[i] = blank
    Next
    Tasks(taskId).VConRow = ConActiveRow
    Tasks(taskId).VConCol = 0

    If taskId = FocusedTask And TaskMgrOpen = 0 Then
        Vga_BlitTask(taskId)
    End If
End Sub

Sub VCon_NewLine(ByVal taskId As Integer)
    Dim buf As UShort Ptr = Tasks(taskId).VConBuf
    If buf = 0 Then Exit Sub

    Dim cols As Integer = CInt(ConCols)
    Dim actRow As Integer = CInt(ConActiveRow)
    Dim blank As UShort = (Cast(UShort, Tasks(taskId).VConAttr) Shl 8) Or 32

    For r As Integer = 0 To actRow - 1
        Dim dstOff As Integer = r * cols
        Dim srcOff As Integer = (r + 1) * cols
        For c As Integer = 0 To cols - 1
            buf[dstOff + c] = buf[srcOff + c]
        Next
    Next

    Dim lastOff As Integer = actRow * cols
    For c As Integer = 0 To cols - 1
        buf[lastOff + c] = blank
    Next

    Tasks(taskId).VConRow = ConActiveRow
    Tasks(taskId).VConCol = 0

    If taskId = FocusedTask And TaskMgrOpen = 0 Then
        Vga_BlitTask(taskId)
    End If
End Sub

Sub VCon_PutChar(ByVal taskId As Integer, ByVal ch As UByte)
    Dim buf As UShort Ptr = Tasks(taskId).VConBuf
    If buf = 0 Then Exit Sub

    If ch = 10 Then
        VCon_NewLine(taskId)
        Exit Sub
    End If

    Dim cols As Integer = CInt(ConCols)
    Dim actRow As Integer = CInt(ConActiveRow)

    If ch = 13 Then
        Dim oldCol As Integer = CInt(Tasks(taskId).VConCol)
        Tasks(taskId).VConCol = 0
        If taskId = FocusedTask And TaskMgrOpen = 0 Then
            If HiResActive <> 0 Then
                If oldCol < cols Then HiRes_DrawCell(actRow, oldCol, buf[(actRow * cols) + oldCol])
                HiRes_DrawCursor(ConActiveRow, 0)
            Else
                Vga_SetCursor(ConActiveRow, 0)
            End If
        End If
        Exit Sub
    End If

    If CInt(Tasks(taskId).VConCol) >= cols Then
        VCon_NewLine(taskId)
    End If

    Dim curCol As Integer = CInt(Tasks(taskId).VConCol)
    Dim offset As Integer = (actRow * cols) + curCol
    Dim cell As UShort = (Cast(UShort, Tasks(taskId).VConAttr) Shl 8) Or ch
    buf[offset] = cell

    If taskId = FocusedTask And TaskMgrOpen = 0 Then
        If HiResActive <> 0 Then
            HiRes_DrawCell(actRow, curCol, cell)
        Else
            Dim vga As UShort Ptr = Cast(UShort Ptr, VGA_MEMORY)
            vga[offset] = cell
        End If
    End If

    Tasks(taskId).VConCol += 1
    If taskId = FocusedTask And TaskMgrOpen = 0 Then
        If HiResActive <> 0 Then
            HiRes_DrawCursor(ConActiveRow, Tasks(taskId).VConCol)
        Else
            Vga_SetCursor(ConActiveRow, Tasks(taskId).VConCol)
        End If
    End If
End Sub

Sub VCon_Backspace(ByVal taskId As Integer, ByVal minCol As UByte)
    If Tasks(taskId).VConCol <= minCol Then Exit Sub
    Dim buf As UShort Ptr = Tasks(taskId).VConBuf
    If buf = 0 Then Exit Sub

    Dim cols As Integer = CInt(ConCols)
    Dim actRow As Integer = CInt(ConActiveRow)
    Dim oldCol As Integer = CInt(Tasks(taskId).VConCol)

    Tasks(taskId).VConCol -= 1
    Dim newCol As Integer = CInt(Tasks(taskId).VConCol)
    Dim offset As Integer = (actRow * cols) + newCol
    Dim blank As UShort = (Cast(UShort, Tasks(taskId).VConAttr) Shl 8) Or 32
    buf[offset] = blank

    If taskId = FocusedTask And TaskMgrOpen = 0 Then
        If HiResActive <> 0 Then
            If oldCol < cols Then HiRes_DrawCell(actRow, oldCol, buf[(actRow * cols) + oldCol])
            HiRes_DrawCell(actRow, newCol, blank)
            HiRes_DrawCursor(ConActiveRow, Tasks(taskId).VConCol)
        Else
            Dim vga As UShort Ptr = Cast(UShort Ptr, VGA_MEMORY)
            vga[offset] = blank
            Vga_SetCursor(ConActiveRow, Tasks(taskId).VConCol)
        End If
    End If
End Sub

Sub VCon_Print(ByVal taskId As Integer, ByVal text As ZString Ptr)
    If text = 0 Then Exit Sub
    Dim p As UByte Ptr = Cast(UByte Ptr, text)
    Dim i As Integer = 0
    While p[i] <> 0
        VCon_PutChar(taskId, p[i])
        i += 1
    Wend
End Sub

Sub VCon_PrintLine(ByVal taskId As Integer, ByVal text As ZString Ptr)
    VCon_Print(taskId, text)
    VCon_NewLine(taskId)
End Sub

Sub VCon_PrintUInt(ByVal taskId As Integer, ByVal num As UInteger)
    Dim digits(0 To 11) As UByte
    Dim count As Integer = 0

    If num = 0 Then
        VCon_PutChar(taskId, 48)
        Exit Sub
    End If

    While num > 0
        digits(count) = CUByte((num Mod 10) + 48)
        num = num \ 10
        count += 1
    Wend

    For i As Integer = count - 1 To 0 Step -1
        VCon_PutChar(taskId, digits(i))
    Next
End Sub

Sub VCon_PrintHex(ByVal taskId As Integer, ByVal num As UInteger)
    VCon_Print(taskId, @"0x")
    For shiftBits As Integer = 28 To 0 Step -4
        Dim nibble As UByte = CUByte((num Shr shiftBits) And &h0F)
        If nibble < 10 Then
            VCon_PutChar(taskId, nibble + 48)
        Else
            VCon_PutChar(taskId, (nibble - 10) + 65)
        End If
    Next
End Sub

Sub Vga_WriteAt(ByVal row As Integer, ByVal col As Integer, ByVal text As ZString Ptr, ByVal attr As UByte)
    If row < 0 Or row >= VGA_ROWS Then Exit Sub
    Dim vga As UShort Ptr = Cast(UShort Ptr, VGA_MEMORY)
    If TaskMgrOpen <> 0 Then vga = @TaskMgrBuf(0)
    Dim p As UByte Ptr = Cast(UByte Ptr, text)
    Dim i As Integer = 0
    While p[i] <> 0 And (col + i) < VGA_COLS
        vga[(row * VGA_COLS) + col + i] = (Cast(UShort, attr) Shl 8) Or p[i]
        i += 1
    Wend
End Sub

Sub Vga_WriteUIntAt(ByVal row As Integer, ByVal col As Integer, ByVal num As UInteger, ByVal attr As UByte)
    Dim digits(0 To 11) As UByte
    Dim count As Integer = 0
    Dim vga As UShort Ptr = Cast(UShort Ptr, VGA_MEMORY)
    If TaskMgrOpen <> 0 Then vga = @TaskMgrBuf(0)

    If num = 0 Then
        If col < VGA_COLS Then vga[(row * VGA_COLS) + col] = (Cast(UShort, attr) Shl 8) Or 48
        Exit Sub
    End If

    While num > 0
        digits(count) = CUByte((num Mod 10) + 48)
        num = num \ 10
        count += 1
    Wend

    Dim outCol As Integer = col
    For i As Integer = count - 1 To 0 Step -1
        If outCol < VGA_COLS Then
            vga[(row * VGA_COLS) + outCol] = (Cast(UShort, attr) Shl 8) Or digits(i)
            outCol += 1
        End If
    Next
End Sub

Sub Vga_WriteHexAt(ByVal row As Integer, ByVal col As Integer, ByVal num As UInteger, ByVal attr As UByte)
    Vga_WriteAt(row, col, @"0x", attr)
    Dim vga As UShort Ptr = Cast(UShort Ptr, VGA_MEMORY)
    If TaskMgrOpen <> 0 Then vga = @TaskMgrBuf(0)
    Dim outCol As Integer = col + 2
    For shiftBits As Integer = 28 To 0 Step -4
        Dim nibble As UByte = CUByte((num Shr shiftBits) And &h0F)
        Dim ch As UByte
        If nibble < 10 Then ch = nibble + 48 Else ch = (nibble - 10) + 65
        If outCol < VGA_COLS Then
            vga[(row * VGA_COLS) + outCol] = (Cast(UShort, attr) Shl 8) Or ch
            outCol += 1
        End If
    Next
End Sub

Sub Vga_FillRow(ByVal row As Integer, ByVal ch As UByte, ByVal attr As UByte)
    Dim vga As UShort Ptr = Cast(UShort Ptr, VGA_MEMORY)
    If TaskMgrOpen <> 0 Then vga = @TaskMgrBuf(0)
    Dim cell As UShort = (Cast(UShort, attr) Shl 8) Or ch
    Dim rowOff As Integer = row * VGA_COLS
    For c As Integer = 0 To VGA_COLS - 1
        vga[rowOff + c] = cell
    Next
End Sub

' ============================================================================
' Freestanding String Helpers
' ============================================================================
Function StrEqualsI(ByVal a As UByte Ptr, ByVal b As ZString Ptr) As Integer
    Dim bp As UByte Ptr = Cast(UByte Ptr, b)
    Dim i As Integer = 0
    While True
        Dim ca As UByte = a[i]
        Dim cb As UByte = bp[i]
        If ca >= 65 And ca <= 90 Then ca += 32
        If cb >= 65 And cb <= 90 Then cb += 32
        If ca <> cb Then Return 0
        If ca = 0 Then Return 1
        i += 1
    Wend
    Return 0
End Function

Function StrEqualsUB(ByVal a As UByte Ptr, ByVal b As UByte Ptr) As Integer
    Dim i As Integer = 0
    While True
        Dim ca As UByte = a[i]
        Dim cb As UByte = b[i]
        If ca >= 65 And ca <= 90 Then ca += 32
        If cb >= 65 And cb <= 90 Then cb += 32
        If ca <> cb Then Return 0
        If ca = 0 Then Return 1
        i += 1
    Wend
    Return 0
End Function

Function StrStartsWithI(ByVal a As UByte Ptr, ByVal prefix As ZString Ptr) As Integer
    Dim bp As UByte Ptr = Cast(UByte Ptr, prefix)
    Dim i As Integer = 0
    While bp[i] <> 0
        Dim ca As UByte = a[i]
        Dim cb As UByte = bp[i]
        If ca >= 65 And ca <= 90 Then ca += 32
        If cb >= 65 And cb <= 90 Then cb += 32
        If ca <> cb Then Return 0
        i += 1
    Wend
    Return 1
End Function

Function StrLenUB(ByVal a As UByte Ptr) As UInteger
    Dim n As UInteger = 0
    While a[n] <> 0
        n += 1
    Wend
    Return n
End Function

' ============================================================================
' IDE / ATA PIO LBA28 Disk Driver (Primary Bus Master: 0x1F0..0x1F7)
' ============================================================================
Sub Ata_Delay400ns()
    Dim dummy As UByte
    dummy = InB(ATA_ALT_STATUS)
    dummy = InB(ATA_ALT_STATUS)
    dummy = InB(ATA_ALT_STATUS)
    dummy = InB(ATA_ALT_STATUS)
End Sub

Function Ata_WaitNotBusy() As Integer
    For tries As UInteger = 0 To 500000
        Dim st As UByte = InB(ATA_STATUS)
        If (st And ATA_SR_BSY) = 0 Then Return 1
    Next
    Return 0
End Function

Function Ata_WaitDrq() As Integer
    For tries As UInteger = 0 To 500000
        Dim st As UByte = InB(ATA_STATUS)
        If (st And ATA_SR_ERR) <> 0 Or (st And ATA_SR_DF) <> 0 Then Return 0
        If (st And ATA_SR_BSY) = 0 And (st And ATA_SR_DRQ) <> 0 Then Return 1
    Next
    Return 0
End Function

Function Ata_Init() As Integer
    AtaPresent = 0
    AtaTotalSectors = 0
    AtaModel(0) = 0

    ' Select Primary Master
    OutB(ATA_DRIVE_HEAD, &hA0)
    Ata_Delay400ns()

    OutB(ATA_SECCOUNT, 0)
    OutB(ATA_LBA_LO, 0)
    OutB(ATA_LBA_MID, 0)
    OutB(ATA_LBA_HI, 0)
    OutB(ATA_CMD, ATA_CMD_IDENTIFY)
    Ata_Delay400ns()

    Dim st As UByte = InB(ATA_STATUS)
    If st = 0 Or st = &hFF Then Return 0

    If Ata_WaitNotBusy() = 0 Then Return 0
    ' Check for non-ATA (ATAPI/SATA) signatures
    If InB(ATA_LBA_MID) <> 0 Or InB(ATA_LBA_HI) <> 0 Then Return 0
    If Ata_WaitDrq() = 0 Then Return 0

    Dim idWords(0 To 255) As UShort
    For w As Integer = 0 To 255
        idWords(w) = InW(ATA_DATA)
    Next

    ' Extract 40-char ASCII model string (words 27..46, byte-swapped per ATA spec)
    Dim mIdx As Integer = 0
    For w As Integer = 27 To 46
        AtaModel(mIdx) = CUByte((idWords(w) Shr 8) And &hFF)
        mIdx += 1
        AtaModel(mIdx) = CUByte(idWords(w) And &hFF)
        mIdx += 1
    Next
    AtaModel(40) = 0
    ' Trim trailing spaces
    Dim tIdx As Integer = 39
    While tIdx >= 0 And AtaModel(tIdx) = 32
        AtaModel(tIdx) = 0
        tIdx -= 1
    Wend

    ' Total 28-bit LBA sectors (words 60..61)
    AtaTotalSectors = CUInt(idWords(60)) Or (CUInt(idWords(61)) Shl 16)
    AtaPresent = 1
    Return 1
End Function

Function Ata_ReadSectors(ByVal lba As UInteger, ByVal secCount As UByte, ByVal dstBuf As UByte Ptr) As Integer
    If AtaPresent = 0 Or secCount = 0 Then Return 0

    Dim savedFlags As UInteger = Cpu_SaveFlagsCli()
    If Ata_WaitNotBusy() = 0 Then
        Cpu_RestoreFlags(savedFlags)
        Return 0
    End If

    OutB(ATA_DRIVE_HEAD, CUByte(&hE0 Or ((lba Shr 24) And &h0F)))
    Ata_Delay400ns()
    OutB(ATA_SECCOUNT, secCount)
    OutB(ATA_LBA_LO, CUByte(lba And &hFF))
    OutB(ATA_LBA_MID, CUByte((lba Shr 8) And &hFF))
    OutB(ATA_LBA_HI, CUByte((lba Shr 16) And &hFF))
    OutB(ATA_CMD, ATA_CMD_READ)
    Ata_Delay400ns()

    Dim wp As UShort Ptr = Cast(UShort Ptr, dstBuf)
    For s As Integer = 0 To CInt(secCount) - 1
        If Ata_WaitDrq() = 0 Then
            Cpu_RestoreFlags(savedFlags)
            Return 0
        End If
        For w As Integer = 0 To 255
            wp[(s * 256) + w] = InW(ATA_DATA)
        Next
        Ata_Delay400ns()
    Next

    Cpu_RestoreFlags(savedFlags)
    Return 1
End Function

Function Ata_WriteSectors(ByVal lba As UInteger, ByVal secCount As UByte, ByVal srcBuf As UByte Ptr) As Integer
    If AtaPresent = 0 Or secCount = 0 Then Return 0

    Dim savedFlags As UInteger = Cpu_SaveFlagsCli()
    If Ata_WaitNotBusy() = 0 Then
        Cpu_RestoreFlags(savedFlags)
        Return 0
    End If

    OutB(ATA_DRIVE_HEAD, CUByte(&hE0 Or ((lba Shr 24) And &h0F)))
    Ata_Delay400ns()
    OutB(ATA_SECCOUNT, secCount)
    OutB(ATA_LBA_LO, CUByte(lba And &hFF))
    OutB(ATA_LBA_MID, CUByte((lba Shr 8) And &hFF))
    OutB(ATA_LBA_HI, CUByte((lba Shr 16) And &hFF))
    OutB(ATA_CMD, ATA_CMD_WRITE)
    Ata_Delay400ns()

    Dim wp As UShort Ptr = Cast(UShort Ptr, srcBuf)
    For s As Integer = 0 To CInt(secCount) - 1
        If Ata_WaitDrq() = 0 Then
            Cpu_RestoreFlags(savedFlags)
            Return 0
        End If
        For w As Integer = 0 To 255
            OutW(ATA_DATA, wp[(s * 256) + w])
        Next
        Ata_Delay400ns()
    Next

    ' Wait for PIO write completion before flushing drive write cache
    Ata_WaitNotBusy()
    OutB(ATA_CMD, ATA_CMD_FLUSH)
    Ata_WaitNotBusy()

    Cpu_RestoreFlags(savedFlags)
    Return 1
End Function

Sub Ata_DelayCtrl(ByVal ctrlPort As UShort)
    Dim dummy As UByte
    dummy = InB(ctrlPort)
    dummy = InB(ctrlPort)
    dummy = InB(ctrlPort)
    dummy = InB(ctrlPort)
End Sub

Function Ata_WaitNotBusyBase(ByVal ioBase As UShort) As Integer
    For tries As UInteger = 0 To 200000
        Dim st As UByte = InB(ioBase + 7)
        If (st And ATA_SR_BSY) = 0 Then Return 1
    Next
    Return 0
End Function

Function Ata_WaitDrqBase(ByVal ioBase As UShort) As Integer
    For tries As UInteger = 0 To 200000
        Dim st As UByte = InB(ioBase + 7)
        If (st And ATA_SR_ERR) <> 0 Or (st And ATA_SR_DF) <> 0 Then Return 0
        If (st And ATA_SR_BSY) = 0 And (st And ATA_SR_DRQ) <> 0 Then Return 1
    Next
    Return 0
End Function

Sub Ata_ProbeSlot(ByVal slotIdx As Integer, ByVal ioBase As UShort, ByVal ctrlBase As UShort, ByVal isSlave As UByte, ByVal letter As UByte)
    IdeDrives(slotIdx).Present      = 0
    IdeDrives(slotIdx).Letter       = letter
    IdeDrives(slotIdx).IsSlave      = isSlave
    IdeDrives(slotIdx).IoBase       = ioBase
    IdeDrives(slotIdx).CtrlBase     = ctrlBase
    IdeDrives(slotIdx).TotalSectors = 0
    IdeDrives(slotIdx).Model(0)     = 0

    ' Floating bus check before selecting drive
    Dim preSt As UByte = InB(ioBase + 7)
    If preSt = &hFF Then Exit Sub

    Dim selVal As UByte = &hA0
    If isSlave <> 0 Then selVal = &hB0
    OutB(ioBase + 6, selVal)
    Ata_DelayCtrl(ctrlBase)

    OutB(ioBase + 2, 0)
    OutB(ioBase + 3, 0)
    OutB(ioBase + 4, 0)
    OutB(ioBase + 5, 0)
    OutB(ioBase + 7, ATA_CMD_IDENTIFY)
    Ata_DelayCtrl(ctrlBase)

    Dim st As UByte = InB(ioBase + 7)
    If st = 0 Or st = &hFF Then Exit Sub

    If Ata_WaitNotBusyBase(ioBase) = 0 Then Exit Sub
    If InB(ioBase + 4) <> 0 Or InB(ioBase + 5) <> 0 Then Exit Sub
    If Ata_WaitDrqBase(ioBase) = 0 Then Exit Sub

    Dim idWords(0 To 255) As UShort
    For w As Integer = 0 To 255
        idWords(w) = InW(ioBase)
    Next

    Dim mIdx As Integer = 0
    For w As Integer = 27 To 46
        IdeDrives(slotIdx).Model(mIdx) = CUByte((idWords(w) Shr 8) And &hFF)
        mIdx += 1
        IdeDrives(slotIdx).Model(mIdx) = CUByte(idWords(w) And &hFF)
        mIdx += 1
    Next
    IdeDrives(slotIdx).Model(40) = 0
    Dim tIdx As Integer = 39
    While tIdx >= 0 And IdeDrives(slotIdx).Model(tIdx) = 32
        IdeDrives(slotIdx).Model(tIdx) = 0
        tIdx -= 1
    Wend

    IdeDrives(slotIdx).TotalSectors = CUInt(idWords(60)) Or (CUInt(idWords(61)) Shl 16)
    IdeDrives(slotIdx).Present = 1
End Sub

Function Ata_ScanAllDrives() As Integer
    Ata_ProbeSlot(0, ATA_DATA,     ATA_ALT_STATUS, 0, 67) ' C: Primary Master
    Ata_ProbeSlot(1, ATA_DATA,     ATA_ALT_STATUS, 1, 68) ' D: Primary Slave
    Ata_ProbeSlot(2, ATA_SEC_BASE, ATA_SEC_CTRL,   0, 69) ' E: Secondary Master
    Ata_ProbeSlot(3, ATA_SEC_BASE, ATA_SEC_CTRL,   1, 70) ' F: Secondary Slave

    ' Re-select Primary Master so default ATA operations stay pointed at boot drive
    OutB(ATA_DRIVE_HEAD, &hE0)
    Ata_Delay400ns()

    Dim found As Integer = 0
    For i As Integer = 0 To MAX_IDE_DRIVES - 1
        If IdeDrives(i).Present <> 0 Then found += 1
    Next
    Return found
End Function

Function Ata_ReadDriveSector(ByVal slotIdx As Integer, ByVal lba As UInteger, ByVal dstBuf As UByte Ptr) As Integer
    If slotIdx < 0 Or slotIdx >= MAX_IDE_DRIVES Then Return 0
    If IdeDrives(slotIdx).Present = 0 Then Return 0
    Dim ioBase As UShort = IdeDrives(slotIdx).IoBase
    Dim ctrlBase As UShort = IdeDrives(slotIdx).CtrlBase
    Dim drvBit As UByte = &hE0
    If IdeDrives(slotIdx).IsSlave <> 0 Then drvBit = &hF0

    Dim savedFlags As UInteger = Cpu_SaveFlagsCli()
    If Ata_WaitNotBusyBase(ioBase) = 0 Then
        Cpu_RestoreFlags(savedFlags)
        Return 0
    End If

    OutB(ioBase + 6, CUByte(drvBit Or ((lba Shr 24) And &h0F)))
    Ata_DelayCtrl(ctrlBase)
    OutB(ioBase + 2, 1)
    OutB(ioBase + 3, CUByte(lba And &hFF))
    OutB(ioBase + 4, CUByte((lba Shr 8) And &hFF))
    OutB(ioBase + 5, CUByte((lba Shr 16) And &hFF))
    OutB(ioBase + 7, ATA_CMD_READ)
    Ata_DelayCtrl(ctrlBase)

    If Ata_WaitDrqBase(ioBase) = 0 Then
        Cpu_RestoreFlags(savedFlags)
        Return 0
    End If

    Dim wp As UShort Ptr = Cast(UShort Ptr, dstBuf)
    For w As Integer = 0 To 255
        wp[w] = InW(ioBase)
    Next
    Ata_DelayCtrl(ctrlBase)
    Cpu_RestoreFlags(savedFlags)
    Return 1
End Function

Function Ata_WriteDriveSector(ByVal slotIdx As Integer, ByVal lba As UInteger, ByVal srcBuf As UByte Ptr) As Integer
    If slotIdx < 0 Or slotIdx >= MAX_IDE_DRIVES Then Return 0
    If IdeDrives(slotIdx).Present = 0 Then Return 0
    Dim ioBase As UShort = IdeDrives(slotIdx).IoBase
    Dim ctrlBase As UShort = IdeDrives(slotIdx).CtrlBase
    Dim drvBit As UByte = &hE0
    If IdeDrives(slotIdx).IsSlave <> 0 Then drvBit = &hF0

    Dim savedFlags As UInteger = Cpu_SaveFlagsCli()
    If Ata_WaitNotBusyBase(ioBase) = 0 Then
        Cpu_RestoreFlags(savedFlags)
        Return 0
    End If

    OutB(ioBase + 6, CUByte(drvBit Or ((lba Shr 24) And &h0F)))
    Ata_DelayCtrl(ctrlBase)
    OutB(ioBase + 2, 1)
    OutB(ioBase + 3, CUByte(lba And &hFF))
    OutB(ioBase + 4, CUByte((lba Shr 8) And &hFF))
    OutB(ioBase + 5, CUByte((lba Shr 16) And &hFF))
    OutB(ioBase + 7, ATA_CMD_WRITE)
    Ata_DelayCtrl(ctrlBase)

    If Ata_WaitDrqBase(ioBase) = 0 Then
        Cpu_RestoreFlags(savedFlags)
        Return 0
    End If

    Dim wp As UShort Ptr = Cast(UShort Ptr, srcBuf)
    For w As Integer = 0 To 255
        OutW(ioBase, wp[w])
    Next
    Ata_DelayCtrl(ctrlBase)
    If Ata_WaitNotBusyBase(ioBase) = 0 Then
        Cpu_RestoreFlags(savedFlags)
        Return 0
    End If
    OutB(ioBase + 7, ATA_CMD_FLUSH)
    Ata_DelayCtrl(ctrlBase)
    Ata_WaitNotBusyBase(ioBase)
    Cpu_RestoreFlags(savedFlags)
    Return 1
End Function

' ============================================================================
' HouseFS Storage Subsystem (4 Enforced Floor Partitions & 8 Semantic Rooms)
' ============================================================================
Function Room_GetFloor(ByVal roomId As Integer) As Integer
    If roomId = ROOM_UTILITY Or roomId = ROOM_BASEMENT Then Return 0
    If roomId = ROOM_SHELF Or roomId = ROOM_DRAWER Or roomId = ROOM_MEDIA Then Return 1
    If roomId = ROOM_ATTIC Then Return 2
    If roomId = ROOM_ENTRY Or roomId = ROOM_GARAGE Then Return 3
    Return -1
End Function

Function Room_GetPolicy(ByVal roomId As Integer) As UByte
    If roomId = ROOM_UTILITY  Then Return RPOL_READONLY
    If roomId = ROOM_BASEMENT Then Return RPOL_HIDDEN
    If roomId = ROOM_SHELF    Then Return 0
    If roomId = ROOM_DRAWER   Then Return RPOL_NO_EXEC
    If roomId = ROOM_MEDIA    Then Return RPOL_NO_EXEC
    If roomId = ROOM_ATTIC    Then Return RPOL_NO_EXEC
    If roomId = ROOM_ENTRY    Then Return (RPOL_NO_EXEC Or RPOL_QUARANTINE)
    If roomId = ROOM_GARAGE   Then Return RPOL_NO_EXEC
    Return (RPOL_READONLY Or RPOL_NO_EXEC)
End Function

Function Room_GetName(ByVal roomId As Integer) As ZString Ptr
    If roomId = ROOM_UTILITY  Then Return @"UTILITY:"
    If roomId = ROOM_BASEMENT Then Return @"BASEMENT:"
    If roomId = ROOM_SHELF    Then Return @"SHELF:"
    If roomId = ROOM_DRAWER   Then Return @"DRAWER:"
    If roomId = ROOM_MEDIA    Then Return @"MEDIA:"
    If roomId = ROOM_ATTIC    Then Return @"ATTIC:"
    If roomId = ROOM_ENTRY    Then Return @"ENTRY:"
    If roomId = ROOM_GARAGE   Then Return @"GARAGE:"
    Return @"UNKNOWN:"
End Function

Function Room_NameToId(ByVal nameBuf As UByte Ptr) As Integer
    If StrEqualsI(nameBuf, @"UTILITY")  <> 0 Then Return ROOM_UTILITY
    If StrEqualsI(nameBuf, @"BASEMENT") <> 0 Then Return ROOM_BASEMENT
    If StrEqualsI(nameBuf, @"SHELF")    <> 0 Then Return ROOM_SHELF
    If StrEqualsI(nameBuf, @"DRAWER")   <> 0 Then Return ROOM_DRAWER
    If StrEqualsI(nameBuf, @"MEDIA")    <> 0 Then Return ROOM_MEDIA
    If StrEqualsI(nameBuf, @"ATTIC")    <> 0 Then Return ROOM_ATTIC
    If StrEqualsI(nameBuf, @"ENTRY")    <> 0 Then Return ROOM_ENTRY
    If StrEqualsI(nameBuf, @"GARAGE")   <> 0 Then Return ROOM_GARAGE
    Return -1
End Function

' Parse "ROOM:FILENAME" (or "ROOM:") into roomId and uppercase filename
Function HouseFS_ParsePath(ByVal pathStr As UByte Ptr, ByRef outRoomId As Integer, ByVal outFile As UByte Ptr) As Integer
    Dim roomTok(0 To 15) As UByte
    Dim colonIdx As Integer = -1
    Dim i As Integer = 0

    While pathStr[i] <> 0 And pathStr[i] <> 32
        If pathStr[i] = 58 Then ' ':'
            colonIdx = i
            Exit While
        End If
        If i < 15 Then roomTok(i) = pathStr[i]
        i += 1
    Wend

    If colonIdx <= 0 Then Return 0
    If colonIdx > 15 Then Return 0
    roomTok(colonIdx) = 0

    outRoomId = Room_NameToId(@roomTok(0))
    If outRoomId < 0 Then Return 0

    Dim fIdx As Integer = 0
    Dim srcIdx As Integer = colonIdx + 1
    While pathStr[srcIdx] <> 0 And pathStr[srcIdx] <> 32 And fIdx < 31
        Dim ch As UByte = pathStr[srcIdx]
        If ch >= 97 And ch <= 122 Then ch -= 32
        outFile[fIdx] = ch
        fIdx += 1
        srcIdx += 1
    Wend
    outFile[fIdx] = 0
    Return 1
End Function

Function Hfs_Fnv1a32(ByVal buf As UByte Ptr, ByVal byteLen As UInteger) As UInteger
    Dim h As UInteger = &h811C9DC5
    For i As UInteger = 0 To byteLen - 1
        h = h Xor CUInt(buf[i])
        h = h * &h01000193
    Next
    Return h
End Function

Declare Function Ramdisk_ReadSector(ByVal lba As UInteger, ByVal dstBuf As UByte Ptr) As Integer
Declare Function HouseFS_ReadFloorSec(ByVal floorIdx As Integer, ByVal relSec As UInteger, ByVal secCount As UByte, ByVal dstBuf As UByte Ptr) As Integer
Declare Function HouseFS_WriteFloorSec(ByVal floorIdx As Integer, ByVal relSec As UInteger, ByVal secCount As UByte, ByVal srcBuf As UByte Ptr) As Integer

Function HouseFS_BitmapCountUsed(ByVal floorIdx As Integer) As UInteger
    Dim used As UInteger = 0
    Dim bmpRel As UInteger = Floors(floorIdx).BitmapStartSector
    Dim bmpSecs As UInteger = Floors(floorIdx).BitmapSectorCount
    Dim totalSecs As UInteger = Floors(floorIdx).TotalSectors

    For bs As UInteger = 0 To bmpSecs - 1
        If HouseFS_ReadFloorSec(floorIdx, bmpRel + bs, 1, @SectorBuf(0)) = 0 Then Return used
        Dim baseSec As UInteger = bs * 4096
        For bIdx As UInteger = 0 To 511
            Dim v As UByte = SectorBuf(bIdx)
            If v <> 0 Then
                For bBit As UInteger = 0 To 7
                    Dim sNum As UInteger = baseSec + (bIdx Shl 3) + bBit
                    If sNum < totalSecs Then
                        If (v And (CUByte(1) Shl bBit)) <> 0 Then used += 1
                    End If
                Next
            End If
        Next
    Next
    Return used
End Function

' Allocates `neededSecs` contiguous free sectors from the Floor's bitmap. Returns 0 on failure.
Function HouseFS_BitmapAlloc(ByVal floorIdx As Integer, ByVal neededSecs As UInteger) As UInteger
    If neededSecs = 0 Then Return 0
    Dim bmpRel As UInteger = Floors(floorIdx).BitmapStartSector
    Dim bmpSecs As UInteger = Floors(floorIdx).BitmapSectorCount
    Dim totalSecs As UInteger = Floors(floorIdx).TotalSectors

    Dim runStart As UInteger = 0
    Dim runLen As UInteger = 0

    For bs As UInteger = 0 To bmpSecs - 1
        If HouseFS_ReadFloorSec(floorIdx, bmpRel + bs, 1, @SectorBuf(0)) = 0 Then Return 0
        Dim baseSec As UInteger = bs * 4096
        For bIdx As UInteger = 0 To 511
            Dim v As UByte = SectorBuf(bIdx)
            For bBit As UInteger = 0 To 7
                Dim sNum As UInteger = baseSec + (bIdx Shl 3) + bBit
                If sNum >= totalSecs Then Exit For
                If sNum >= Floors(floorIdx).DataStartSector And (v And (CUByte(1) Shl bBit)) = 0 Then
                    If runLen = 0 Then runStart = sNum
                    runLen += 1
                    If runLen = neededSecs Then
                        ' Mark bits [runStart .. runStart + neededSecs - 1] allocated
                        Dim curS As UInteger = runStart
                        Dim endS As UInteger = runStart + neededSecs
                        While curS < endS
                            Dim targetBs As UInteger = curS \ 4096
                            If HouseFS_ReadFloorSec(floorIdx, bmpRel + targetBs, 1, @SectorBuf(0)) = 0 Then Return 0
                            While curS < endS And (curS \ 4096) = targetBs
                                Dim offInSec As UInteger = curS Mod 4096
                                SectorBuf(offInSec Shr 3) = SectorBuf(offInSec Shr 3) Or (CUByte(1) Shl (offInSec And 7))
                                curS += 1
                            Wend
                            If HouseFS_WriteFloorSec(floorIdx, bmpRel + targetBs, 1, @SectorBuf(0)) = 0 Then Return 0
                        Wend
                        Floors(floorIdx).UsedSectors += neededSecs
                        Return runStart
                    End If
                Else
                    runLen = 0
                End If
            Next
        Next
    Next
    Return 0
End Function

Sub HouseFS_BitmapFree(ByVal floorIdx As Integer, ByVal startSec As UInteger, ByVal secCount As UInteger)
    If secCount = 0 Or startSec < Floors(floorIdx).DataStartSector Then Exit Sub
    Dim bmpRel As UInteger = Floors(floorIdx).BitmapStartSector
    Dim curS As UInteger = startSec
    Dim endS As UInteger = startSec + secCount
    If endS > Floors(floorIdx).TotalSectors Then endS = Floors(floorIdx).TotalSectors

    While curS < endS
        Dim targetBs As UInteger = curS \ 4096
        If HouseFS_ReadFloorSec(floorIdx, bmpRel + targetBs, 1, @SectorBuf(0)) = 0 Then Exit Sub
        While curS < endS And (curS \ 4096) = targetBs
            Dim offInSec As UInteger = curS Mod 4096
            Dim mask As UByte = CUByte(1) Shl (offInSec And 7)
            If (SectorBuf(offInSec Shr 3) And mask) <> 0 Then
                SectorBuf(offInSec Shr 3) = SectorBuf(offInSec Shr 3) And (Not mask)
                If Floors(floorIdx).UsedSectors > 0 Then Floors(floorIdx).UsedSectors -= 1
            End If
            curS += 1
        Wend
        HouseFS_WriteFloorSec(floorIdx, bmpRel + targetBs, 1, @SectorBuf(0))
    Wend
End Sub

Function HouseFS_MountAll() As Integer
    For f As Integer = 0 To NUM_FLOORS - 1
        Floors(f).Mounted = 0
    Next

    Dim mountedCount As Integer = 0
    If AtaPresent <> 0 And Ata_ReadSectors(0, 1, @SectorBuf(0)) <> 0 Then
        If SectorBuf(510) = &h55 And SectorBuf(511) = &hAA Then
            Dim mbrEntries(0 To 3) As MbrPartEntry
            MemCopyBytes(Cast(UByte Ptr, @mbrEntries(0)), @SectorBuf(446), 64)

            For p As Integer = 0 To NUM_FLOORS - 1
        If mbrEntries(p).PartType >= &h48 And mbrEntries(p).PartType <= &h4B And mbrEntries(p).SectorCount > 16 Then
            If Ata_ReadSectors(mbrEntries(p).StartLba, 1, @SectorBuf(0)) <> 0 Then
                Dim sb As HouseFsSuperblock Ptr = Cast(HouseFsSuperblock Ptr, @SectorBuf(0))
                If sb->Magic(0) = 72 And sb->Magic(1) = 79 And sb->Magic(2) = 85 And sb->Magic(3) = 83 And _
                   sb->Magic(4) = 69 And sb->Magic(5) = 70 And sb->Magic(6) = 83 And sb->Magic(7) = 49 And _
                   sb->DirSectorCount > 0 And sb->DirSectorCount <= HFS_MAX_DIR_SECTORS Then

                    Dim sbValid As Integer = 1
                    If sb->Version >= 2 Then
                        Dim calcCrc As UInteger = Hfs_Fnv1a32(@SectorBuf(0), 60)
                        If calcCrc <> sb->SbChecksum Then sbValid = 0
                    End If

                    If sbValid <> 0 Then
                        Floors(p).Mounted           = 1
                        Floors(p).PartType          = mbrEntries(p).PartType
                        Floors(p).FloorId           = sb->FloorId
                        Floors(p).FsVersion         = CUByte(sb->Version And &hFF)
                        Floors(p).StartLba          = mbrEntries(p).StartLba
                        Floors(p).TotalSectors      = sb->TotalSectors
                        Floors(p).DirStartSector    = sb->DirStartSector
                        Floors(p).DirSectorCount    = sb->DirSectorCount
                        Floors(p).DataStartSector   = sb->DataStartSector
                        Floors(p).NextFreeSector    = sb->NextFreeSector
                        Floors(p).BitmapStartSector = sb->BitmapStartSector
                        Floors(p).BitmapSectorCount = sb->BitmapSectorCount
                        Floors(p).DirChecksum       = sb->DirChecksum
                        CopyName(@Floors(p).FloorName(0), Cast(ZString Ptr, @sb->FloorName(0)))
                        If sb->Version >= 2 Then
                            Floors(p).UsedSectors = HouseFS_BitmapCountUsed(p)
                        Else
                            Floors(p).UsedSectors = sb->NextFreeSector
                        End If
                        mountedCount += 1
                    End If
                End If
            End If
        End If
            Next
        End If
    End If

    FloppyFloor0 = 0
    If mountedCount = 0 And RamdiskSecs > FLOPPY_RD_F0_LBA Then
        Dim rdLbas(0 To 1) As UInteger = { FLOPPY_RD_F0_LBA, 0 }
        Dim rdTypes(0 To 1) As UByte   = { &h48, &h49 }
        For rf As Integer = 0 To 1
            If rf = 1 Then
                If Floors(0).Mounted = 0 Then Exit For
                rdLbas(1) = FLOPPY_RD_F0_LBA + Floors(0).TotalSectors
            End If
            If RamdiskSecs > rdLbas(rf) And Ramdisk_ReadSector(rdLbas(rf), @SectorBuf(0)) <> 0 Then
                Dim sb As HouseFsSuperblock Ptr = Cast(HouseFsSuperblock Ptr, @SectorBuf(0))
                If sb->Magic(0) = 72 And sb->Magic(1) = 79 And sb->Magic(2) = 85 And sb->Magic(3) = 83 Then
                    Floors(rf).Mounted           = 1
                    Floors(rf).PartType          = rdTypes(rf)
                    Floors(rf).FloorId           = CUByte(rf)
                    Floors(rf).FsVersion         = CUByte(sb->Version And &hFF)
                    Floors(rf).StartLba          = rdLbas(rf)
                    Floors(rf).TotalSectors      = sb->TotalSectors
                    Floors(rf).DirStartSector    = sb->DirStartSector
                    Floors(rf).DirSectorCount    = sb->DirSectorCount
                    Floors(rf).DataStartSector   = sb->DataStartSector
                    Floors(rf).BitmapStartSector = sb->BitmapStartSector
                    Floors(rf).BitmapSectorCount = sb->BitmapSectorCount
                    Floors(rf).DirChecksum       = sb->DirChecksum
                    Floors(rf).UsedSectors       = sb->NextFreeSector
                    CopyName(@Floors(rf).FloorName(0), Cast(ZString Ptr, @sb->FloorName(0)))
                    FloppyFloor0 = 1
                    mountedCount += 1
                End If
            End If
        Next
    End If

    Return mountedCount
End Function

Function Ramdisk_ReadSector(ByVal lba As UInteger, ByVal dstBuf As UByte Ptr) As Integer
    If lba >= RamdiskSecs Then Return 0
    Dim physAddr As UInteger = RamdiskBasePhys + (lba * 512)
    If physAddr < &h01FFF000 Then
        MemCopyBytes(dstBuf, Cast(UByte Ptr, KERNEL_VIRT_BASE + physAddr), 512)
    Else
        Dim savedFlags As UInteger = Cpu_SaveFlagsCli()
        Dim tmp As UByte Ptr = Vmm_MapTemp(physAddr And &hFFFFF000)
        MemCopyBytes(dstBuf, tmp + (physAddr And &hFFF), 512)
        Cpu_RestoreFlags(savedFlags)
    End If
    Return 1
End Function

Function Ramdisk_WriteSector(ByVal lba As UInteger, ByVal srcBuf As UByte Ptr) As Integer
    If lba >= RamdiskSecs Then Return 0
    Dim physAddr As UInteger = RamdiskBasePhys + (lba * 512)
    If physAddr < &h01FFF000 Then
        MemCopyBytes(Cast(UByte Ptr, KERNEL_VIRT_BASE + physAddr), srcBuf, 512)
    Else
        Dim savedFlags As UInteger = Cpu_SaveFlagsCli()
        Dim tmp As UByte Ptr = Vmm_MapTemp(physAddr And &hFFFFF000)
        MemCopyBytes(tmp + (physAddr And &hFFF), srcBuf, 512)
        Cpu_RestoreFlags(savedFlags)
    End If
    Return 1
End Function

Function HouseFS_ReadFloorSec(ByVal floorIdx As Integer, ByVal relSec As UInteger, ByVal secCount As UByte, ByVal dstBuf As UByte Ptr) As Integer
    If FloppyFloor0 <> 0 And (floorIdx = 0 Or floorIdx = 1) Then
        For s As UInteger = 0 To CUInt(secCount) - 1
            If Ramdisk_ReadSector(Floors(floorIdx).StartLba + relSec + s, dstBuf + (s * 512)) = 0 Then Return 0
        Next
        Return 1
    End If
    Return Ata_ReadSectors(Floors(floorIdx).StartLba + relSec, secCount, dstBuf)
End Function

Function HouseFS_WriteFloorSec(ByVal floorIdx As Integer, ByVal relSec As UInteger, ByVal secCount As UByte, ByVal srcBuf As UByte Ptr) As Integer
    If FloppyFloor0 <> 0 And (floorIdx = 0 Or floorIdx = 1) Then
        For s As UInteger = 0 To CUInt(secCount) - 1
            If Ramdisk_WriteSector(Floors(floorIdx).StartLba + relSec + s, srcBuf + (s * 512)) = 0 Then Return 0
        Next
        Return 1
    End If
    Return Ata_WriteSectors(Floors(floorIdx).StartLba + relSec, secCount, srcBuf)
End Function

Function HouseFS_LoadFloorDir(ByVal floorIdx As Integer) As Integer
    If floorIdx < 0 Or floorIdx >= NUM_FLOORS Then Return 0
    If Floors(floorIdx).Mounted = 0 Then Return 0
    Dim dSecs As UInteger = Floors(floorIdx).DirSectorCount
    If dSecs = 0 Or dSecs > HFS_MAX_DIR_SECTORS Then Return 0
    If HouseFS_ReadFloorSec(floorIdx, Floors(floorIdx).DirStartSector, CUByte(dSecs), @DirBuf(0)) = 0 Then Return 0

    If Floors(floorIdx).FsVersion >= 2 Then
        Dim calcDirCrc As UInteger = Hfs_Fnv1a32(@DirBuf(0), dSecs * 512)
        If calcDirCrc <> Floors(floorIdx).DirChecksum Then Return 0
    End If
    Return 1
End Function

Function HouseFS_SaveSuperblock(ByVal floorIdx As Integer) As Integer
    If floorIdx < 0 Or floorIdx >= NUM_FLOORS Then Return 0
    If Floors(floorIdx).Mounted = 0 Then Return 0
    If HouseFS_ReadFloorSec(floorIdx, 0, 1, @SectorBuf(0)) = 0 Then Return 0
    Dim sb As HouseFsSuperblock Ptr = Cast(HouseFsSuperblock Ptr, @SectorBuf(0))
    sb->NextFreeSector = Floors(floorIdx).NextFreeSector
    If Floors(floorIdx).FsVersion >= 2 Then
        sb->DirChecksum = Floors(floorIdx).DirChecksum
        sb->SbChecksum  = Hfs_Fnv1a32(@SectorBuf(0), 60)
    End If
    Return HouseFS_WriteFloorSec(floorIdx, 0, 1, @SectorBuf(0))
End Function

Function HouseFS_SaveFloorDir(ByVal floorIdx As Integer) As Integer
    If floorIdx < 0 Or floorIdx >= NUM_FLOORS Then Return 0
    If Floors(floorIdx).Mounted = 0 Then Return 0
    Dim dSecs As UInteger = Floors(floorIdx).DirSectorCount
    If dSecs = 0 Or dSecs > HFS_MAX_DIR_SECTORS Then Return 0
    If HouseFS_WriteFloorSec(floorIdx, Floors(floorIdx).DirStartSector, CUByte(dSecs), @DirBuf(0)) = 0 Then Return 0

    If Floors(floorIdx).FsVersion >= 2 Then
        Floors(floorIdx).DirChecksum = Hfs_Fnv1a32(@DirBuf(0), dSecs * 512)
        Return HouseFS_SaveSuperblock(floorIdx)
    End If
    Return 1
End Function

' Returns byte count read (>= 0) on success, or -1 on failure
Function HouseFS_ReadFile(ByVal roomId As Integer, ByVal fileName As UByte Ptr, ByVal outBuf As UByte Ptr, ByVal maxBytes As UInteger) As Integer
    Dim floorIdx As Integer = Room_GetFloor(roomId)
    If floorIdx < 0 Then Return -1
    If HouseFS_LoadFloorDir(floorIdx) = 0 Then Return -1

    Dim maxEnt As Integer = CInt(Floors(floorIdx).DirSectorCount) * 8
    Dim entries As HouseFsEntry Ptr = Cast(HouseFsEntry Ptr, @DirBuf(0))
    For i As Integer = 0 To maxEnt - 1
        If (entries[i].Flags And HFS_FLAG_IN_USE) <> 0 And entries[i].RoomId = CUByte(roomId) Then
            If StrEqualsUB(@entries[i].NameBuf(0), fileName) <> 0 Then
                Dim bytesToRead As UInteger = entries[i].ByteSize
                If bytesToRead > maxBytes Then bytesToRead = maxBytes
                Dim secs As UInteger = (bytesToRead + 511) \ 512
                If secs = 0 Then Return 0

                Dim relStart As UInteger = entries[i].StartSector
                For s As UInteger = 0 To secs - 1
                    If HouseFS_ReadFloorSec(floorIdx, relStart + s, 1, @SectorBuf(0)) = 0 Then Return -1
                    Dim chunk As UInteger = 512
                    If (s * 512) + chunk > bytesToRead Then chunk = bytesToRead - (s * 512)
                    MemCopyBytes(outBuf + (s * 512), @SectorBuf(0), chunk)
                Next
                Return CInt(bytesToRead)
            End If
        End If
    Next
    Return -1
End Function

' Atomic Write-and-Swap: allocate new sectors -> write payload -> commit dir+CRC -> free old sectors
Function HouseFS_WriteFile(ByVal roomId As Integer, ByVal fileName As UByte Ptr, ByVal dataBuf As UByte Ptr, ByVal byteSize As UInteger) As Integer
    If (Room_GetPolicy(roomId) And RPOL_READONLY) <> 0 Then Return 0
    If byteSize > HFS_MAX_FILE_BYTES Then Return 0

    Dim floorIdx As Integer = Room_GetFloor(roomId)
    If floorIdx < 0 Then Return 0
    If HouseFS_LoadFloorDir(floorIdx) = 0 Then Return 0

    Dim maxEnt As Integer = CInt(Floors(floorIdx).DirSectorCount) * 8
    Dim entries As HouseFsEntry Ptr = Cast(HouseFsEntry Ptr, @DirBuf(0))
    Dim slot As Integer = -1
    Dim existingSlot As Integer = -1

    For i As Integer = 0 To maxEnt - 1
        If (entries[i].Flags And HFS_FLAG_IN_USE) <> 0 And entries[i].RoomId = CUByte(roomId) Then
            If StrEqualsUB(@entries[i].NameBuf(0), fileName) <> 0 Then
                existingSlot = i
                Exit For
            End If
        ElseIf (entries[i].Flags And HFS_FLAG_IN_USE) = 0 And slot < 0 Then
            slot = i
        End If
    Next

    Dim oldStart As UInteger = 0
    Dim oldCount As UInteger = 0
    If existingSlot >= 0 Then
        slot = existingSlot
        oldStart = entries[existingSlot].StartSector
        oldCount = entries[existingSlot].SectorCount
    End If
    If slot < 0 Then Return 0

    Dim neededSecs As UInteger = (byteSize + 511) \ 512
    If neededSecs = 0 Then neededSecs = 1

    ' Step 1: Allocate NEW sectors (never overwrite old file in-place)
    Dim targetRelSec As UInteger = 0
    If Floors(floorIdx).FsVersion >= 2 Then
        targetRelSec = HouseFS_BitmapAlloc(floorIdx, neededSecs)
        If targetRelSec = 0 Then Return 0
    Else
        If Floors(floorIdx).NextFreeSector + neededSecs > Floors(floorIdx).TotalSectors Then Return 0
        targetRelSec = Floors(floorIdx).NextFreeSector
        Floors(floorIdx).NextFreeSector += neededSecs
        If HouseFS_SaveSuperblock(floorIdx) = 0 Then Return 0
    End If

    ' Step 2: Write full new payload to new sectors
    For s As UInteger = 0 To neededSecs - 1
        MemZero32(Cast(UInteger Ptr, @SectorBuf(0)), 128)
        Dim offset As UInteger = s * 512
        If offset < byteSize Then
            Dim chunk As UInteger = byteSize - offset
            If chunk > 512 Then chunk = 512
            MemCopyBytes(@SectorBuf(0), dataBuf + offset, chunk)
        End If
        If HouseFS_WriteFloorSec(floorIdx, targetRelSec + s, 1, @SectorBuf(0)) = 0 Then
            If Floors(floorIdx).FsVersion >= 2 Then HouseFS_BitmapFree(floorIdx, targetRelSec, neededSecs)
            Return 0
        End If
    Next

    ' Step 3: Atomic commit of directory entry + metadata checksums
    Dim fileFlags As UByte = HFS_FLAG_IN_USE
    Dim pol As UByte = Room_GetPolicy(roomId)
    If (pol And RPOL_NO_EXEC) <> 0 Then fileFlags = fileFlags Or HFS_FLAG_NO_EXEC
    If (pol And RPOL_HIDDEN)  <> 0 Then fileFlags = fileFlags Or HFS_FLAG_HIDDEN

    entries[slot].Flags       = fileFlags
    entries[slot].RoomId      = CUByte(roomId)
    entries[slot].Reserved    = 0
    entries[slot].StartSector = targetRelSec
    entries[slot].SectorCount = neededSecs
    entries[slot].ByteSize    = byteSize
    CopyName32Upper(@entries[slot].NameBuf(0), fileName)

    If HouseFS_SaveFloorDir(floorIdx) = 0 Then
        If Floors(floorIdx).FsVersion >= 2 Then HouseFS_BitmapFree(floorIdx, targetRelSec, neededSecs)
        Return 0
    End If

    ' Step 4: Reclaim old file sectors now that new version is safely committed
    If Floors(floorIdx).FsVersion >= 2 And existingSlot >= 0 And oldCount > 0 Then
        HouseFS_BitmapFree(floorIdx, oldStart, oldCount)
    End If
    Return 1
End Function

Function HouseFS_DeleteFile(ByVal roomId As Integer, ByVal fileName As UByte Ptr) As Integer
    If (Room_GetPolicy(roomId) And RPOL_READONLY) <> 0 Then Return 0
    Dim floorIdx As Integer = Room_GetFloor(roomId)
    If floorIdx < 0 Then Return 0
    If HouseFS_LoadFloorDir(floorIdx) = 0 Then Return 0

    Dim maxEnt As Integer = CInt(Floors(floorIdx).DirSectorCount) * 8
    Dim entries As HouseFsEntry Ptr = Cast(HouseFsEntry Ptr, @DirBuf(0))
    For i As Integer = 0 To maxEnt - 1
        If (entries[i].Flags And HFS_FLAG_IN_USE) <> 0 And entries[i].RoomId = CUByte(roomId) Then
            If StrEqualsUB(@entries[i].NameBuf(0), fileName) <> 0 Then
                Dim oldStart As UInteger = entries[i].StartSector
                Dim oldCount As UInteger = entries[i].SectorCount
                entries[i].Flags = 0
                entries[i].NameBuf(0) = 0
                If HouseFS_SaveFloorDir(floorIdx) = 0 Then Return 0
                If Floors(floorIdx).FsVersion >= 2 And oldCount > 0 Then
                    HouseFS_BitmapFree(floorIdx, oldStart, oldCount)
                End If
                Return 1
            End If
        End If
    Next
    Return 0
End Function

Function HouseFS_GetFileInfo(ByVal roomId As Integer, ByVal fileName As UByte Ptr, ByVal outInfo As HxpFileInfo Ptr) As Integer
    If outInfo = 0 Then Return 0
    Dim floorIdx As Integer = Room_GetFloor(roomId)
    If floorIdx < 0 Then Return 0

    Dim pol As UByte = Room_GetPolicy(roomId)
    If fileName[0] = 0 Then
        outInfo->ByteSize = 0
        outInfo->Flags    = 0
        outInfo->RoomId   = CUInt(roomId)
        outInfo->Policy   = CUInt(pol)
        Return 1
    End If

    If HouseFS_LoadFloorDir(floorIdx) = 0 Then Return 0
    Dim maxEnt As Integer = CInt(Floors(floorIdx).DirSectorCount) * 8
    Dim entries As HouseFsEntry Ptr = Cast(HouseFsEntry Ptr, @DirBuf(0))
    For i As Integer = 0 To maxEnt - 1
        If (entries[i].Flags And HFS_FLAG_IN_USE) <> 0 And entries[i].RoomId = CUByte(roomId) Then
            If StrEqualsUB(@entries[i].NameBuf(0), fileName) <> 0 Then
                outInfo->ByteSize = entries[i].ByteSize
                outInfo->Flags    = CUInt(entries[i].Flags)
                outInfo->RoomId   = CUInt(roomId)
                outInfo->Policy   = CUInt(pol)
                Return 1
            End If
        End If
    Next
    Return 0
End Function

Function HouseFS_ListRoom(ByVal roomId As Integer, ByVal targetIdx As UInteger, ByVal outEntry As HxpDirEntry Ptr) As Integer
    If outEntry = 0 Then Return -1
    Dim floorIdx As Integer = Room_GetFloor(roomId)
    If floorIdx < 0 Then Return -1
    If HouseFS_LoadFloorDir(floorIdx) = 0 Then Return -1

    Dim maxEnt As Integer = CInt(Floors(floorIdx).DirSectorCount) * 8
    Dim entries As HouseFsEntry Ptr = Cast(HouseFsEntry Ptr, @DirBuf(0))
    Dim matchIdx As UInteger = 0
    For i As Integer = 0 To maxEnt - 1
        If (entries[i].Flags And HFS_FLAG_IN_USE) <> 0 And entries[i].RoomId = CUByte(roomId) Then
            If matchIdx = targetIdx Then
                MemCopyBytes(@outEntry->NameBuf(0), @entries[i].NameBuf(0), 32)
                outEntry->ByteSize = entries[i].ByteSize
                outEntry->Flags    = CUInt(entries[i].Flags)
                Return 1
            End If
            matchIdx += 1
        End If
    Next
    Return 0
End Function

' ============================================================================
' HouseFS Streaming I/O Engine (Milestone 12: Uncapped Sector-Level Streams)
' ============================================================================
Sub HouseFS_StreamInit()
    For i As Integer = 0 To HFS_MAX_OPEN_FILES - 1
        HfsHandles(i).InUse = 0
        HfsHandles(i).OwnerTask = -1
    Next
End Sub

Function HouseFS_IsOwner(ByVal h As Integer, ByVal tid As Integer) As Integer
    If h < 0 Or h >= HFS_MAX_OPEN_FILES Then Return 0
    If HfsHandles(h).InUse = 0 Then Return 0
    If HfsHandles(h).OwnerTask = tid Then Return 1
    Return 0
End Function

Function HouseFS_StreamGrow(ByVal h As Integer, ByVal neededSecs As UInteger) As Integer
    If neededSecs <= HfsHandles(h).AllocSectors Then Return 1
    Dim floorIdx As Integer = CInt(HfsHandles(h).FloorIdx)
    If Floors(floorIdx).FsVersion < 2 Then Return 0

    Dim newSecs As UInteger = neededSecs + 32
    Dim newStart As UInteger = HouseFS_BitmapAlloc(floorIdx, newSecs)
    If newStart = 0 Then
        newSecs = neededSecs
        newStart = HouseFS_BitmapAlloc(floorIdx, newSecs)
        If newStart = 0 Then Return 0
    End If

    Dim oldStart As UInteger = HfsHandles(h).StartSector
    Dim oldAlloc As UInteger = HfsHandles(h).AllocSectors
    Dim copySecs As UInteger = (HfsHandles(h).FileSize + 511) \ 512
    If copySecs > oldAlloc Then copySecs = oldAlloc
    Dim baseLba As UInteger = Floors(floorIdx).StartLba

    For s As UInteger = 0 To copySecs - 1
        If HouseFS_ReadFloorSec(floorIdx, oldStart + s, 1, @SectorBuf(0)) = 0 Then
            HouseFS_BitmapFree(floorIdx, newStart, newSecs)
            Return 0
        End If
        If HouseFS_WriteFloorSec(floorIdx, newStart + s, 1, @SectorBuf(0)) = 0 Then
            HouseFS_BitmapFree(floorIdx, newStart, newSecs)
            Return 0
        End If
    Next

    If oldAlloc > 0 Then
        HouseFS_BitmapFree(floorIdx, oldStart, oldAlloc)
    End If
    HfsHandles(h).StartSector  = newStart
    HfsHandles(h).AllocSectors = newSecs
    Return 1
End Function

Function HouseFS_StreamOpen(ByVal roomId As Integer, ByVal fileName As UByte Ptr, ByVal mode As UByte, ByVal preallocBytes As UInteger, ByVal ownerTid As Integer) As Integer
    If fileName = 0 OrElse fileName[0] = 0 Then Return -1
    If mode <> HFS_MODE_READ And mode <> HFS_MODE_WRITE Then Return -1

    Dim floorIdx As Integer = Room_GetFloor(roomId)
    If floorIdx < 0 Or Floors(floorIdx).Mounted = 0 Then Return -1
    If mode = HFS_MODE_WRITE And (Room_GetPolicy(roomId) And RPOL_READONLY) <> 0 Then Return -1

    Dim slot As Integer = -1
    For i As Integer = 0 To HFS_MAX_OPEN_FILES - 1
        If HfsHandles(i).InUse = 0 Then
            slot = i
            Exit For
        End If
    Next
    If slot < 0 Then Return -1

    If HouseFS_LoadFloorDir(floorIdx) = 0 Then Return -1
    Dim maxEnt As Integer = CInt(Floors(floorIdx).DirSectorCount) * 8
    Dim entries As HouseFsEntry Ptr = Cast(HouseFsEntry Ptr, @DirBuf(0))

    Dim foundIdx As Integer = -1
    Dim freeDirIdx As Integer = -1
    For i As Integer = 0 To maxEnt - 1
        If (entries[i].Flags And HFS_FLAG_IN_USE) <> 0 And entries[i].RoomId = CUByte(roomId) Then
            If StrEqualsUB(@entries[i].NameBuf(0), fileName) <> 0 Then
                foundIdx = i
                Exit For
            End If
        ElseIf (entries[i].Flags And HFS_FLAG_IN_USE) = 0 And freeDirIdx < 0 Then
            freeDirIdx = i
        End If
    Next

    If mode = HFS_MODE_READ Then
        If foundIdx < 0 Then Return -1
        HfsHandles(slot).InUse        = 1
        HfsHandles(slot).Mode         = HFS_MODE_READ
        HfsHandles(slot).RoomId       = CUByte(roomId)
        HfsHandles(slot).FloorIdx     = CUByte(floorIdx)
        HfsHandles(slot).OwnerTask    = ownerTid
        HfsHandles(slot).DirSlot      = foundIdx
        HfsHandles(slot).StartSector  = entries[foundIdx].StartSector
        HfsHandles(slot).AllocSectors = entries[foundIdx].SectorCount
        HfsHandles(slot).FileSize     = entries[foundIdx].ByteSize
        HfsHandles(slot).Pos          = 0
        HfsHandles(slot).OldStart     = 0
        HfsHandles(slot).OldCount     = 0
        CopyName32Upper(@HfsHandles(slot).NameBuf(0), fileName)
        Return slot
    End If

    ' HFS_MODE_WRITE: allocate initial extent for atomic write-and-swap on close
    Dim targetDir As Integer = foundIdx
    Dim oldStart As UInteger = 0
    Dim oldCount As UInteger = 0
    If foundIdx >= 0 Then
        oldStart = entries[foundIdx].StartSector
        oldCount = entries[foundIdx].SectorCount
    Else
        targetDir = freeDirIdx
    End If
    If targetDir < 0 Then Return -1

    Dim initSecs As UInteger = 16
    If preallocBytes > 0 Then
        initSecs = (preallocBytes + 511) \ 512
        If initSecs = 0 Then initSecs = 1
    End If

    Dim startSec As UInteger = 0
    If Floors(floorIdx).FsVersion >= 2 Then
        startSec = HouseFS_BitmapAlloc(floorIdx, initSecs)
        If startSec = 0 And initSecs > 1 Then
            initSecs = 1
            startSec = HouseFS_BitmapAlloc(floorIdx, 1)
        End If
        If startSec = 0 Then Return -1
    Else
        If Floors(floorIdx).NextFreeSector + initSecs > Floors(floorIdx).TotalSectors Then Return -1
        startSec = Floors(floorIdx).NextFreeSector
        Floors(floorIdx).NextFreeSector += initSecs
        If HouseFS_SaveSuperblock(floorIdx) = 0 Then Return -1
    End If

    HfsHandles(slot).InUse        = 1
    HfsHandles(slot).Mode         = HFS_MODE_WRITE
    HfsHandles(slot).RoomId       = CUByte(roomId)
    HfsHandles(slot).FloorIdx     = CUByte(floorIdx)
    HfsHandles(slot).OwnerTask    = ownerTid
    HfsHandles(slot).DirSlot      = targetDir
    HfsHandles(slot).StartSector  = startSec
    HfsHandles(slot).AllocSectors = initSecs
    HfsHandles(slot).FileSize     = 0
    HfsHandles(slot).Pos          = 0
    HfsHandles(slot).OldStart     = oldStart
    HfsHandles(slot).OldCount     = oldCount
    CopyName32Upper(@HfsHandles(slot).NameBuf(0), fileName)
    Return slot
End Function

Function HouseFS_StreamRead(ByVal h As Integer, ByVal dstBuf As UByte Ptr, ByVal maxBytes As UInteger) As Integer
    If h < 0 Or h >= HFS_MAX_OPEN_FILES Or HfsHandles(h).InUse = 0 Then Return -1
    If HfsHandles(h).Mode <> HFS_MODE_READ Then Return -1
    If maxBytes = 0 Then Return 0
    If HfsHandles(h).Pos >= HfsHandles(h).FileSize Then Return 0

    Dim avail As UInteger = HfsHandles(h).FileSize - HfsHandles(h).Pos
    Dim toRead As UInteger = maxBytes
    If toRead > avail Then toRead = avail

    Dim floorIdx As Integer = CInt(HfsHandles(h).FloorIdx)
    Dim done As UInteger = 0
    While done < toRead
        Dim curPos As UInteger = HfsHandles(h).Pos
        Dim secOff As UInteger = curPos \ 512
        Dim inSec  As UInteger = curPos Mod 512
        Dim chunk  As UInteger = 512 - inSec
        If chunk > (toRead - done) Then chunk = toRead - done

        If HouseFS_ReadFloorSec(floorIdx, HfsHandles(h).StartSector + secOff, 1, @SectorBuf(0)) = 0 Then
            If done > 0 Then Return CInt(done)
            Return -1
        End If
        MemCopyBytes(dstBuf + done, @SectorBuf(inSec), chunk)
        HfsHandles(h).Pos += chunk
        done += chunk
    Wend
    Return CInt(done)
End Function

Function HouseFS_StreamWrite(ByVal h As Integer, ByVal srcBuf As UByte Ptr, ByVal byteCount As UInteger) As Integer
    If h < 0 Or h >= HFS_MAX_OPEN_FILES Or HfsHandles(h).InUse = 0 Then Return -1
    If HfsHandles(h).Mode <> HFS_MODE_WRITE Then Return -1
    If byteCount = 0 Then Return 0

    Dim endPos As UInteger = HfsHandles(h).Pos + byteCount
    If endPos < HfsHandles(h).Pos Then Return -1
    Dim neededSecs As UInteger = (endPos + 511) \ 512
    If neededSecs = 0 Then neededSecs = 1

    If neededSecs > HfsHandles(h).AllocSectors Then
        If HouseFS_StreamGrow(h, neededSecs) = 0 Then Return -1
    End If

    Dim floorIdx As Integer = CInt(HfsHandles(h).FloorIdx)
    Dim baseLba As UInteger = Floors(floorIdx).StartLba
    Dim done As UInteger = 0

    While done < byteCount
        Dim curPos As UInteger = HfsHandles(h).Pos
        Dim secOff As UInteger = curPos \ 512
        Dim inSec  As UInteger = curPos Mod 512
        Dim chunk  As UInteger = 512 - inSec
        If chunk > (byteCount - done) Then chunk = byteCount - done

        If inSec <> 0 Or chunk < 512 Then
            If (secOff * 512) < HfsHandles(h).FileSize Then
                If HouseFS_ReadFloorSec(floorIdx, HfsHandles(h).StartSector + secOff, 1, @SectorBuf(0)) = 0 Then Return -1
            Else
                MemZero32(Cast(UInteger Ptr, @SectorBuf(0)), 128)
            End If
        End If

        MemCopyBytes(@SectorBuf(inSec), srcBuf + done, chunk)
        If HouseFS_WriteFloorSec(floorIdx, HfsHandles(h).StartSector + secOff, 1, @SectorBuf(0)) = 0 Then Return -1

        HfsHandles(h).Pos += chunk
        If HfsHandles(h).Pos > HfsHandles(h).FileSize Then
            HfsHandles(h).FileSize = HfsHandles(h).Pos
        End If
        done += chunk
    Wend
    Return CInt(done)
End Function

Function HouseFS_StreamSeek(ByVal h As Integer, ByVal offset As Integer, ByVal whence As UInteger) As Integer
    If h < 0 Or h >= HFS_MAX_OPEN_FILES Or HfsHandles(h).InUse = 0 Then Return -1
    Dim basePos As Integer = 0
    If whence = HFS_SEEK_SET Then
        basePos = 0
    ElseIf whence = HFS_SEEK_CUR Then
        basePos = CInt(HfsHandles(h).Pos)
    ElseIf whence = HFS_SEEK_END Then
        basePos = CInt(HfsHandles(h).FileSize)
    Else
        Return -1
    End If

    Dim newPos As Integer = basePos + offset
    If newPos < 0 Or CUInt(newPos) > HfsHandles(h).FileSize Then Return -1
    HfsHandles(h).Pos = CUInt(newPos)
    Return newPos
End Function

Function HouseFS_StreamClose(ByVal h As Integer) As Integer
    If h < 0 Or h >= HFS_MAX_OPEN_FILES Or HfsHandles(h).InUse = 0 Then Return -1

    Dim res As Integer = 0
    If HfsHandles(h).Mode = HFS_MODE_WRITE Then
        Dim floorIdx As Integer = CInt(HfsHandles(h).FloorIdx)
        Dim roomId   As Integer = CInt(HfsHandles(h).RoomId)
        Dim usedSecs As UInteger = (HfsHandles(h).FileSize + 511) \ 512
        If usedSecs = 0 Then usedSecs = 1

        ' Trim excess preallocated trailing sectors
        If Floors(floorIdx).FsVersion >= 2 And HfsHandles(h).AllocSectors > usedSecs Then
            HouseFS_BitmapFree(floorIdx, HfsHandles(h).StartSector + usedSecs, HfsHandles(h).AllocSectors - usedSecs)
        End If

        If HouseFS_LoadFloorDir(floorIdx) <> 0 Then
            Dim entries As HouseFsEntry Ptr = Cast(HouseFsEntry Ptr, @DirBuf(0))
            Dim slot As Integer = HfsHandles(h).DirSlot
            Dim fileFlags As UByte = HFS_FLAG_IN_USE
            Dim pol As UByte = Room_GetPolicy(roomId)
            If (pol And RPOL_NO_EXEC) <> 0 Then fileFlags = fileFlags Or HFS_FLAG_NO_EXEC
            If (pol And RPOL_HIDDEN)  <> 0 Then fileFlags = fileFlags Or HFS_FLAG_HIDDEN

            entries[slot].Flags       = fileFlags
            entries[slot].RoomId      = CUByte(roomId)
            entries[slot].Reserved    = 0
            entries[slot].StartSector = HfsHandles(h).StartSector
            entries[slot].SectorCount = usedSecs
            entries[slot].ByteSize    = HfsHandles(h).FileSize
            MemCopyBytes(@entries[slot].NameBuf(0), @HfsHandles(h).NameBuf(0), 32)

            If HouseFS_SaveFloorDir(floorIdx) <> 0 Then
                If Floors(floorIdx).FsVersion >= 2 And HfsHandles(h).OldCount > 0 Then
                    HouseFS_BitmapFree(floorIdx, HfsHandles(h).OldStart, HfsHandles(h).OldCount)
                End If
                res = 0
            Else
                If Floors(floorIdx).FsVersion >= 2 Then
                    HouseFS_BitmapFree(floorIdx, HfsHandles(h).StartSector, usedSecs)
                End If
                res = -1
            End If
        Else
            If Floors(floorIdx).FsVersion >= 2 Then
                HouseFS_BitmapFree(floorIdx, HfsHandles(h).StartSector, usedSecs)
            End If
            res = -1
        End If
    End If

    HfsHandles(h).InUse = 0
    HfsHandles(h).OwnerTask = -1
    Return res
End Function

Sub HouseFS_ReleaseOwner(ByVal tid As Integer)
    For i As Integer = 0 To HFS_MAX_OPEN_FILES - 1
        If HfsHandles(i).InUse <> 0 And HfsHandles(i).OwnerTask = tid Then
            If HfsHandles(i).Mode = HFS_MODE_WRITE Then
                Dim floorIdx As Integer = CInt(HfsHandles(i).FloorIdx)
                If Floors(floorIdx).FsVersion >= 2 And HfsHandles(i).AllocSectors > 0 Then
                    HouseFS_BitmapFree(floorIdx, HfsHandles(i).StartSector, HfsHandles(i).AllocSectors)
                End If
            End If
            HfsHandles(i).InUse = 0
            HfsHandles(i).OwnerTask = -1
        End If
    Next
End Sub

' ============================================================================
' DRAWER:BLUEPRNT.TXT Driver Manifest & Ring 0 .DRV ABI Validator
' ============================================================================
' ============================================================================
' PCI Configuration Space Enumeration (Mechanism #1: 0xCF8 / 0xCFC)
' ============================================================================
Function Pci_ReadConfig32 cdecl (ByVal bus As UInteger, ByVal dev As UInteger, ByVal fn As UInteger, ByVal regOff As UInteger) As UInteger
    Dim addr As UInteger = &h80000000 Or ((bus And &hFF) Shl 16) Or ((dev And &h1F) Shl 11) Or ((fn And &h07) Shl 8) Or (regOff And &hFC)
    OutL(PCI_CONFIG_ADDR, addr)
    Return InL(PCI_CONFIG_DATA)
End Function

Sub Pci_WriteConfig32 cdecl (ByVal bus As UInteger, ByVal dev As UInteger, ByVal fn As UInteger, ByVal regOff As UInteger, ByVal value As UInteger)
    Dim addr As UInteger = &h80000000 Or ((bus And &hFF) Shl 16) Or ((dev And &h1F) Shl 11) Or ((fn And &h07) Shl 8) Or (regOff And &hFC)
    OutL(PCI_CONFIG_ADDR, addr)
    OutL(PCI_CONFIG_DATA, value)
End Sub

Function Pci_ScanBus() As Integer
    PciCount = 0
    For bus As UInteger = 0 To 3
        For dev As UInteger = 0 To 31
            Dim id0 As UInteger = Pci_ReadConfig32(bus, dev, 0, 0)
            Dim vid0 As UShort = CUShort(id0 And &hFFFF)
            If vid0 = &hFFFF Or vid0 = 0 Then Continue For

            Dim hdrReg As UInteger = Pci_ReadConfig32(bus, dev, 0, &h0C)
            Dim hdrType As UByte = CUByte((hdrReg Shr 16) And &hFF)
            Dim maxFn As UInteger = 0
            If (hdrType And &h80) <> 0 Then maxFn = 7

            For fn As UInteger = 0 To maxFn
                Dim idReg As UInteger = Pci_ReadConfig32(bus, dev, fn, 0)
                Dim vid As UShort = CUShort(idReg And &hFFFF)
                If vid = &hFFFF Or vid = 0 Then Continue For

                If PciCount < PCI_MAX_DEVICES Then
                    Dim clsReg As UInteger = Pci_ReadConfig32(bus, dev, fn, &h08)
                    Dim bar0Reg As UInteger = Pci_ReadConfig32(bus, dev, fn, &h10)
                    Dim irqReg As UInteger = Pci_ReadConfig32(bus, dev, fn, &h3C)

                    PciDevs(PciCount).Bus       = CUByte(bus)
                    PciDevs(PciCount).Dev       = CUByte(dev)
                    PciDevs(PciCount).Func      = CUByte(fn)
                    PciDevs(PciCount).VendorId  = vid
                    PciDevs(PciCount).DeviceId  = CUShort((idReg Shr 16) And &hFFFF)
                    PciDevs(PciCount).ClassCode = CUByte((clsReg Shr 24) And &hFF)
                    PciDevs(PciCount).SubClass  = CUByte((clsReg Shr 16) And &hFF)
                    PciDevs(PciCount).ProgIf    = CUByte((clsReg Shr 8) And &hFF)
                    PciDevs(PciCount).HeaderTyp = hdrType
                    PciDevs(PciCount).Bar0      = bar0Reg
                    PciDevs(PciCount).IrqLine   = CUByte(irqReg And &hFF)
                    PciCount += 1
                End If
            Next
        Next
    Next
    Return PciCount
End Function

' ============================================================================
' Kernel-to-Driver Bridge Callbacks & NIC Packet Dispatch
' ============================================================================
Function DrvApi_AllocDmaPage cdecl () As UInteger
    Return Pmm_AllocLowFrame()
End Function

Sub DrvApi_FreeDmaPage cdecl (ByVal physAddr As UInteger)
    Pmm_FreeFrame(physAddr)
End Sub

Function DrvApi_MapMmio cdecl (ByVal physAddr As UInteger, ByVal pageCount As UInteger) As UInteger
    If MmioNextVirt = 0 Then MmioNextVirt = MMIO_VIRT_BASE
    If pageCount = 0 Or pageCount > 256 Then Return 0
    Dim alignedPhys As UInteger = physAddr And &hFFFFF000
    Dim pageOff     As UInteger = physAddr And &hFFF
    Dim baseVirt    As UInteger = MmioNextVirt
    Dim byteSpan    As UInteger = pageCount * PAGE_SIZE
    If (baseVirt + byteSpan) < baseVirt Or (baseVirt + byteSpan) > MMIO_VIRT_LIMIT Then Return 0
    For pg As UInteger = 0 To pageCount - 1
        If Vmm_MapPage(KernelPdVirt, baseVirt + (pg * PAGE_SIZE), alignedPhys + (pg * PAGE_SIZE), PAGE_WRITABLE Or PAGE_PWT Or PAGE_PCD) = 0 Then
            Return 0
        End If
    Next
    MmioNextVirt = baseVirt + byteSpan
    Vmm_SyncKernelPde(baseVirt)
    If (baseVirt Shr 22) <> ((MmioNextVirt - 1) Shr 22) Then Vmm_SyncKernelPde(MmioNextVirt - 1)
    Return baseVirt + pageOff
End Function

Function DrvApi_GetTicks cdecl () As UInteger
    Return SystemTicks
End Function

Function DrvApi_RegisterNic cdecl (ByVal opsPtr As NicOps Ptr) As Integer
    If opsPtr = 0 Or NicPresent <> 0 Then Return 0
    MemCopyBytes(Cast(UByte Ptr, @NicCur), Cast(UByte Ptr, opsPtr), SizeOf(NicOps))
    NicPresent   = 1
    NicTxPackets = 0
    NicRxPackets = 0
    Return 1
End Function

Function Nic_SendFrame(ByVal buf As UByte Ptr, ByVal length As UInteger) As Integer
    If NicPresent = 0 Or NicCur.SendFn = 0 Then Return -1
    If length < 14 Or length > NIC_MAX_FRAME Then Return -1
    Dim savedFlags As UInteger = Cpu_SaveFlagsCli()
    Dim fnSend As Function cdecl (ByVal b As UByte Ptr, ByVal l As UInteger) As Integer
    fnSend = Cast(Any Ptr, NicCur.SendFn)
    Dim res As Integer = fnSend(buf, length)
    If res >= 0 Then NicTxPackets += 1
    Cpu_RestoreFlags(savedFlags)
    Return res
End Function

Function Nic_PollFrame(ByVal outBuf As UByte Ptr, ByVal maxLen As UInteger) As Integer
    If NicPresent = 0 Or NicCur.PollFn = 0 Then Return -1
    Dim savedFlags As UInteger = Cpu_SaveFlagsCli()
    Dim fnPoll As Function cdecl (ByVal b As UByte Ptr, ByVal m As UInteger) As Integer
    fnPoll = Cast(Any Ptr, NicCur.PollFn)
    Dim n As Integer = fnPoll(outBuf, maxLen)
    If n > 0 Then NicRxPackets += 1
    Cpu_RestoreFlags(savedFlags)
    Return n
End Function

Sub Pic_SetIrqMask(ByVal irqNum As UInteger, ByVal masked As Integer)
    If irqNum >= 16 Then Exit Sub
    If irqNum < 8 Then
        Dim m As UByte = InB(PIC1_DATA)
        Dim bitMask As UByte = CUByte(1 Shl irqNum)
        If masked <> 0 Then m = m Or bitMask Else m = m And (Not bitMask)
        OutB(PIC1_DATA, m)
    Else
        If masked = 0 Then
            OutB(PIC1_DATA, InB(PIC1_DATA) And (Not &h04))
        End If
        Dim m As UByte = InB(PIC2_DATA)
        Dim bitMask As UByte = CUByte(1 Shl (irqNum - 8))
        If masked <> 0 Then m = m Or bitMask Else m = m And (Not bitMask)
        OutB(PIC2_DATA, m)
    End If
End Sub

Function DrvApi_RegisterIrq cdecl (ByVal irqNum As UInteger, ByVal handlerFn As UInteger) As Integer
    If irqNum >= 16 Or irqNum = 0 Or irqNum = 1 Or irqNum = 2 Or irqNum = 12 Then Return 0
    If handlerFn < DRV_LOAD_BASE Or handlerFn >= DRV_LOAD_LIMIT Then Return 0
    If DrvIrqHandlers(irqNum) <> 0 Then Return 0
    DrvIrqHandlers(irqNum) = handlerFn
    Pic_SetIrqMask(irqNum, 0)
    Return 1
End Function

Sub DrvApi_InjectMouse cdecl (ByVal dx As Integer, ByVal dy As Integer, ByVal buttons As UInteger)
    MousePresent = 1
    MouseDX += dx
    MouseDY += dy
    MouseButtons = buttons And &h07
    Dim maxPxX As Integer = (CInt(ConCols) * 8) - 1
    Dim maxPxY As Integer = (CInt(ConRows) * 16) - 1
    MousePxX += dx
    MousePxY += dy
    If MousePxX < 0 Then MousePxX = 0
    If MousePxX > maxPxX Then MousePxX = maxPxX
    If MousePxY < 0 Then MousePxY = 0
    If MousePxY > maxPxY Then MousePxY = maxPxY
    MouseCellX = MousePxX \ 8
    MouseCellY = MousePxY \ 16
End Sub

Declare Sub Kbd_Enqueue(ByVal code As UByte)

Sub DrvApi_InjectKey cdecl (ByVal keyByte As UByte)
    If keyByte <> 0 Then Kbd_Enqueue(keyByte)
End Sub

Function DrvApi_RegisterAudio cdecl (ByVal opsPtr As AudioOps Ptr) As Integer
    If opsPtr = 0 Or AudioPresent <> 0 Then Return 0
    MemCopyBytes(Cast(UByte Ptr, @AudioCur), Cast(UByte Ptr, opsPtr), SizeOf(AudioOps))
    AudioPresent = 1
    Return 1
End Function

Function DrvApi_RegisterUsb cdecl (ByVal opsPtr As UsbOps Ptr) As Integer
    If opsPtr = 0 Or UsbPresent <> 0 Then Return 0
    MemCopyBytes(Cast(UByte Ptr, @UsbCur), Cast(UByte Ptr, opsPtr), SizeOf(UsbOps))
    UsbPresent = 1
    Return 1
End Function

Sub Usb_Poll()
    If UsbPresent = 0 Or UsbCur.PollFn = 0 Then Exit Sub
    Dim fnPoll As Sub cdecl ()
    fnPoll = Cast(Any Ptr, UsbCur.PollFn)
    fnPoll()
End Sub

Function Usb_ReadSector(ByVal lba As UInteger, ByVal dstBuf As UByte Ptr) As Integer
    If UsbPresent = 0 Or UsbCur.ReadSecFn = 0 Then Return 0
    Dim fnRd As Function cdecl (ByVal l As UInteger, ByVal b As UByte Ptr) As Integer
    fnRd = Cast(Any Ptr, UsbCur.ReadSecFn)
    Return fnRd(lba, dstBuf)
End Function

Function Usb_WriteSector(ByVal lba As UInteger, ByVal srcBuf As UByte Ptr) As Integer
    If UsbPresent = 0 Or UsbCur.WriteSecFn = 0 Then Return 0
    Dim fnWr As Function cdecl (ByVal l As UInteger, ByVal b As UByte Ptr) As Integer
    fnWr = Cast(Any Ptr, UsbCur.WriteSecFn)
    Return fnWr(lba, srcBuf)
End Function

Function Usb_GetInfo(ByVal what As UInteger) As UInteger
    If UsbPresent = 0 Or UsbCur.InfoFn = 0 Then Return 0
    Dim fnInf As Function cdecl (ByVal w As UInteger) As UInteger
    fnInf = Cast(Any Ptr, UsbCur.InfoFn)
    Return fnInf(what)
End Function

Function Drv_RangeFree(ByVal loadBase As UInteger, ByVal pageCount As UInteger) As Integer
    Dim reqEnd As UInteger = loadBase + (pageCount * PAGE_SIZE)
    If (loadBase And &hFFF) <> 0 Then Return 0
    If loadBase < DRV_LOAD_BASE Or reqEnd < loadBase Or reqEnd > DRV_LOAD_LIMIT Then Return 0
    For i As Integer = 0 To DRV_MAX_MANIFEST - 1
        If DrvList(i).Status = DRV_ST_LOADED AndAlso DrvList(i).PageCount > 0 Then
            Dim uStart As UInteger = DrvList(i).LoadBase
            Dim uEnd   As UInteger = uStart + (DrvList(i).PageCount * PAGE_SIZE)
            If loadBase < uEnd And reqEnd > uStart Then Return 0
        End If
    Next
    Return 1
End Function

Sub Drv_UnloadSlot(ByVal loadBase As UInteger, ByVal pageCount As UInteger)
    Dim endAddr As UInteger = loadBase + (pageCount * PAGE_SIZE)
    For irq As UInteger = 0 To 15
        If DrvIrqHandlers(irq) >= loadBase And DrvIrqHandlers(irq) < endAddr Then
            DrvIrqHandlers(irq) = 0
            If irq <> 0 And irq <> 1 And irq <> 2 And irq <> 4 And irq <> 12 Then
                Pic_SetIrqMask(irq, 1)
            End If
        End If
    Next
    If NicPresent <> 0 AndAlso _
       ((NicCur.SendFn >= loadBase And NicCur.SendFn < endAddr) Or _
        (NicCur.PollFn >= loadBase And NicCur.PollFn < endAddr)) Then
        NicPresent    = 0
        NicCur.SendFn = 0
        NicCur.PollFn = 0
    End If
    If AudioPresent <> 0 AndAlso _
       AudioCur.WritePcmFn >= loadBase And AudioCur.WritePcmFn < endAddr Then
        AudioPresent        = 0
        AudioCur.WritePcmFn = 0
        AudioCur.StopFn     = 0
        AudioCur.FmWriteFn  = 0
        AudioCur.StatusFn   = 0
    End If
    If UsbPresent <> 0 AndAlso _
       UsbCur.PollFn >= loadBase And UsbCur.PollFn < endAddr Then
        UsbPresent        = 0
        UsbCur.PollFn     = 0
        UsbCur.ReadSecFn  = 0
        UsbCur.WriteSecFn = 0
        UsbCur.InfoFn     = 0
    End If
    For pg As UInteger = 0 To pageCount - 1
        Dim vAddr As UInteger = loadBase + (pg * PAGE_SIZE)
        Dim pAddr As UInteger = Vmm_GetPhysAddr(KernelPdVirt, vAddr)
        If pAddr <> 0 Then
            Vmm_UnmapPage(KernelPdVirt, vAddr)
            Pmm_FreeFrame(pAddr)
        End If
    Next
End Sub

Sub Blueprint_ValidateDriver(ByVal idx As Integer)
    Dim nRead As Integer = HouseFS_ReadFile(ROOM_DRAWER, @DrvList(idx).NameBuf(0), @FileIoBuf(0), HFS_MAX_FILE_BYTES)
    If nRead < 32 Then
        DrvList(idx).Status = DRV_ST_MISSING
        Exit Sub
    End If

    ' Validate 32-byte "HDRV" v1 ABI header (rolls back cleanly on mismatch)
    Dim hdr As DrvHeader Ptr = Cast(DrvHeader Ptr, @FileIoBuf(0))
    If hdr->Magic(0) <> 72 Or hdr->Magic(1) <> 68 Or hdr->Magic(2) <> 82 Or hdr->Magic(3) <> 86 Then
        DrvList(idx).Status = DRV_ST_BAD_ABI
        Exit Sub
    End If
    If hdr->Version <> 1 Or hdr->ApiVersion <> DRV_API_VERSION Then
        DrvList(idx).Status = DRV_ST_BAD_ABI
        Exit Sub
    End If
    Dim payloadBytes As UInteger = hdr->CodeSize + hdr->DataSize
    If payloadBytes = 0 Or (32 + payloadBytes) > CUInt(nRead) Or hdr->EntryOffset >= hdr->CodeSize Then
        DrvList(idx).Status = DRV_ST_BAD_ABI
        Exit Sub
    End If

    Dim loadBase As UInteger = hdr->LoadBase
    If loadBase = 0 Then loadBase = DRV_LOAD_BASE

    Dim totalBytes As UInteger = payloadBytes + hdr->BssSize
    Dim pageCount As UInteger = (totalBytes + PAGE_SIZE - 1) \ PAGE_SIZE
    If pageCount = 0 Then pageCount = 1

    DrvList(idx).CodeSize   = hdr->CodeSize
    DrvList(idx).ApiVersion = hdr->ApiVersion
    DrvList(idx).LoadBase   = loadBase
    DrvList(idx).PageCount  = 0

    ' Keep verified-only if requested virtual slot overlaps an already-loaded .DRV
    If Drv_RangeFree(loadBase, pageCount) = 0 Then
        If (loadBase And &hFFF) <> 0 Or loadBase < DRV_LOAD_BASE Or (loadBase + pageCount * PAGE_SIZE) > DRV_LOAD_LIMIT Then
            DrvList(idx).Status = DRV_ST_BAD_ABI
        Else
            DrvList(idx).Status = DRV_ST_OK
        End If
        Exit Sub
    End If

    ' Populate extended Kernel-to-Driver API table (+0..+24 unchanged)
    KernelDrvApi.ApiVersion    = DRV_API_VERSION
    KernelDrvApi.PciRead32     = Cast(UInteger, @Pci_ReadConfig32)
    KernelDrvApi.PciWrite32    = Cast(UInteger, @Pci_WriteConfig32)
    KernelDrvApi.AllocDmaPage  = Cast(UInteger, @DrvApi_AllocDmaPage)
    KernelDrvApi.FreeDmaPage   = Cast(UInteger, @DrvApi_FreeDmaPage)
    KernelDrvApi.RegisterNic   = Cast(UInteger, @DrvApi_RegisterNic)
    KernelDrvApi.GetTicks      = Cast(UInteger, @DrvApi_GetTicks)
    KernelDrvApi.RegisterIrq   = Cast(UInteger, @DrvApi_RegisterIrq)
    KernelDrvApi.InjectMouse   = Cast(UInteger, @DrvApi_InjectMouse)
    KernelDrvApi.InjectKey     = Cast(UInteger, @DrvApi_InjectKey)
    KernelDrvApi.RegisterAudio = Cast(UInteger, @DrvApi_RegisterAudio)
    KernelDrvApi.RegisterUsb   = Cast(UInteger, @DrvApi_RegisterUsb)
    KernelDrvApi.MapMmio       = Cast(UInteger, @DrvApi_MapMmio)

    ' Map & copy Ring 0 driver image into its requested virtual slot
    For pg As UInteger = 0 To pageCount - 1
        Dim physF As UInteger = Pmm_AllocLowFrame()
        If physF = 0 Or Vmm_MapPage(KernelPdVirt, loadBase + (pg * PAGE_SIZE), physF, PAGE_WRITABLE) = 0 Then
            If physF <> 0 Then Pmm_FreeFrame(physF)
            Drv_UnloadSlot(loadBase, pg)
            DrvList(idx).Status = DRV_ST_BAD_ABI
            Exit Sub
        End If
        Dim srcOff As UInteger = pg * PAGE_SIZE
        If srcOff < payloadBytes Then
            Dim chunk As UInteger = payloadBytes - srcOff
            If chunk > PAGE_SIZE Then chunk = PAGE_SIZE
            MemCopyBytes(Cast(UByte Ptr, loadBase + srcOff), @FileIoBuf(32 + srcOff), chunk)
        End If
    Next

    ' Invoke Ring 0 driver init(api); roll back cleanly if hardware is not present
    Dim initFn As Function cdecl (ByVal api As DrvKernelApi Ptr) As Integer
    initFn = Cast(Any Ptr, loadBase + hdr->EntryOffset)
    If initFn(@KernelDrvApi) <> 0 Then
        DrvLoadedPages         += pageCount
        DrvList(idx).PageCount  = pageCount
        DrvList(idx).Status     = DRV_ST_LOADED
    Else
        Drv_UnloadSlot(loadBase, pageCount)
        DrvList(idx).Status = DRV_ST_NO_HW
    End If
End Sub

Function Blueprint_Load() As Integer
    BlueprintLoaded = 0
    HouseName(0) = 72 : HouseName(1) = 79 : HouseName(2) = 77 : HouseName(3) = 69 : HouseName(4) = 0 ' "HOME"
    PatioEnabled    = 0
    MailboxEnabled  = 0
    ConsoleHiResCfg = 0
    BpNetModeDhcp   = 0
    BpNetHasIp      = 0
    BpNetHasMask    = 0
    BpNetHasGw      = 0
    BpNetHasDns     = 0
    DrvCount       = 0

    Dim nRead As Integer = HouseFS_ReadFile(ROOM_DRAWER, Cast(UByte Ptr, @"BLUEPRNT.TXT"), @FileIoBuf(0), HFS_MAX_FILE_BYTES - 1)
    If nRead < 0 Then Return 0
    FileIoBuf(nRead) = 0
    BlueprintLoaded = 1

    ' Parse line-by-line KEY=VALUE entries
    Dim lineStart As Integer = 0
    For posIdx As Integer = 0 To nRead
        If posIdx = nRead Or FileIoBuf(posIdx) = 10 Then
            Dim lineBuf(0 To 79) As UByte
            Dim lLen As Integer = posIdx - lineStart
            If lLen > 79 Then lLen = 79
            For c As Integer = 0 To lLen - 1
                lineBuf(c) = FileIoBuf(lineStart + c)
            Next
            lineBuf(lLen) = 0
            While lLen > 0 And (lineBuf(lLen - 1) = 13 Or lineBuf(lLen - 1) = 32 Or lineBuf(lLen - 1) = 9)
                lLen -= 1
                lineBuf(lLen) = 0
            Wend

            Dim startIdx As Integer = 0
            While lineBuf(startIdx) = 32 Or lineBuf(startIdx) = 9
                startIdx += 1
            Wend

            Dim p As UByte Ptr = @lineBuf(startIdx)
            If p[0] <> 0 And p[0] <> 35 And p[0] <> 59 Then ' skip empty / # / ;
                If StrStartsWithI(p, @"HOUSE_NAME=") <> 0 Then
                    Dim v As UByte Ptr = p + 11
                    Dim k As Integer = 0
                    While v[k] <> 0 And k < 22
                        HouseName(k) = v[k]
                        k += 1
                    Wend
                    HouseName(k) = 0
                ElseIf StrStartsWithI(p, @"PATIO=") <> 0 Then
                    If StrEqualsI(p + 6, @"ON") <> 0 Then PatioEnabled = 1 Else PatioEnabled = 0
                ElseIf StrStartsWithI(p, @"MAILBOX=") <> 0 Then
                    If StrEqualsI(p + 8, @"ON") <> 0 Then MailboxEnabled = 1 Else MailboxEnabled = 0
                ElseIf StrStartsWithI(p, @"CONSOLE=") <> 0 Then
                    If StrEqualsI(p + 8, @"HIRES") <> 0 Then ConsoleHiResCfg = 1 Else ConsoleHiResCfg = 0
                ElseIf StrStartsWithI(p, @"NET_MODE=") <> 0 Then
                    If StrEqualsI(p + 9, @"DHCP") <> 0 Then BpNetModeDhcp = 1 Else BpNetModeDhcp = 0
                ElseIf StrStartsWithI(p, @"NET_IP=") <> 0 Then
                    If Net_ParseIp(p + 7, BpNetIp) <> 0 Then BpNetHasIp = 1
                ElseIf StrStartsWithI(p, @"NET_MASK=") <> 0 Then
                    If Net_ParseIp(p + 9, BpNetMask) <> 0 Then BpNetHasMask = 1
                ElseIf StrStartsWithI(p, @"NET_GW=") <> 0 Then
                    If Net_ParseIp(p + 7, BpNetGw) <> 0 Then BpNetHasGw = 1
                ElseIf StrStartsWithI(p, @"NET_DNS=") <> 0 Then
                    If Net_ParseIp(p + 8, BpNetDns) <> 0 Then BpNetHasDns = 1
                ElseIf StrStartsWithI(p, @"DRIVER=") <> 0 Then
                    If DrvCount < DRV_MAX_MANIFEST And p[7] <> 0 Then
                        CopyName32Upper(@DrvList(DrvCount).NameBuf(0), p + 7)
                        DrvList(DrvCount).Status     = DRV_ST_NONE
                        DrvList(DrvCount).CodeSize   = 0
                        DrvList(DrvCount).ApiVersion = 0
                        DrvList(DrvCount).LoadBase   = 0
                        DrvList(DrvCount).PageCount  = 0
                        DrvCount += 1
                    End If
                End If
            End If
            lineStart = posIdx + 1
        End If
    Next

    ' Validate allow-listed .DRV modules after parsing (avoids FileIoBuf clobber)
    For d As Integer = 0 To DrvCount - 1
        Blueprint_ValidateDriver(d)
    Next

    Return 1
End Function

' ============================================================================
' Preemptive Priority Round-Robin Scheduler (Ring 0 + Ring 3 .HXP Isolation)
' ============================================================================
Sub Task_PushKey(ByVal taskId As Integer, ByVal keyByte As UByte)
    If taskId <= 0 Or taskId >= MAX_TASKS Then Exit Sub
    Dim nextHead As UByte = (Tasks(taskId).KeyHead + 1) And 15
    If nextHead <> Tasks(taskId).KeyTail Then
        Tasks(taskId).KeyBuf(Tasks(taskId).KeyHead) = keyByte
        Tasks(taskId).KeyHead = nextHead
    End If
End Sub

Function Task_PopKey(ByVal taskId As Integer) As UByte
    If taskId <= 0 Or taskId >= MAX_TASKS Then Return 0
    If Tasks(taskId).KeyHead = Tasks(taskId).KeyTail Then Return 0
    Dim keyByte As UByte = Tasks(taskId).KeyBuf(Tasks(taskId).KeyTail)
    Tasks(taskId).KeyTail = (Tasks(taskId).KeyTail + 1) And 15
    Return keyByte
End Function

Sub Task_PushScancode(ByVal taskId As Integer, ByVal scEvent As UShort)
    If taskId <= 0 Or taskId >= MAX_TASKS Then Exit Sub
    Dim nextHead As UByte = (Tasks(taskId).ScanHead + 1) And 31
    If nextHead <> Tasks(taskId).ScanTail Then
        Tasks(taskId).ScanBuf(Tasks(taskId).ScanHead) = scEvent
        Tasks(taskId).ScanHead = nextHead
    End If
End Sub

Function Task_PopScancode(ByVal taskId As Integer) As UShort
    If taskId <= 0 Or taskId >= MAX_TASKS Then Return 0
    If Tasks(taskId).ScanHead = Tasks(taskId).ScanTail Then Return 0
    Dim ev As UShort = Tasks(taskId).ScanBuf(Tasks(taskId).ScanTail)
    Tasks(taskId).ScanTail = (Tasks(taskId).ScanTail + 1) And 31
    Return ev
End Function

Sub Task_SetArgs(ByVal taskId As Integer, ByVal argStr As UByte Ptr)
    If taskId <= 0 Or taskId >= MAX_TASKS Then Exit Sub
    If argStr = 0 Then
        Tasks(taskId).ArgsBuf(0) = 0
        Exit Sub
    End If
    Dim i As Integer = 0
    While i < (TASK_ARGS_MAX - 1) And argStr[i] <> 0
        Tasks(taskId).ArgsBuf(i) = argStr[i]
        i += 1
    Wend
    Tasks(taskId).ArgsBuf(i) = 0
End Sub

Sub Sched_Init()
    For i As Integer = 0 To MAX_TASKS - 1
        Tasks(i).Id              = i
        Tasks(i).State           = TASK_UNUSED
        Tasks(i).Priority        = PRI_NORMAL
        Tasks(i).SliceLeft       = 0
        Tasks(i).IsUser          = 0
        Tasks(i).SavedEsp        = 0
        Tasks(i).KernelStackTop  = 0
        Tasks(i).StackPhys       = 0
        Tasks(i).VConPhys        = 0
        Tasks(i).VConBuf         = 0
        Tasks(i).PdPhys          = KernelPdPhys
        Tasks(i).RoomPermissions = &hFF
        Tasks(i).CpuTicks        = 0
        Tasks(i).VConRow         = ACTIVE_ROW
        Tasks(i).VConCol         = 0
        Tasks(i).VConAttr        = MAKE_COLOR(COLOR_LGRAY, COLOR_BLACK)
        Tasks(i).KeyHead         = 0
        Tasks(i).KeyTail         = 0
        Tasks(i).ScanHead        = 0
        Tasks(i).ScanTail        = 0
        Tasks(i).NameBuf(0)      = 0
        Tasks(i).ArgsBuf(0)      = 0
    Next

    ConCols                  = VGA_COLS
    ConRows                  = VGA_ROWS
    ConActiveRow             = ACTIVE_ROW
    Tasks(0).Id              = 0
    Tasks(0).State           = TASK_RUNNING
    Tasks(0).Priority        = PRI_LOW
    Tasks(0).SliceLeft       = PRI_LOW * 2
    Tasks(0).IsUser          = 0
    Tasks(0).KernelStackTop  = get_boot_kstack_top()
    Tasks(0).StackPhys       = 0
    Tasks(0).VConPhys        = 0
    Tasks(0).VConBuf         = @VConMem(0, 0)
    Tasks(0).PdPhys          = KernelPdPhys
    Tasks(0).RoomPermissions = &hFF
    Tasks(0).VConAttr        = MAKE_COLOR(COLOR_LGRAY, COLOR_BLACK)
    CopyName(@Tasks(0).NameBuf(0), @"MainShell")

    CurrentTask  = 0
    FocusedTask  = 0
    SchedEnabled = 0

    VCon_Clear(0)
End Sub

Sub Sched_ReapDeadTasks()
    Cpu_DisableInterrupts()
    For i As Integer = 1 To MAX_TASKS - 1
        If Tasks(i).State = TASK_DEAD And i <> CurrentTask Then
            Gfx_ReleaseTask(i)
            Tcp_ReleaseOwner(i)
            HouseFS_ReleaseOwner(i)
            If Tasks(i).IsUser <> 0 And Tasks(i).PdPhys <> 0 And Tasks(i).PdPhys <> KernelPdPhys Then
                Vmm_DestroyUserPd(Tasks(i).PdPhys)
            End If
            If Tasks(i).StackPhys <> 0 Then
                Pmm_FreeFrame(Tasks(i).StackPhys)
            End If
            If Tasks(i).VConPhys <> 0 Then
                Pmm_FreeFrame(Tasks(i).VConPhys)
            End If

            Tasks(i).State          = TASK_UNUSED
            Tasks(i).IsUser         = 0
            Tasks(i).SavedEsp       = 0
            Tasks(i).KernelStackTop = 0
            Tasks(i).StackPhys      = 0
            Tasks(i).VConPhys       = 0
            Tasks(i).VConBuf        = 0
            Tasks(i).PdPhys         = KernelPdPhys
            Tasks(i).CpuTicks       = 0
            Tasks(i).NameBuf(0)     = 0
            Tasks(i).ArgsBuf(0)     = 0
            TaskMgrDirty            = 1
        End If
    Next
    Cpu_EnableInterrupts()
End Sub

Function Task_Spawn(ByVal taskName As ZString Ptr, ByVal entryAddr As UInteger, ByVal priority As UByte) As Integer
    Sched_ReapDeadTasks()
    Cpu_DisableInterrupts()

    Dim slot As Integer = -1
    For i As Integer = 1 To MAX_TASKS - 1
        If Tasks(i).State = TASK_UNUSED Then
            slot = i
            Exit For
        End If
    Next

    If slot < 0 Then
        Cpu_EnableInterrupts()
        Return -1
    End If

    Dim stackPhys As UInteger = Pmm_AllocLowFrame()
    If stackPhys = 0 Then
        Cpu_EnableInterrupts()
        Return -1
    End If

    Dim kstackTop As UInteger = KERNEL_VIRT_BASE + stackPhys + PAGE_SIZE
    Dim sp As UInteger Ptr = Cast(UInteger Ptr, kstackTop)

    sp -= 1 : *sp = &h00000202
    sp -= 1 : *sp = &h08
    sp -= 1 : *sp = entryAddr
    sp -= 1 : *sp = 0
    sp -= 1 : *sp = 32
    sp -= 1 : *sp = 0
    sp -= 1 : *sp = 0
    sp -= 1 : *sp = 0
    sp -= 1 : *sp = 0
    sp -= 1 : *sp = 0
    sp -= 1 : *sp = 0
    sp -= 1 : *sp = 0
    sp -= 1 : *sp = 0
    sp -= 1 : *sp = &h10
    sp -= 1 : *sp = &h10
    sp -= 1 : *sp = &h10
    sp -= 1 : *sp = &h10

    If priority < PRI_LOW Then priority = PRI_LOW
    If priority > PRI_HIGH Then priority = PRI_HIGH

    Tasks(slot).Id              = slot
    Tasks(slot).State           = TASK_READY
    Tasks(slot).Priority        = priority
    Tasks(slot).SliceLeft       = priority * 2
    Tasks(slot).IsUser          = 0
    Tasks(slot).SavedEsp        = Cast(UInteger, sp)
    Tasks(slot).KernelStackTop  = kstackTop
    Tasks(slot).StackPhys       = stackPhys
    Tasks(slot).VConPhys        = 0
    Tasks(slot).VConBuf         = @VConMem(slot, 0)
    Tasks(slot).PdPhys          = KernelPdPhys
    Tasks(slot).RoomPermissions = &hFF
    Tasks(slot).CpuTicks        = 0
    Tasks(slot).KeyHead         = 0
    Tasks(slot).KeyTail         = 0
    Tasks(slot).ScanHead        = 0
    Tasks(slot).ScanTail        = 0
    Tasks(slot).VConAttr        = MAKE_COLOR(COLOR_LGREEN, COLOR_BLACK)
    CopyName(@Tasks(slot).NameBuf(0), taskName)
    Tasks(slot).ArgsBuf(0) = 0

    VCon_Clear(slot)
    TaskMgrDirty = 1

    Cpu_EnableInterrupts()
    Return slot
End Function

' Load & Spawn a Ring 3 .HXP Program into an Isolated Page Directory at 0x00400000
Function Task_SpawnHxpArgs(ByVal roomId As Integer, ByVal fileName As UByte Ptr, ByVal argStr As UByte Ptr, ByVal customName As ZString Ptr, ByRef errCode As Integer) As Integer
    errCode = 0
    Sched_ReapDeadTasks()

    ' 1. Enforce Room Execution / Quarantine Policy (home.md Section 5)
    Dim pol As UByte = Room_GetPolicy(roomId)
    If (pol And RPOL_QUARANTINE) <> 0 Then
        errCode = 1 ' Quarantine blocked
        Return -1
    End If
    If (pol And RPOL_NO_EXEC) <> 0 Then
        errCode = 2 ' No-Exec Room
        Return -1
    End If

    ' 2. Open .HXP binary stream (no 16 KB cap) and read 32-byte header
    Dim hxpFd As Integer = HouseFS_StreamOpen(roomId, fileName, HFS_MODE_READ, 0, 0)
    If hxpFd < 0 Then
        errCode = 3 ' File not found
        Return -1
    End If
    Dim fileBytes As UInteger = HfsHandles(hxpFd).FileSize
    Dim hdrVal As HxpHeader
    If fileBytes < 32 Or HouseFS_StreamRead(hxpFd, Cast(UByte Ptr, @hdrVal), 32) <> 32 Then
        HouseFS_StreamClose(hxpFd)
        errCode = 3 ' Truncated header
        Return -1
    End If

    ' 3. Validate 32-byte .HXP Header ("HOME")
    Dim hdr As HxpHeader Ptr = @hdrVal
    If hdr->Magic(0) <> 72 Or hdr->Magic(1) <> 79 Or hdr->Magic(2) <> 77 Or hdr->Magic(3) <> 69 Then
        HouseFS_StreamClose(hxpFd)
        errCode = 4 ' Invalid .HXP magic
        Return -1
    End If
    If hdr->Version <> 1 Then
        HouseFS_StreamClose(hxpFd)
        errCode = 5 ' Unsupported .HXP version
        Return -1
    End If

    Dim payloadBytes As UInteger = hdr->CodeSize + hdr->DataSize
    If (32 + payloadBytes) > fileBytes Or payloadBytes = 0 Then
        HouseFS_StreamClose(hxpFd)
        errCode = 6 ' Corrupt section sizes
        Return -1
    End If
    If hdr->EntryOffset >= hdr->CodeSize Then
        HouseFS_StreamClose(hxpFd)
        errCode = 6
        Return -1
    End If

    Cpu_DisableInterrupts()

    Dim slot As Integer = -1
    For i As Integer = 1 To MAX_TASKS - 1
        If Tasks(i).State = TASK_UNUSED Then
            slot = i
            Exit For
        End If
    Next
    If slot < 0 Then
        HouseFS_StreamClose(hxpFd)
        Cpu_EnableInterrupts()
        errCode = 7 ' Max tasks reached
        Return -1
    End If

    ' 4. Allocate Kernel Stack, Isolated User Page Directory & 32 KB User Stack
    Dim stackPhys As UInteger = Pmm_AllocLowFrame()
    Dim userPd    As UInteger = Vmm_CreateUserPd()

    If stackPhys = 0 Or userPd = 0 Then
        If stackPhys <> 0 Then Pmm_FreeFrame(stackPhys)
        If userPd    <> 0 Then Vmm_DestroyUserPd(userPd)
        HouseFS_StreamClose(hxpFd)
        Cpu_EnableInterrupts()
        errCode = 8 ' Out of RAM
        Return -1
    End If

    Dim pdVirt As UInteger Ptr = Cast(UInteger Ptr, KERNEL_VIRT_BASE + userPd)

    ' Map 32 KB (8 x 4 KB) Ring 3 User Stack at 0x00800000..0x00807FFF
    For spg As UInteger = 0 To USER_STACK_PAGES - 1
        Dim uStkPhys As UInteger = Pmm_AllocFrame()
        If uStkPhys = 0 Or Vmm_MapPage(pdVirt, USER_STACK_BASE + (spg * PAGE_SIZE), uStkPhys, PAGE_WRITABLE Or PAGE_USER) = 0 Then
            If uStkPhys <> 0 Then Pmm_FreeFrame(uStkPhys)
            Pmm_FreeFrame(stackPhys)
            Vmm_DestroyUserPd(userPd)
            HouseFS_StreamClose(hxpFd)
            Cpu_EnableInterrupts()
            errCode = 8
            Return -1
        End If
    Next

    ' Map & Stream Code + Data + zeroed BSS directly into 4 KB user pages
    Dim totalImgBytes As UInteger = payloadBytes + hdr->BssSize
    Dim pageCount As UInteger = (totalImgBytes + PAGE_SIZE - 1) \ PAGE_SIZE
    If pageCount = 0 Then pageCount = 1

    For pg As UInteger = 0 To pageCount - 1
        Dim framePhys As UInteger = Pmm_AllocFrame()
        If framePhys = 0 Then
            Pmm_FreeFrame(stackPhys)
            Vmm_DestroyUserPd(userPd)
            HouseFS_StreamClose(hxpFd)
            Cpu_EnableInterrupts()
            errCode = 8
            Return -1
        End If

        If Vmm_MapPage(pdVirt, USER_LOAD_BASE + (pg * PAGE_SIZE), framePhys, PAGE_WRITABLE Or PAGE_USER) = 0 Then
            Pmm_FreeFrame(framePhys)
            Pmm_FreeFrame(stackPhys)
            Vmm_DestroyUserPd(userPd)
            HouseFS_StreamClose(hxpFd)
            Cpu_EnableInterrupts()
            errCode = 8
            Return -1
        End If

        Dim srcOff As UInteger = pg * PAGE_SIZE
        If srcOff < payloadBytes Then
            Dim chunk As UInteger = payloadBytes - srcOff
            If chunk > PAGE_SIZE Then chunk = PAGE_SIZE
            If HouseFS_StreamRead(hxpFd, @FileIoBuf(0), chunk) <> CInt(chunk) Then
                Pmm_FreeFrame(stackPhys)
                Vmm_DestroyUserPd(userPd)
                HouseFS_StreamClose(hxpFd)
                Cpu_EnableInterrupts()
                errCode = 3
                Return -1
            End If
            Pmm_CopyToPhysFrame(framePhys, @FileIoBuf(0), chunk)
        End If
    Next
    HouseFS_StreamClose(hxpFd)

    ' 5. Build Ring 3 iret frame at top of task's 4 KB kernel stack
    Dim kstackTop As UInteger = KERNEL_VIRT_BASE + stackPhys + PAGE_SIZE
    Dim sp As UInteger Ptr = Cast(UInteger Ptr, kstackTop)

    sp -= 1 : *sp = &h23                                ' User SS (0x20 | 3)
    sp -= 1 : *sp = USER_STACK_TOP                      ' User ESP (0x00800FF0)
    sp -= 1 : *sp = &h00000202                          ' EFLAGS (IF=1, IOPL=0)
    sp -= 1 : *sp = &h1B                                ' User CS (0x18 | 3)
    sp -= 1 : *sp = USER_LOAD_BASE + hdr->EntryOffset   ' User EIP (0x00400000+)
    sp -= 1 : *sp = 0                                   ' err_code
    sp -= 1 : *sp = 32                                  ' int_no
    sp -= 1 : *sp = 0                                   ' eax
    sp -= 1 : *sp = 0                                   ' ecx
    sp -= 1 : *sp = 0                                   ' edx
    sp -= 1 : *sp = 0                                   ' ebx
    sp -= 1 : *sp = 0                                   ' esp_dummy
    sp -= 1 : *sp = 0                                   ' ebp
    sp -= 1 : *sp = 0                                   ' esi
    sp -= 1 : *sp = 0                                   ' edi
    sp -= 1 : *sp = &h23                                ' ds (Ring 3)
    sp -= 1 : *sp = &h23                                ' es (Ring 3)
    sp -= 1 : *sp = &h23                                ' fs (Ring 3)
    sp -= 1 : *sp = &h23                                ' gs (Ring 3)

    Dim pri As UByte = CUByte(hdr->Priority)
    If pri < PRI_LOW Then pri = PRI_LOW
    If pri > PRI_HIGH Then pri = PRI_HIGH

    Tasks(slot).Id              = slot
    Tasks(slot).Priority        = pri
    Tasks(slot).SliceLeft       = pri * 2
    Tasks(slot).IsUser          = 1
    Tasks(slot).SavedEsp        = Cast(UInteger, sp)
    Tasks(slot).KernelStackTop  = kstackTop
    Tasks(slot).StackPhys       = stackPhys
    Tasks(slot).VConPhys        = 0
    Tasks(slot).VConBuf         = @VConMem(slot, 0)
    Tasks(slot).PdPhys          = userPd
    Tasks(slot).RoomPermissions = hdr->RoomPermissions
    Tasks(slot).CpuTicks        = 0
    Tasks(slot).KeyHead         = 0
    Tasks(slot).KeyTail         = 0
    Tasks(slot).ScanHead        = 0
    Tasks(slot).ScanTail        = 0
    Tasks(slot).VConAttr        = MAKE_COLOR(COLOR_YELLOW, COLOR_BLACK)
    If customName <> 0 Then
        CopyName(@Tasks(slot).NameBuf(0), customName)
    Else
        CopyName(@Tasks(slot).NameBuf(0), Cast(ZString Ptr, fileName))
    End If
    Task_SetArgs(slot, argStr)

    VCon_Clear(slot)
    Tasks(slot).State           = TASK_READY
    TaskMgrDirty = 1

    Cpu_EnableInterrupts()
    Return slot
End Function

Function Task_SpawnHxp(ByVal roomId As Integer, ByVal fileName As UByte Ptr, ByRef errCode As Integer) As Integer
    Return Task_SpawnHxpArgs(roomId, fileName, 0, 0, errCode)
End Function

Function Task_Kill(ByVal taskId As Integer) As Integer
    If taskId <= 0 Or taskId >= MAX_TASKS Then Return 0

    Cpu_DisableInterrupts()
    If Tasks(taskId).State = TASK_UNUSED Or Tasks(taskId).State = TASK_DEAD Then
        Cpu_EnableInterrupts()
        Return 0
    End If

    If taskId = CurrentTask Then
        Gfx_ReleaseTask(taskId)
        Tasks(taskId).State = TASK_DEAD
        If FocusedTask = taskId Then
            FocusedTask = 0
            If TaskMgrOpen = 0 Then Vga_BlitTask(0)
        End If
        TaskMgrDirty = 1
        Cpu_EnableInterrupts()
        Return 1
    End If

    Gfx_ReleaseTask(taskId)
    HouseFS_ReleaseOwner(taskId)
    Tcp_ReleaseOwner(taskId)
    If Tasks(taskId).IsUser <> 0 And Tasks(taskId).PdPhys <> 0 And Tasks(taskId).PdPhys <> KernelPdPhys Then
        Vmm_DestroyUserPd(Tasks(taskId).PdPhys)
    End If
    If Tasks(taskId).StackPhys <> 0 Then
        Pmm_FreeFrame(Tasks(taskId).StackPhys)
        Tasks(taskId).StackPhys = 0
    End If
    If Tasks(taskId).VConPhys <> 0 Then
        Pmm_FreeFrame(Tasks(taskId).VConPhys)
        Tasks(taskId).VConPhys = 0
        Tasks(taskId).VConBuf  = 0
    End If

    Tasks(taskId).State          = TASK_UNUSED
    Tasks(taskId).IsUser         = 0
    Tasks(taskId).SavedEsp       = 0
    Tasks(taskId).KernelStackTop = 0
    Tasks(taskId).PdPhys         = KernelPdPhys
    Tasks(taskId).CpuTicks       = 0
    Tasks(taskId).NameBuf(0)     = 0
    Tasks(taskId).ArgsBuf(0)     = 0

    If FocusedTask = taskId Then
        FocusedTask = 0
        If TaskMgrOpen = 0 Then Vga_BlitTask(0)
    End If

    TaskMgrDirty = 1
    Cpu_EnableInterrupts()
    Return 1
End Function

Function Sched_HasOtherRunnable() As Integer
    For i As Integer = 1 To MAX_TASKS - 1
        If Tasks(i).State = TASK_READY Then Return 1
    Next
    Return 0
End Function

Sub Sched_Yield()
    Asm
        push eax
        mov eax, 6
        int &h80
        pop eax
    End Asm
End Sub

Function Sched_SwitchNext(ByVal currentEsp As UInteger, ByVal forceSwitch As Integer) As UInteger
    If SchedEnabled = 0 Then Return currentEsp

    If forceSwitch = 0 Then
        Tasks(CurrentTask).CpuTicks += 1
        If Tasks(CurrentTask).SliceLeft > 0 Then
            Tasks(CurrentTask).SliceLeft -= 1
        End If
        If Tasks(CurrentTask).SliceLeft > 0 And Tasks(CurrentTask).State = TASK_RUNNING Then
            Return currentEsp
        End If
    End If

    Tasks(CurrentTask).SavedEsp = currentEsp
    If Tasks(CurrentTask).State = TASK_RUNNING Then
        Tasks(CurrentTask).State = TASK_READY
    End If

    Dim nextTask As Integer = 0
    For stepIdx As Integer = 1 To MAX_TASKS
        Dim cand As Integer = (CurrentTask + stepIdx) Mod MAX_TASKS
        If Tasks(cand).State = TASK_READY Then
            nextTask = cand
            Exit For
        End If
    Next

    CurrentTask = nextTask
    Tasks(CurrentTask).State = TASK_RUNNING
    Tasks(CurrentTask).SliceLeft = Tasks(CurrentTask).Priority * 2
    If CurrentTask = 0 And Sched_HasOtherRunnable() <> 0 Then Tasks(0).SliceLeft = 1

    ' Update TSS ESP0 for Ring 3 -> Ring 0 interrupt transitions & switch Page Directory
    tss_set_esp0(Tasks(CurrentTask).KernelStackTop)
    If get_cr3() <> Tasks(CurrentTask).PdPhys Then
        load_cr3(Tasks(CurrentTask).PdPhys)
    End If

    Return Tasks(CurrentTask).SavedEsp
End Function

' ============================================================================
' Built-In Demo Background Tasks (Ring 0)
' ============================================================================
Sub Task_ClockEntry()
    Dim myId As Integer = CurrentTask
    Tasks(myId).VConAttr = MAKE_COLOR(COLOR_LCYAN, COLOR_BLACK)
    VCon_Clear(myId)
    VCon_PrintLine(myId, @"=== Home Background Task: Live Clock (HOST, NORMAL) ===")
    VCon_PrintLine(myId, @"Press Alt+H to return to Main> or Alt+T for Task Manager.")

    Dim lastSec As UInteger = 999999
    Do
        Dim curSec As UInteger = SystemTicks \ PIT_TARGET_HZ
        If curSec <> lastSec Then
            lastSec = curSec
            VCon_Print(myId, @"[CLOCK] System Uptime: ")
            VCon_PrintUInt(myId, curSec)
            VCon_Print(myId, @" s  (")
            VCon_PrintUInt(myId, SystemTicks)
            VCon_PrintLine(myId, @" ticks)")
        End If
        Cpu_Halt()
    Loop
End Sub

Sub Task_CounterEntry()
    Dim myId As Integer = CurrentTask
    Tasks(myId).VConAttr = MAKE_COLOR(COLOR_LGREEN, COLOR_BLACK)
    VCon_Clear(myId)
    VCon_PrintLine(myId, @"=== Home Background Task: Prime Counter (HOST, LOW) ===")
    VCon_PrintLine(myId, @"Press Alt+H to return to Main> or Alt+T for Task Manager.")

    Dim candidate As UInteger = 2
    Dim foundCount As UInteger = 0
    Dim lastReport As UInteger = 0

    Do
        Dim isPrime As Integer = 1
        Dim d As UInteger = 2
        While (d * d) <= candidate
            If (candidate Mod d) = 0 Then
                isPrime = 0
                Exit While
            End If
            d += 1
        Wend

        If isPrime <> 0 Then
            foundCount += 1
            If (SystemTicks - lastReport) >= 50 Then
                lastReport = SystemTicks
                VCon_Print(myId, @"[PRIME #")
                VCon_PrintUInt(myId, foundCount)
                VCon_Print(myId, @"] Latest prime = ")
                VCon_PrintUInt(myId, candidate)
                VCon_NewLine(myId)
            End If
        End If
        candidate += 1
    Loop
End Sub

' ============================================================================
' Live ASCII Task Manager (Alt+T)
' ============================================================================
Sub TaskMgr_Render()
    Dim bgAttr   As UByte = MAKE_COLOR(COLOR_LGRAY, COLOR_BLACK)
    Dim hdrAttr  As UByte = MAKE_COLOR(COLOR_BLACK, COLOR_LCYAN)
    Dim ftrAttr  As UByte = MAKE_COLOR(COLOR_BLACK, COLOR_LGRAY)
    Dim colAttr  As UByte = MAKE_COLOR(COLOR_YELLOW, COLOR_BLACK)
    Dim selAttr  As UByte = MAKE_COLOR(COLOR_WHITE, COLOR_BLUE)
    Dim dimAttr  As UByte = MAKE_COLOR(COLOR_DGRAY, COLOR_BLACK)

    For r As Integer = 0 To VGA_ROWS - 1
        Vga_FillRow(r, 32, bgAttr)
    Next

    Vga_FillRow(0, 32, hdrAttr)
    Vga_WriteAt(0, 2, @"HOME - ASCII TASK MANAGER (Alt+T)", hdrAttr)
    Vga_WriteAt(0, 56, @"UPTIME: ", hdrAttr)
    Vga_WriteUIntAt(0, 64, SystemTicks \ PIT_TARGET_HZ, hdrAttr)
    Vga_WriteAt(0, 71, @"s", hdrAttr)

    Dim totalMb As UInteger = (PmmTotalFrames + 255) \ 256
    Dim usedKb  As UInteger = PmmUsedFrames * 4
    Dim freeKb  As UInteger = PmmFreeFrames * 4
    Vga_WriteAt(2, 2, @"RAM (", bgAttr)
    Vga_WriteUIntAt(2, 7, totalMb, MAKE_COLOR(COLOR_WHITE, COLOR_BLACK))
    Vga_WriteAt(2, 12, @"MB): Used=", bgAttr)
    Vga_WriteUIntAt(2, 22, usedKb, MAKE_COLOR(COLOR_LCYAN, COLOR_BLACK))
    Vga_WriteAt(2, 30, @"KB | Free=", bgAttr)
    Vga_WriteUIntAt(2, 40, freeKb, MAKE_COLOR(COLOR_LGREEN, COLOR_BLACK))
    Vga_WriteAt(2, 50, @"KB | HouseFS: 4 Floors", bgAttr)

    Vga_FillRow(3, 45, dimAttr)

    Vga_WriteAt(4, 2,  @"ID", colAttr)
    Vga_WriteAt(4, 6,  @"TASK NAME", colAttr)
    Vga_WriteAt(4, 21, @"TYPE", colAttr)
    Vga_WriteAt(4, 27, @"STATE", colAttr)
    Vga_WriteAt(4, 34, @"PRI", colAttr)
    Vga_WriteAt(4, 40, @"TICKS", colAttr)
    Vga_WriteAt(4, 50, @"CR3 PHYS", colAttr)
    Vga_WriteAt(4, 64, @"FOCUS", colAttr)

    Vga_FillRow(5, 45, dimAttr)

    For i As Integer = 0 To MAX_TASKS - 1
        Dim row As Integer = 6 + i
        Dim rowAttr As UByte = bgAttr
        If i = TaskMgrSelected Then
            Vga_FillRow(row, 32, selAttr)
            rowAttr = selAttr
        ElseIf Tasks(i).State = TASK_UNUSED Then
            rowAttr = dimAttr
        End If

        Vga_WriteUIntAt(row, 2, CUInt(i), rowAttr)

        If Tasks(i).State = TASK_UNUSED Then
            Vga_WriteAt(row, 6, @"<empty slot>", rowAttr)
        Else
            Vga_WriteAt(row, 6, Cast(ZString Ptr, @Tasks(i).NameBuf(0)), rowAttr)

            If Tasks(i).IsUser <> 0 Then
                Vga_WriteAt(row, 21, @"APP", rowAttr)
            Else
                Vga_WriteAt(row, 21, @"HOST", rowAttr)
            End If

            If Tasks(i).State = TASK_RUNNING Then
                Vga_WriteAt(row, 27, @"RUN", rowAttr)
            ElseIf Tasks(i).State = TASK_READY Then
                Vga_WriteAt(row, 27, @"READY", rowAttr)
            Else
                Vga_WriteAt(row, 27, @"DEAD", rowAttr)
            End If

            If Tasks(i).Priority = PRI_HIGH Then
                Vga_WriteAt(row, 34, @"HIGH", rowAttr)
            ElseIf Tasks(i).Priority = PRI_NORMAL Then
                Vga_WriteAt(row, 34, @"NORM", rowAttr)
            Else
                Vga_WriteAt(row, 34, @"LOW", rowAttr)
            End If

            Vga_WriteUIntAt(row, 40, Tasks(i).CpuTicks, rowAttr)
            Vga_WriteHexAt(row, 50, Tasks(i).PdPhys, rowAttr)

            If i = FocusedTask Then
                Vga_WriteAt(row, 64, @"[ACTIVE]", rowAttr)
            End If
        End If
    Next

    Vga_FillRow(15, 45, dimAttr)
    Vga_WriteAt(17, 2, @"Tip: Try 'run UTILITY:HELLO.HXP' or 'run SHELF:UPTIME.HXP' from Main>!", bgAttr)

    Vga_FillRow(24, 32, ftrAttr)
    Vga_WriteAt(24, 1, @"[Up/Dn/0-7] Sel  [Enter] Focus  [K] Kill  [Esc/Alt+T] Close  [Alt+H] Main", ftrAttr)
    If HiResActive <> 0 Then
        HiRes_Blit80x25Centered(@TaskMgrBuf(0))
    Else
        Dim vga As UShort Ptr = Cast(UShort Ptr, VGA_MEMORY)
        For k As Integer = 0 To (VGA_COLS * VGA_ROWS) - 1
            vga[k] = TaskMgrBuf(k)
        Next
        Vga_SetCursor(24, 79)
    End If

    TaskMgrDirty = 0
    TaskMgrLastRefresh = SystemTicks
End Sub

Sub TaskMgr_HandleKey(ByVal keyByte As UByte)
    If keyByte = 27 Or keyByte = KEY_HOTKEY_TASKMGR Then
        TaskMgrOpen = 0
        If Gfx_TaskHasMode(FocusedTask) <> 0 Then
            Gfx_ResumeForTask()
        Else
            Vga_BlitTask(FocusedTask)
        End If
        Exit Sub
    End If

    If keyByte = KEY_HOTKEY_HOME Then
        Console_SwitchFocus(0)
        Exit Sub
    End If

    If keyByte = KEY_ARROW_UP Or keyByte = 119 Or keyByte = 87 Then
        TaskMgrSelected = (TaskMgrSelected + MAX_TASKS - 1) Mod MAX_TASKS
        TaskMgrDirty = 1
    ElseIf keyByte = KEY_ARROW_DOWN Or keyByte = 115 Or keyByte = 83 Then
        TaskMgrSelected = (TaskMgrSelected + 1) Mod MAX_TASKS
        TaskMgrDirty = 1
    ElseIf keyByte >= 48 And keyByte <= 55 Then
        TaskMgrSelected = CInt(keyByte - 48)
        TaskMgrDirty = 1
    ElseIf keyByte = 10 Then
        If Tasks(TaskMgrSelected).State <> TASK_UNUSED And Tasks(TaskMgrSelected).State <> TASK_DEAD Then
            Console_SwitchFocus(TaskMgrSelected)
        End If
    ElseIf keyByte = 107 Or keyByte = 75 Then
        If TaskMgrSelected > 0 Then
            Task_Kill(TaskMgrSelected)
            TaskMgrDirty = 1
        End If
    End If
End Sub

' ============================================================================
' IDT, 8259A PIC Remapping, and 8253/8254 PIT Timer
' ============================================================================
Sub Idt_SetGate(ByVal vec As UByte, ByVal handlerAddr As UInteger, ByVal sel As UShort, ByVal flags As UByte)
    IdtTable(vec).BaseLow  = CUShort(handlerAddr And &hFFFF)
    IdtTable(vec).Selector = sel
    IdtTable(vec).Zero     = 0
    IdtTable(vec).Flags    = flags
    IdtTable(vec).BaseHigh = CUShort((handlerAddr Shr 16) And &hFFFF)
End Sub

Sub Pic_Remap()
    OutB(PIC1_CMD, &h11) : IoWait()
    OutB(PIC2_CMD, &h11) : IoWait()

    OutB(PIC1_DATA, &h20) : IoWait()
    OutB(PIC2_DATA, &h28) : IoWait()

    OutB(PIC1_DATA, &h04) : IoWait()
    OutB(PIC2_DATA, &h02) : IoWait()

    OutB(PIC1_DATA, &h01) : IoWait()
    OutB(PIC2_DATA, &h01) : IoWait()

    OutB(PIC1_DATA, &hE8)   ' Unmask IRQ0 (PIT), IRQ1 (KBD), IRQ2 (cascade), IRQ4 (COM1)
    OutB(PIC2_DATA, &hEF)   ' Unmask IRQ12 (PS/2 Mouse)
End Sub

Sub Pit_Init(ByVal hz As UInteger)
    Dim divisor As UShort = CUShort(PIT_BASE_HZ \ hz)
    OutB(PIT_CMD, &h36)
    OutB(PIT_CH0_DATA, CUByte(divisor And &hFF))
    OutB(PIT_CH0_DATA, CUByte((divisor Shr 8) And &hFF))
End Sub

Sub Idt_Init()
    For i As Integer = 0 To 255
        IdtTable(i).BaseLow  = 0
        IdtTable(i).Selector = 0
        IdtTable(i).Zero     = 0
        IdtTable(i).Flags    = 0
        IdtTable(i).BaseHigh = 0
    Next

    For vec As Integer = 0 To 47
        Idt_SetGate(CUByte(vec), get_stub_addr(CUInt(vec)), &h08, &h8E)
    Next

    ' Install INT 0x80 Syscall Gate (DPL=3: 0xEE so Ring 3 .HXP tasks can invoke it)
    Idt_SetGate(128, get_syscall_stub_addr(), &h08, &hEE)

    IdtDescriptor.Limit = CUShort((256 * SizeOf(IdtEntry)) - 1)
    IdtDescriptor.Base  = Cast(UInteger, @IdtTable(0))
    idt_load(Cast(UInteger, @IdtDescriptor))
End Sub

' ============================================================================
' PS/2 Keyboard Ring Buffer & IRQ1 Handler
' ============================================================================
Sub Kbd_Enqueue(ByVal code As UByte)
    Dim nextHead As UByte = (KbdHead + 1) Mod KBD_QUEUE_SIZE
    If nextHead <> KbdTail Then
        KbdQueue(KbdHead) = code
        KbdHead = nextHead
    End If
End Sub

Function Kbd_Dequeue() As UByte
    If KbdHead = KbdTail Then Return 0
    Dim code As UByte = KbdQueue(KbdTail)
    KbdTail = (KbdTail + 1) Mod KBD_QUEUE_SIZE
    Return code
End Function

Sub Kbd_OnIrq()
    Dim sc As UByte = InB(KBD_DATA_PORT)

    If sc = &hE0 Then
        KbdExtended = 1
        Exit Sub
    End If

    Dim isRelease As UByte = (sc And &h80)
    Dim code As UByte = (sc And &h7F)
    Dim wasExt As UByte = KbdExtended

    ' Forward raw Set-1 make/break scancodes to focused Ring 3 task (skip kernel hotkeys)
    If FocusedTask > 0 And TaskMgrOpen = 0 Then
        Dim isKernelHotkey As Integer = 0
        If wasExt = 0 And isRelease = 0 And KbdAlt <> 0 Then
            If code = &h0F Or code = &h01 Or code = &h31 Or code = &h23 Or code = &h14 Then
                isKernelHotkey = 1
            End If
        End If
        If isKernelHotkey = 0 Then
            Dim rawEv As UShort = CUShort(code) Or CUShort(isRelease)
            If wasExt <> 0 Then rawEv = rawEv Or &h0100
            Task_PushScancode(FocusedTask, rawEv)
        End If
    End If

    If KbdExtended <> 0 Then
        KbdExtended = 0
        If code = &h38 Then
            If isRelease <> 0 Then KbdAlt = 0 Else KbdAlt = 1
        ElseIf code = &h1D Then
            If isRelease <> 0 Then KbdCtrl = 0 Else KbdCtrl = 1
        ElseIf isRelease = 0 Then
            If code = &h48 Then Kbd_Enqueue(KEY_ARROW_UP)
            If code = &h50 Then Kbd_Enqueue(KEY_ARROW_DOWN)
            If code = &h4B Then Kbd_Enqueue(KEY_ARROW_LEFT)
            If code = &h4D Then Kbd_Enqueue(KEY_ARROW_RIGHT)
            If code = &h47 Then Kbd_Enqueue(KEY_HOME)
            If code = &h4F Then Kbd_Enqueue(KEY_END)
            If code = &h53 Then Kbd_Enqueue(KEY_DELETE)
            If code = &h49 Then Kbd_Enqueue(KEY_PGUP)
            If code = &h51 Then Kbd_Enqueue(KEY_PGDN)
            If code = &h35 Then Kbd_Enqueue(47)  ' Numpad /
            If code = &h1C Then Kbd_Enqueue(10)  ' Numpad Enter
        End If
        Exit Sub
    End If

    If code = &h2A Or code = &h36 Then
        If isRelease <> 0 Then KbdShift = 0 Else KbdShift = 1
        Exit Sub
    End If

    If code = &h38 Then
        If isRelease <> 0 Then KbdAlt = 0 Else KbdAlt = 1
        Exit Sub
    End If

    If code = &h1D Then
        If isRelease <> 0 Then KbdCtrl = 0 Else KbdCtrl = 1
        Exit Sub
    End If

    If isRelease <> 0 Then Exit Sub

    If code = &h3A Then
        KbdCapsLock = KbdCapsLock Xor 1
        Exit Sub
    End If

    If code = &h45 Then
        KbdNumLock = KbdNumLock Xor 1
        Exit Sub
    End If

    If KbdAlt <> 0 Then
        If code = &h0F Or code = &h01 Or code = &h31 Then
            Kbd_Enqueue(KEY_HOTKEY_CYCLE)
            Exit Sub
        End If
        If code = &h23 Then
            Kbd_Enqueue(KEY_HOTKEY_HOME)
            Exit Sub
        End If
        If code = &h14 Then
            Kbd_Enqueue(KEY_HOTKEY_TASKMGR)
            Exit Sub
        End If
    End If

    If KbdCtrl <> 0 Then
        If code = &h23 Then
            Kbd_Enqueue(8)  ' Ctrl+H -> Backspace (curses/SSH)
            Exit Sub
        ElseIf code = &h2E Then
            Kbd_Enqueue(3)  ' Ctrl+C -> Break / Cancel
            Exit Sub
        ElseIf code = &h25 Then
            Kbd_Enqueue(11) ' Ctrl+K -> Editor Delete Line
            Exit Sub
        ElseIf code = &h10 Then
            Kbd_Enqueue(17) ' Ctrl+Q -> Editor Quit
            Exit Sub
        ElseIf code = &h1F Then
            Kbd_Enqueue(19) ' Ctrl+S -> Editor Save
            Exit Sub
        End If
        Exit Sub
    End If

    If code <= 57 Then
        Dim baseChar As UByte = KeyMapLower(code)
        If baseChar = 0 Then Exit Sub

        If baseChar >= 97 And baseChar <= 122 Then
            If (KbdShift Xor KbdCapsLock) <> 0 Then
                Kbd_Enqueue(baseChar - 32)
            Else
                Kbd_Enqueue(baseChar)
            End If
        Else
            If KbdShift <> 0 Then
                Kbd_Enqueue(KeyMapUpper(code))
            Else
                Kbd_Enqueue(baseChar)
            End If
        End If
        Exit Sub
    End If

    ' Numpad cluster (0x47..0x53)
    If code = &h4A Then
        Kbd_Enqueue(45) ' Numpad -
    ElseIf code = &h4E Then
        Kbd_Enqueue(43) ' Numpad +
    ElseIf code >= &h47 And code <= &h53 Then
        If KbdNumLock <> 0 And KbdShift = 0 Then
            If code = &h47 Then Kbd_Enqueue(55)      ' 7
            If code = &h48 Then Kbd_Enqueue(56)      ' 8
            If code = &h49 Then Kbd_Enqueue(57)      ' 9
            If code = &h4B Then Kbd_Enqueue(52)      ' 4
            If code = &h4C Then Kbd_Enqueue(53)      ' 5
            If code = &h4D Then Kbd_Enqueue(54)      ' 6
            If code = &h4F Then Kbd_Enqueue(49)      ' 1
            If code = &h50 Then Kbd_Enqueue(50)      ' 2
            If code = &h51 Then Kbd_Enqueue(51)      ' 3
            If code = &h52 Then Kbd_Enqueue(48)      ' 0
            If code = &h53 Then Kbd_Enqueue(46)      ' .
        Else
            If code = &h47 Then Kbd_Enqueue(KEY_HOME)
            If code = &h48 Then Kbd_Enqueue(KEY_ARROW_UP)
            If code = &h49 Then Kbd_Enqueue(KEY_PGUP)
            If code = &h4B Then Kbd_Enqueue(KEY_ARROW_LEFT)
            If code = &h4D Then Kbd_Enqueue(KEY_ARROW_RIGHT)
            If code = &h4F Then Kbd_Enqueue(KEY_END)
            If code = &h50 Then Kbd_Enqueue(KEY_ARROW_DOWN)
            If code = &h51 Then Kbd_Enqueue(KEY_PGDN)
            If code = &h53 Then Kbd_Enqueue(KEY_DELETE)
        End If
    End If
End Sub

' ============================================================================
' ============================================================================
' PS/2 Auxiliary Mouse Driver (8042 Controller, IRQ12)
' ============================================================================
Sub Mouse_WaitWrite()
    For i As UInteger = 0 To 500000
        If (InB(&h64) And &h02) = 0 Then Exit Sub
    Next
End Sub

Sub Mouse_WaitRead()
    For i As UInteger = 0 To 500000
        If (InB(&h64) And &h01) <> 0 Then Exit Sub
    Next
End Sub

Sub Mouse_Write(ByVal value As UByte)
    Mouse_WaitWrite()
    OutB(&h64, &hD4)
    Mouse_WaitWrite()
    OutB(KBD_DATA_PORT, value)
End Sub

Function Mouse_Read() As UByte
    Mouse_WaitRead()
    Return InB(KBD_DATA_PORT)
End Function

Sub Mouse_Flush()
    For i As UInteger = 0 To 63
        If (InB(&h64) And &h01) = 0 Then Exit Sub
        Dim junk As UByte = InB(KBD_DATA_PORT)
    Next
End Sub

Function Mouse_WaitAck() As Integer
    For tries As Integer = 0 To 7
        Mouse_WaitRead()
        If (InB(&h64) And &h01) = 0 Then Return 0
        If InB(KBD_DATA_PORT) = &hFA Then Return 1
    Next
    Return 0
End Function

Sub Mouse_Init()
    MouseCycle = 0
    If MousePresent = 0 Then
        MousePxX     = 320
        MousePxY     = 200
        MouseCellX   = 40
        MouseCellY   = 12
        MouseDX      = 0
        MouseDY      = 0
        MouseButtons = 0
    End If

    ' Disable KBD/AUX briefly and drain stale 8042 bytes (fixes Synaptics / Legacy USB)
    Mouse_WaitWrite() : OutB(&h64, &hAD)
    Mouse_WaitWrite() : OutB(&h64, &hA7)
    Mouse_Flush()

    ' Enable auxiliary PS/2 device & read/update 8042 config byte (IRQ1 + IRQ12)
    Mouse_WaitWrite() : OutB(&h64, &hA8)
    Mouse_WaitWrite() : OutB(&h64, &h20)
    Dim cfg As UByte = Mouse_Read()
    cfg = (cfg Or &h03) And (Not &h30)
    MouseDbgCfg = cfg
    Mouse_WaitWrite() : OutB(&h64, &h60)
    Mouse_WaitWrite() : OutB(KBD_DATA_PORT, cfg)
    Mouse_WaitWrite() : OutB(&h64, &hAE)
    Mouse_Flush()

    ' Use defaults & enable data reporting (always attempt 0xF4 even if 0xF6 fails)
    Mouse_Write(&hF6)
    MouseDbgF6 = Mouse_Read()
    Mouse_Flush()
    Mouse_Write(&hF4)
    MouseDbgF4 = Mouse_Read()
    If MouseDbgF4 = &hFA Or MouseDbgF6 = &hFA Then MousePresent = 1
End Sub

Sub Mouse_OnIrq()
    Dim b As UByte = InB(KBD_DATA_PORT)
    MouseIrqCount += 1
    MouseLastRaw = b
    MousePresent = 1
    If MouseCycle = 0 Then
        If (b And &h08) = 0 Then Exit Sub ' sync bit must be 1 on byte 0
        MousePkt(0) = b
        MouseCycle = 1
        Exit Sub
    ElseIf MouseCycle = 1 Then
        MousePkt(1) = b
        MouseCycle = 2
        Exit Sub
    End If

    MousePkt(2) = b
    MouseCycle = 0

    Dim flags As UByte = MousePkt(0)
    If (flags And &hC0) <> 0 Then Exit Sub ' discard overflow packets

    Dim dx As Integer = CInt(MousePkt(1))
    Dim dy As Integer = CInt(MousePkt(2))
    If (flags And &h10) <> 0 Then dx -= 256
    If (flags And &h20) <> 0 Then dy -= 256

    MouseDX += dx
    MouseDY -= dy
    MouseButtons = CUInt(flags And &h07)

    Dim maxPxX As Integer = (CInt(ConCols) * 8) - 1
    Dim maxPxY As Integer = (CInt(ConRows) * 16) - 1
    MousePxX += dx
    MousePxY -= dy
    If MousePxX < 0 Then MousePxX = 0
    If MousePxX > maxPxX Then MousePxX = maxPxX
    If MousePxY < 0 Then MousePxY = 0
    If MousePxY > maxPxY Then MousePxY = maxPxY

    MouseCellX = MousePxX \ 8
    MouseCellY = MousePxY \ 16
End Sub

' ============================================================================
' 16550 UART Serial Driver (COM1 0x3F8, 115200 8N1, IRQ4)
' ============================================================================
Sub Serial_Init()
    SerialPresent = 0
    If DrvIrqHandlers(4) <> 0 Then Exit Sub
    SerRxHead     = 0
    SerRxTail     = 0
    SerRxBytes    = 0
    SerTxBytes    = 0

    ' Scratch-register loopback probe to verify a UART is actually present
    OutB(COM1_SCR, &h5A)
    If InB(COM1_SCR) <> &h5A Then Exit Sub
    OutB(COM1_SCR, &hA5)
    If InB(COM1_SCR) <> &hA5 Then Exit Sub

    OutB(COM1_IER, &h00)   ' Disable UART interrupts during init
    OutB(COM1_LCR, &h80)   ' Enable DLAB to set baud rate divisor
    OutB(COM1_DATA, &h01)  ' Divisor = 1 (115200 baud)
    OutB(COM1_IER, &h00)
    OutB(COM1_LCR, &h03)   ' 8 bits, no parity, 1 stop bit (8N1)
    OutB(COM1_FCR, &hC7)   ' Enable FIFO, clear TX/RX, 14-byte threshold
    OutB(COM1_MCR, &h0B)   ' IRQs enabled, RTS/DSR set
    OutB(COM1_IER, &h01)   ' Enable Received Data Available interrupt

    SerialPresent = 1
End Sub

Sub Serial_OnIrq()
    If SerialPresent = 0 Then Exit Sub
    While (InB(COM1_LSR) And &h01) <> 0
        Dim b As UByte = InB(COM1_DATA)
        Dim nxt As UInteger = (SerRxHead + 1) Mod SER_RX_BUF_SIZE
        If nxt <> SerRxTail Then
            SerRxBuf(SerRxHead) = b
            SerRxHead = nxt
            SerRxBytes += 1
        End If
    Wend
End Sub

Function Serial_ReadByte() As Integer
    If SerRxHead = SerRxTail Then Return -1
    Dim b As UByte = SerRxBuf(SerRxTail)
    SerRxTail = (SerRxTail + 1) Mod SER_RX_BUF_SIZE
    Return CInt(b)
End Function

Function Serial_ReadByteTimeout(ByVal timeoutTicks As UInteger) As Integer
    Dim tStart As UInteger = SystemTicks
    Do
        Dim v As Integer = Serial_ReadByte()
        If v >= 0 Then Return v
        If (SystemTicks - tStart) >= timeoutTicks Then Return -1
        Cpu_Halt()
    Loop
End Function

Sub Serial_PutByte(ByVal b As UByte)
    If SerialPresent = 0 Then Exit Sub
    For tries As UInteger = 0 To 100000
        If (InB(COM1_LSR) And &h20) <> 0 Then Exit For
    Next
    OutB(COM1_DATA, b)
    SerTxBytes += 1
End Sub

Sub Serial_Print(ByVal s As ZString Ptr)
    If s = 0 Or SerialPresent = 0 Then Exit Sub
    Dim p As UByte Ptr = Cast(UByte Ptr, s)
    Dim i As Integer = 0
    While p[i] <> 0
        Serial_PutByte(p[i])
        i += 1
    Wend
End Sub

' Interrupt & Syscall Dispatchers (Called from kernel/isr.asm)
' ============================================================================
Function isr_handler cdecl Alias "isr_handler" (ByVal frame As InterruptFrame Ptr) As UInteger
    ' If exception came from Ring 3 user space, isolate & terminate offending task!
    If (frame->cs And 3) = 3 And CurrentTask > 0 Then
        Dim badId As Integer = CurrentTask
        Gfx_ReleaseTask(badId)
        Tasks(badId).State = TASK_DEAD
        TaskMgrDirty = 1

        VCon_PrintLine(0, @"")
        VCon_Print(0, @"[APP FAULT] Task #")
        VCon_PrintUInt(0, CUInt(badId))
        VCon_Print(0, @" killed (EXC #")
        VCon_PrintUInt(0, frame->int_no)
        VCon_Print(0, @" EIP=")
        VCon_PrintHex(0, frame->eip)
        If frame->int_no = 14 Then
            VCon_Print(0, @" CR2=")
            VCon_PrintHex(0, get_cr2())
        End If
        VCon_PrintLine(0, @")")
        VCon_Print(0, @"Main> ")

        If FocusedTask = badId Then
            FocusedTask = 0
            If TaskMgrOpen = 0 Then Vga_BlitTask(0)
        End If

        Return Sched_SwitchNext(Cast(UInteger, frame), 1)
    End If

    ' Ring 0 Kernel Panic
    Dim panicAttr As UByte = MAKE_COLOR(COLOR_WHITE, COLOR_RED)
    Vga_FillRow(0, 32, panicAttr)
    Vga_FillRow(1, 32, panicAttr)
    Vga_WriteAt(0, 1, @"[CPU EXCEPTION #", panicAttr)
    Vga_WriteUIntAt(0, 17, frame->int_no, panicAttr)
    Vga_WriteAt(0, 21, @"| ERR=", panicAttr)
    Vga_WriteHexAt(0, 27, frame->err_code, panicAttr)
    Vga_WriteAt(0, 39, @"| EIP=", panicAttr)
    Vga_WriteHexAt(0, 45, frame->eip, panicAttr)
    Vga_WriteAt(0, 57, @"] HALTED", panicAttr)

    If frame->int_no = 14 Then
        Vga_WriteAt(1, 1, @"PAGE FAULT CR2=", panicAttr)
        Vga_WriteHexAt(1, 16, get_cr2(), panicAttr)
        Vga_WriteAt(1, 28, @"(0x00000000..0x003FFFFF is unmapped null guard)", panicAttr)
    End If

    Do
        Cpu_DisableInterrupts()
        Cpu_Halt()
    Loop
    Return Cast(UInteger, frame)
End Function

Function irq_handler cdecl Alias "irq_handler" (ByVal frame As InterruptFrame Ptr) As UInteger
    Dim irqNum As UInteger = frame->int_no - 32
    Dim nextEsp As UInteger = Cast(UInteger, frame)

    If irqNum = 0 Then
        SystemTicks += 1
        If FdcMotorTimer > 0 Then
            FdcMotorTimer -= 1
            If FdcMotorTimer = 0 And FdcMotorRunning <> 0 Then
                OutB(&h3F2, &h0C)
                FdcMotorRunning = 0
            End If
        End If
        OutB(PIC1_CMD, PIC_EOI)
        nextEsp = Sched_SwitchNext(nextEsp, 0)
        Return nextEsp
    ElseIf irqNum = 1 Then
        Kbd_OnIrq()
    ElseIf irqNum = 6 Then
        FdcIrqFlag = 1
    ElseIf irqNum = 12 Then
        Mouse_OnIrq()
    ElseIf irqNum < 16 AndAlso DrvIrqHandlers(irqNum) <> 0 Then
        Dim fnIrq As Sub cdecl (ByVal irq As UInteger)
        fnIrq = Cast(Any Ptr, DrvIrqHandlers(irqNum))
        fnIrq(irqNum)
    ElseIf irqNum = 4 Then
        Serial_OnIrq()
    End If

    If irqNum >= 8 Then
        OutB(PIC2_CMD, PIC_EOI)
    End If
    OutB(PIC1_CMD, PIC_EOI)
    Return nextEsp
End Function

#Include Once "net.bas"

' ============================================================================
' Native 32-Bit Protected-Mode 82077AA Floppy Controller (0x3F0) + ISA DMA Ch2
' Used by SYS_DISK_READ_SEC slot 0xFE for live Disk 2 floppy swap
' ============================================================================

Function Fdc_WaitIrq(ByVal timeoutTicks As UInteger) As Integer
    Dim startT As UInteger = SystemTicks
    While FdcIrqFlag = 0
        If (SystemTicks - startT) >= timeoutTicks Then Return 0
        Asm
            hlt
        End Asm
    Wend
    FdcIrqFlag = 0
    Return 1
End Function

Function Fdc_SendByte(ByVal b As UByte) As Integer
    For tries As UInteger = 0 To 200000
        If (InB(&h3F4) And &hC0) = &h80 Then
            OutB(&h3F5, b)
            Return 1
        End If
    Next
    Return 0
End Function

Function Fdc_ReadByte(ByRef dstByte As UByte) As Integer
    For tries As UInteger = 0 To 200000
        If (InB(&h3F4) And &hC0) = &hC0 Then
            dstByte = InB(&h3F5)
            Return 1
        End If
    Next
    Return 0
End Function

Sub Fdc_SenseInt(ByRef st0 As UByte, ByRef pcn As UByte)
    Fdc_SendByte(&h08)
    Fdc_ReadByte(st0)
    Fdc_ReadByte(pcn)
End Sub

Sub Fdc_MotorOn()
    FdcMotorTimer = 300
    If FdcMotorRunning = 0 Then
        OutB(&h3F2, &h1C)
        FdcMotorRunning = 1
        Dim t0 As UInteger = SystemTicks
        While (SystemTicks - t0) < 40
            Asm
                hlt
            End Asm
        Wend
    End If
End Sub

Function Fdc_Seek(ByVal cyl As UInteger, ByVal head As UInteger) As Integer
    FdcIrqFlag = 0
    If Fdc_SendByte(&h0F) = 0 Then Return 0
    If Fdc_SendByte(CUByte((head Shl 2) And &h04)) = 0 Then Return 0
    If Fdc_SendByte(CUByte(cyl And &hFF)) = 0 Then Return 0
    If Fdc_WaitIrq(150) = 0 Then Return 0
    Dim st0 As UByte, pcn As UByte
    Fdc_SenseInt(st0, pcn)
    If (st0 And &hC0) <> 0 Then Return 0
    FdcCurCyl = CInt(pcn)
    Return 1
End Function

Function Fdc_Reset() As Integer
    ' Unmask IRQ6 on PIC1 (bit 6 = 0)
    OutB(PIC1_DATA, InB(PIC1_DATA) And &hBF)
    FdcIrqFlag = 0
    OutB(&h3F2, &h00)
    Dim t0 As UInteger = SystemTicks
    While (SystemTicks - t0) < 2
        Asm
            hlt
        End Asm
    Wend
    OutB(&h3F7, &h00)   ' 500 kbps (1.44 MB HD floppy)
    OutB(&h3F2, &h1C)   ' Motor A ON | DMA/IRQ | Enable | Drive 0
    FdcMotorRunning = 1
    FdcMotorTimer = 300
    If Fdc_WaitIrq(150) = 0 Then Return 0

    Dim st0 As UByte, pcn As UByte
    For i As Integer = 0 To 3
        Fdc_SenseInt(st0, pcn)
    Next

    ' Specify: SRT=3ms, HUT=240ms (0xDF), HLT=4ms, DMA enabled (0x02)
    Fdc_SendByte(&h03)
    Fdc_SendByte(&hDF)
    Fdc_SendByte(&h02)

    ' Recalibrate Drive 0 to Track 0
    FdcIrqFlag = 0
    Fdc_SendByte(&h07)
    Fdc_SendByte(&h00)
    If Fdc_WaitIrq(200) = 0 Then Return 0
    Fdc_SenseInt(st0, pcn)
    FdcCurCyl = 0
    FdcInited = 1
    Return 1
End Function

Sub Fdc_SetupDmaRead()
    ' Program ISA DMA Channel 2 for 512-byte write-to-RAM at phys 0x00007400
    OutB(&h0A, &h06)    ' Mask channel 2
    OutB(&h0C, &hFF)    ' Reset master flip-flop
    OutB(&h04, &h00)    ' Phys addr low  (0x00)
    OutB(&h04, &h74)    ' Phys addr high (0x74 -> 0x7400)
    OutB(&h0C, &hFF)    ' Reset master flip-flop
    OutB(&h05, &hFF)    ' Count low  (511 = 0x01FF)
    OutB(&h05, &h01)    ' Count high
    OutB(&h81, &h00)    ' External page register for Ch 2 (0x00)
    OutB(&h0B, &h46)    ' Single | Inc | Write-to-mem | Channel 2
    OutB(&h0A, &h02)    ' Unmask channel 2
End Sub

Function Floppy_ReadSectorBios(ByVal lba As UInteger, ByVal dstBuf As UByte Ptr) As Integer
    If lba >= 2880 Then Return 0
    Dim track As UInteger = lba \ 18
    Dim sec   As UInteger = (lba Mod 18) + 1
    Dim head  As UInteger = track And 1
    Dim cyl   As UInteger = track Shr 1

    ' Save EFLAGS and enable interrupts for IRQ0/IRQ6 during floppy wait
    Dim savedFlags As UInteger = 0
    Asm
        pushfd
        pop eax
        mov [savedFlags], eax
        sti
    End Asm

    Dim ok As Integer = 0
    For attempt As Integer = 0 To 3
        If FdcInited = 0 Then
            If Fdc_Reset() = 0 Then Continue For
        End If
        Fdc_MotorOn()

        ' Clear hardware disk-change latch after floppy swap by stepping 1 -> 0
        If (InB(&h3F7) And &h80) <> 0 Then
            Fdc_Seek(1, 0)
            Fdc_Seek(0, 0)
        End If

        If FdcCurCyl <> CInt(cyl) Then
            If Fdc_Seek(cyl, head) = 0 Then
                FdcInited = 0
                Continue For
            End If
        End If

        Fdc_SetupDmaRead()
        FdcIrqFlag = 0
        Fdc_SendByte(&h46)                      ' MFM Read Data (1 sector)
        Fdc_SendByte(CUByte((head Shl 2) And &h04))
        Fdc_SendByte(CUByte(cyl And &hFF))
        Fdc_SendByte(CUByte(head And 1))
        Fdc_SendByte(CUByte(sec And &hFF))
        Fdc_SendByte(2)                         ' 512 bytes/sector
        Fdc_SendByte(18)                        ' EOT (18 sectors/track)
        Fdc_SendByte(&h1B)                      ' GAP3 (3.5" 1.44 MB)
        Fdc_SendByte(&hFF)                      ' DTL

        If Fdc_WaitIrq(200) <> 0 Then
            Dim st0 As UByte, st1 As UByte, st2 As UByte
            Dim rc As UByte, rh As UByte, rr As UByte, rn As UByte
            Fdc_ReadByte(st0) : Fdc_ReadByte(st1) : Fdc_ReadByte(st2)
            Fdc_ReadByte(rc)  : Fdc_ReadByte(rh)  : Fdc_ReadByte(rr) : Fdc_ReadByte(rn)
            If (st0 And &hC0) = 0 And st1 = 0 And st2 = 0 Then
                MemCopyBytes(dstBuf, Cast(UByte Ptr, &hC0007400), 512)
                ok = 1
                Exit For
            End If
        End If
        FdcInited = 0
    Next

    Asm
        mov eax, [savedFlags]
        push eax
        popfd
    End Asm
    Return ok
End Function

Function syscall_handler cdecl Alias "syscall_handler" (ByVal frame As InterruptFrame Ptr) As UInteger
    Dim sysNum As UInteger = frame->eax
    Dim tid As Integer = CurrentTask
    Dim pdPhys As UInteger = Tasks(tid).PdPhys

    If sysNum = SYS_EXIT Then
        If tid > 0 Then
            Gfx_ReleaseTask(tid)
            Tasks(tid).State = TASK_DEAD
            TaskMgrDirty = 1
            If FocusedTask = tid Then
                FocusedTask = 0
                If TaskMgrOpen = 0 Then Vga_BlitTask(0)
            End If
            Return Sched_SwitchNext(Cast(UInteger, frame), 1)
        End If
        frame->eax = 0
    ElseIf sysNum = SYS_PRINT Then
        Dim sLen As Integer = ValidateUserString(pdPhys, frame->ebx, SYS_MAX_PRINT_LEN)
        If sLen >= 0 Then
            VCon_Print(tid, Cast(ZString Ptr, frame->ebx))
            frame->eax = 0
        Else
            frame->eax = &hFFFFFFFF
        End If
    ElseIf sysNum = SYS_PRINT_UINT Then
        VCon_PrintUInt(tid, frame->ebx)
        frame->eax = 0
    ElseIf sysNum = SYS_CLEAR Then
        VCon_Clear(tid)
        frame->eax = 0
    ElseIf sysNum = SYS_GET_TICKS Then
        frame->eax = SystemTicks
    ElseIf sysNum = SYS_GET_KEY Then
        frame->eax = CUInt(Task_PopKey(tid))
    ElseIf sysNum = SYS_YIELD Then
        frame->eax = 0
        Return Sched_SwitchNext(Cast(UInteger, frame), 1)
    ElseIf sysNum = SYS_READ_FILE Then
        Dim kPath(0 To SYS_MAX_PATH_LEN - 1) As UByte
        Dim dstPtr As UInteger = frame->ecx
        Dim maxLen As UInteger = frame->edx
        frame->eax = &hFFFFFFFF
        If CopyUserString(@kPath(0), frame->ebx, SYS_MAX_PATH_LEN, pdPhys) >= 0 And _
           maxLen <= HFS_MAX_FILE_BYTES And ValidateUserRange(pdPhys, dstPtr, maxLen, 1) <> 0 Then
            Dim rId As Integer = -1
            Dim fName(0 To 31) As UByte
            If HouseFS_ParsePath(@kPath(0), rId, @fName(0)) <> 0 And fName(0) <> 0 Then
                Dim permMask As UInteger = CUInt(1) Shl CUInt(rId)
                If (Tasks(tid).RoomPermissions And permMask) <> 0 Then
                    Dim nRead As Integer = HouseFS_ReadFile(rId, @fName(0), @FileIoBuf(0), maxLen)
                    If nRead >= 0 Then
                        If nRead = 0 Or CopyToUser(dstPtr, @FileIoBuf(0), CUInt(nRead), pdPhys) <> 0 Then
                            frame->eax = CUInt(nRead)
                        End If
                    End If
                End If
            End If
        End If
    ElseIf sysNum = SYS_WRITE_FILE Then
        Dim kPath(0 To SYS_MAX_PATH_LEN - 1) As UByte
        Dim srcPtr As UInteger = frame->ecx
        Dim writeLen As UInteger = frame->edx
        frame->eax = &hFFFFFFFF
        If CopyUserString(@kPath(0), frame->ebx, SYS_MAX_PATH_LEN, pdPhys) >= 0 And _
           writeLen <= HFS_MAX_FILE_BYTES And CopyFromUser(@FileIoBuf(0), srcPtr, writeLen, pdPhys) <> 0 Then
            Dim rId As Integer = -1
            Dim fName(0 To 31) As UByte
            If HouseFS_ParsePath(@kPath(0), rId, @fName(0)) <> 0 And fName(0) <> 0 Then
                Dim permMask As UInteger = CUInt(1) Shl CUInt(rId)
                If (Tasks(tid).RoomPermissions And permMask) <> 0 And (Room_GetPolicy(rId) And RPOL_READONLY) = 0 Then
                    If HouseFS_WriteFile(rId, @fName(0), @FileIoBuf(0), writeLen) <> 0 Then
                        frame->eax = writeLen
                    End If
                End If
            End If
        End If
    ElseIf sysNum = SYS_DELETE_FILE Then
        Dim kPath(0 To SYS_MAX_PATH_LEN - 1) As UByte
        frame->eax = &hFFFFFFFF
        If CopyUserString(@kPath(0), frame->ebx, SYS_MAX_PATH_LEN, pdPhys) >= 0 Then
            Dim rId As Integer = -1
            Dim fName(0 To 31) As UByte
            If HouseFS_ParsePath(@kPath(0), rId, @fName(0)) <> 0 And fName(0) <> 0 Then
                Dim permMask As UInteger = CUInt(1) Shl CUInt(rId)
                If (Tasks(tid).RoomPermissions And permMask) <> 0 And (Room_GetPolicy(rId) And RPOL_READONLY) = 0 Then
                    If HouseFS_DeleteFile(rId, @fName(0)) <> 0 Then
                        frame->eax = 0
                    End If
                End If
            End If
        End If
    ElseIf sysNum = SYS_GET_FILE_INFO Then
        Dim kPath(0 To SYS_MAX_PATH_LEN - 1) As UByte
        Dim infoPtr As UInteger = frame->ecx
        frame->eax = &hFFFFFFFF
        If CopyUserString(@kPath(0), frame->ebx, SYS_MAX_PATH_LEN, pdPhys) >= 0 And _
           ValidateUserRange(pdPhys, infoPtr, SizeOf(HxpFileInfo), 1) <> 0 Then
            Dim rId As Integer = -1
            Dim fName(0 To 31) As UByte
            If HouseFS_ParsePath(@kPath(0), rId, @fName(0)) <> 0 Then
                Dim permMask As UInteger = CUInt(1) Shl CUInt(rId)
                If (Tasks(tid).RoomPermissions And permMask) <> 0 Then
                    Dim fInfo As HxpFileInfo
                    If HouseFS_GetFileInfo(rId, @fName(0), @fInfo) <> 0 Then
                        If CopyToUser(infoPtr, Cast(UByte Ptr, @fInfo), SizeOf(HxpFileInfo), pdPhys) <> 0 Then
                            frame->eax = 0
                        End If
                    End If
                End If
            End If
        End If
    ElseIf sysNum = SYS_LIST_ROOM Then
        Dim rId As Integer = CInt(frame->ebx)
        Dim entryIdx As UInteger = frame->ecx
        Dim outPtr As UInteger = frame->edx
        frame->eax = &hFFFFFFFF
        If rId >= 0 And rId < NUM_ROOMS And ValidateUserRange(pdPhys, outPtr, SizeOf(HxpDirEntry), 1) <> 0 Then
            Dim permMask As UInteger = CUInt(1) Shl CUInt(rId)
            If (Tasks(tid).RoomPermissions And permMask) <> 0 Then
                Dim dEntry As HxpDirEntry
                Dim res As Integer = HouseFS_ListRoom(rId, entryIdx, @dEntry)
                If res = 1 Then
                    If CopyToUser(outPtr, Cast(UByte Ptr, @dEntry), SizeOf(HxpDirEntry), pdPhys) <> 0 Then
                        frame->eax = 1
                    End If
                ElseIf res = 0 Then
                    frame->eax = 0
                End If
            End If
        End If
    ElseIf sysNum = SYS_GET_ARGS Then
        Dim dstPtr As UInteger = frame->ebx
        Dim maxLen As UInteger = frame->ecx
        frame->eax = &hFFFFFFFF
        If maxLen > 0 And maxLen <= 4096 And ValidateUserRange(pdPhys, dstPtr, maxLen, 1) <> 0 Then
            Dim copyLen As UInteger = StrLenUB(@Tasks(tid).ArgsBuf(0))
            If copyLen >= maxLen Then copyLen = maxLen - 1
            Dim dstU As UByte Ptr = Cast(UByte Ptr, dstPtr)
            If copyLen > 0 Then
                MemCopyBytes(dstU, @Tasks(tid).ArgsBuf(0), copyLen)
            End If
            dstU[copyLen] = 0
            frame->eax = copyLen
        End If
    ElseIf sysNum = SYS_SET_CURSOR Then
        Dim rowVal As UInteger = frame->ebx
        Dim colVal As UInteger = frame->ecx
        If rowVal < CUInt(ConRows) And colVal < CUInt(ConCols) Then
            Tasks(tid).VConRow = CUByte(rowVal)
            Tasks(tid).VConCol = CUByte(colVal)
            If tid = FocusedTask And TaskMgrOpen = 0 Then
                If HiResActive <> 0 Then
                    If HiResShadowMode <> 3 Then HiRes_DrawCursor(Tasks(tid).VConRow, Tasks(tid).VConCol)
                Else
                    Vga_SetCursor(Tasks(tid).VConRow, Tasks(tid).VConCol)
                End If
            End If
            frame->eax = 0
        Else
            frame->eax = &hFFFFFFFF
        End If
    ElseIf sysNum = SYS_WRITE_AT Then
        Dim rowVal As UInteger = (frame->ebx Shr 8) And &hFF
        Dim colVal As UInteger = frame->ebx And &hFF
        Dim attrVal As UByte = CUByte(frame->edx And &hFF)
        frame->eax = &hFFFFFFFF
        If rowVal < CUInt(ConRows) And colVal < CUInt(ConCols) And Tasks(tid).VConBuf <> 0 Then
            Dim sLen As Integer = ValidateUserString(pdPhys, frame->ecx, SYS_MAX_PRINT_LEN)
            If sLen >= 0 Then
                Dim srcU As UByte Ptr = Cast(UByte Ptr, frame->ecx)
                Dim vbuf As UShort Ptr = Tasks(tid).VConBuf
                Dim vga As UShort Ptr = Cast(UShort Ptr, VGA_MEMORY)
                Dim isVis As Integer = 0
                If tid = FocusedTask And TaskMgrOpen = 0 Then isVis = 1
                Dim rowOff As UInteger = rowVal * CUInt(ConCols)
                Dim written As UInteger = 0
                While written < CUInt(sLen) And (colVal + written) < CUInt(ConCols)
                    Dim cell As UShort = (Cast(UShort, attrVal) Shl 8) Or srcU[written]
                    vbuf[rowOff + colVal + written] = cell
                    If isVis <> 0 Then
                        If HiResActive <> 0 Then
                            HiRes_DrawCell(CInt(rowVal), CInt(colVal + written), cell)
                        Else
                            vga[rowOff + colVal + written] = cell
                        End If
                    End If
                    written += 1
                Wend
                frame->eax = written
            End If
        End If
    ElseIf sysNum = SYS_FILL_ROW Then
        Dim rowVal As UInteger = frame->ebx
        Dim fillCh As UByte = CUByte(frame->ecx And &hFF)
        Dim attrVal As UByte = CUByte(frame->edx And &hFF)
        If rowVal < CUInt(ConRows) And Tasks(tid).VConBuf <> 0 Then
            Dim vbuf As UShort Ptr = Tasks(tid).VConBuf
            Dim vga As UShort Ptr = Cast(UShort Ptr, VGA_MEMORY)
            Dim isVis As Integer = 0
            If tid = FocusedTask And TaskMgrOpen = 0 Then isVis = 1
            Dim rowOff As UInteger = rowVal * CUInt(ConCols)
            Dim cell As UShort = (Cast(UShort, attrVal) Shl 8) Or fillCh
            For cIdx As UInteger = 0 To CUInt(ConCols) - 1
                vbuf[rowOff + cIdx] = cell
                If isVis <> 0 Then
                    If HiResActive <> 0 Then
                        HiRes_DrawCell(CInt(rowVal), CInt(cIdx), cell)
                    Else
                        vga[rowOff + cIdx] = cell
                    End If
                End If
            Next
            frame->eax = 0
        Else
            frame->eax = &hFFFFFFFF
        End If
    ElseIf sysNum = SYS_BLIT_SCREEN Then
        frame->eax = &hFFFFFFFF
        Dim reqCells As UInteger = frame->ecx
        Dim activeCells As UInteger = CUInt(ConCols) * CUInt(ConRows)
        If Tasks(tid).VConBuf <> 0 Then
            If reqCells = 0 And HiResActive <> 0 Then
                ' Legacy 80x25 app running on 128x48 HIRES canvas: center it cleanly
                If ValidateUserRange(pdPhys, frame->ebx, SYS_SCREEN_BYTES, 0) <> 0 Then
                    Dim dstBuf As UShort Ptr = Tasks(tid).VConBuf
                    Dim src80 As UShort Ptr = Cast(UShort Ptr, frame->ebx)
                    Dim blankCell As UShort = (Cast(UShort, MAKE_COLOR(COLOR_LGRAY, COLOR_BLACK)) Shl 8) Or 32
                    For k As UInteger = 0 To activeCells - 1 : dstBuf[k] = blankCell : Next
                    Dim offR As Integer = (CInt(ConRows) - VGA_ROWS) \ 2
                    Dim offC As Integer = (CInt(ConCols) - VGA_COLS) \ 2
                    For r As Integer = 0 To VGA_ROWS - 1
                        For c As Integer = 0 To VGA_COLS - 1
                            dstBuf[((offR + r) * CInt(ConCols)) + offC + c] = src80[(r * VGA_COLS) + c]
                        Next
                    Next
                    If tid = FocusedTask And TaskMgrOpen = 0 Then
                        HiRes_BlitGrid(dstBuf, CInt(ConCols), CInt(ConRows))
                        HiRes_DrawCursor(CUByte(offR + CInt(Tasks(tid).VConRow)), CUByte(offC + CInt(Tasks(tid).VConCol)))
                    End If
                    frame->eax = 0
                End If
            Else
                Dim copyCells As UInteger = activeCells
                If reqCells > 0 And reqCells <= activeCells Then copyCells = reqCells
                Dim copyBytes As UInteger = copyCells * 2
                If ValidateUserRange(pdPhys, frame->ebx, copyBytes, 0) <> 0 Then
                    MemCopyBytes(Cast(UByte Ptr, Tasks(tid).VConBuf), Cast(UByte Ptr, frame->ebx), copyBytes)
                    If tid = FocusedTask And TaskMgrOpen = 0 Then Vga_BlitTask(tid)
                    frame->eax = 0
                End If
            End If
        End If
    ElseIf sysNum = SYS_GET_CONSOLE_INFO Then
        frame->eax = (CUInt(ConRows) Shl 8) Or CUInt(ConCols)
    ElseIf sysNum = SYS_DISK_INFO Then
        Dim slot As Integer = CInt(frame->ebx)
        Dim outPtr As UInteger = frame->ecx
        frame->eax = &hFFFFFFFF
        If slot >= 0 And slot < MAX_IDE_DRIVES And ValidateUserRange(pdPhys, outPtr, SizeOf(HxpDriveInfo), 1) <> 0 Then
            Dim dInfo As HxpDriveInfo
            dInfo.Present      = CUInt(IdeDrives(slot).Present)
            dInfo.Letter       = CUInt(IdeDrives(slot).Letter)
            dInfo.TotalSectors = IdeDrives(slot).TotalSectors
            dInfo.BootDrive    = CUInt(BootDriveNum)
            If CopyToUser(outPtr, Cast(UByte Ptr, @dInfo), SizeOf(HxpDriveInfo), pdPhys) <> 0 Then
                frame->eax = 0
            End If
        End If
        If slot = 4 And ValidateUserRange(pdPhys, outPtr, SizeOf(HxpDriveInfo), 1) <> 0 Then
            Dim dInfo As HxpDriveInfo
            Dim uSecs As UInteger = Usb_GetInfo(1)
            dInfo.Present      = IIf(UsbPresent <> 0 And uSecs > 0, 1, 0)
            dInfo.Letter       = 85 ' 'U'
            dInfo.TotalSectors = uSecs
            dInfo.BootDrive    = CUInt(BootDriveNum)
            If CopyToUser(outPtr, Cast(UByte Ptr, @dInfo), SizeOf(HxpDriveInfo), pdPhys) <> 0 Then
                frame->eax = 0
            End If
        End If
    ElseIf sysNum = SYS_DISK_WRITE_SEC Then
        Dim slot As Integer = CInt(frame->ebx)
        Dim lba As UInteger = frame->ecx
        Dim srcPtr As UInteger = frame->edx
        frame->eax = &hFFFFFFFF
        If slot >= 0 And slot < MAX_IDE_DRIVES And CopyFromUser(@SectorBuf(0), srcPtr, 512, pdPhys) <> 0 Then
            If Ata_WriteDriveSector(slot, lba, @SectorBuf(0)) <> 0 Then frame->eax = 0
        End If
        If slot = 4 And CopyFromUser(@SectorBuf(0), srcPtr, 512, pdPhys) <> 0 Then
            If Usb_WriteSector(lba, @SectorBuf(0)) <> 0 Then frame->eax = 0
        End If
    ElseIf sysNum = SYS_DISK_READ_SEC Then
        Dim slot As Integer = CInt(frame->ebx)
        Dim lba As UInteger = frame->ecx
        Dim dstPtr As UInteger = frame->edx
        frame->eax = &hFFFFFFFF
        If ValidateUserRange(pdPhys, dstPtr, 512, 1) <> 0 Then
            If slot = &hFE Then
                If Floppy_ReadSectorBios(lba, @SectorBuf(0)) <> 0 Then
                    If CopyToUser(dstPtr, @SectorBuf(0), 512, pdPhys) <> 0 Then frame->eax = 0
                End If
            ElseIf slot = &hFF Then
                If Ramdisk_ReadSector(lba, @SectorBuf(0)) <> 0 Then
                    If CopyToUser(dstPtr, @SectorBuf(0), 512, pdPhys) <> 0 Then
                        frame->eax = 0
                    End If
                End If
            ElseIf slot = 4 Then
                If Usb_ReadSector(lba, @SectorBuf(0)) <> 0 Then
                    If CopyToUser(dstPtr, @SectorBuf(0), 512, pdPhys) <> 0 Then
                        frame->eax = 0
                    End If
                End If
            ElseIf slot >= 0 And slot < MAX_IDE_DRIVES Then
                If Ata_ReadDriveSector(slot, lba, @SectorBuf(0)) <> 0 Then
                    If CopyToUser(dstPtr, @SectorBuf(0), 512, pdPhys) <> 0 Then
                        frame->eax = 0
                    End If
                End If
            End If
        End If
    ElseIf sysNum = SYS_REMOUNT_HFS Then
        Ata_Init()
        Ata_ScanAllDrives()
        frame->eax = CUInt(HouseFS_MountAll())
    ElseIf sysNum = SYS_NET_INFO Then
        Dim outPtr As UInteger = frame->ebx
        frame->eax = &hFFFFFFFF
        If ValidateUserRange(pdPhys, outPtr, SizeOf(HxpNetInfo), 1) <> 0 Then
            Dim nInfo As HxpNetInfo
            nInfo.Present   = CUInt(NicPresent)
            nInfo.Pad0      = 0
            nInfo.TxPackets = NicTxPackets
            nInfo.RxPackets = NicRxPackets
            For m As Integer = 0 To 5 : nInfo.Mac(m) = NicCur.Mac(m) : Next
            MemCopyBytes(@nInfo.NameBuf(0), @NicCur.NameBuf(0), 16)
            If CopyToUser(outPtr, Cast(UByte Ptr, @nInfo), SizeOf(HxpNetInfo), pdPhys) <> 0 Then
                frame->eax = 0
            End If
        End If
    ElseIf sysNum = SYS_NET_SEND Then
        Dim srcPtr As UInteger = frame->ebx
        Dim fLen As UInteger = frame->ecx
        frame->eax = &hFFFFFFFF
        If NicPresent <> 0 And fLen >= 14 And fLen <= NIC_MAX_FRAME And _
           CopyFromUser(@NetFrameBuf(0), srcPtr, fLen, pdPhys) <> 0 Then
            Dim sRes As Integer = Nic_SendFrame(@NetFrameBuf(0), fLen)
            If sRes >= 0 Then frame->eax = CUInt(sRes)
        End If
    ElseIf sysNum = SYS_NET_RECV Then
        Dim dstPtr As UInteger = frame->ebx
        Dim maxLen As UInteger = frame->ecx
        frame->eax = &hFFFFFFFF
        NetRawSeen = 1                  ' pause the kernel stack's Net_Poll while a raw RX app polls
        NetRawTick = SystemTicks
        If NicPresent <> 0 And maxLen > 0 And maxLen <= NIC_MAX_FRAME And _
           ValidateUserRange(pdPhys, dstPtr, maxLen, 1) <> 0 Then
            Dim rLen As Integer = Nic_PollFrame(@NetFrameBuf(0), maxLen)
            If rLen = 0 Then
                frame->eax = 0
            ElseIf rLen > 0 Then
                If CopyToUser(dstPtr, @NetFrameBuf(0), CUInt(rLen), pdPhys) <> 0 Then
                    frame->eax = CUInt(rLen)
                End If
            End If
        End If
    ElseIf sysNum = SYS_TCP_OPEN Then
        frame->eax = &hFFFFFFFF
        Dim sHandle As Integer = Tcp_Open(frame->ebx, CUShort(frame->ecx And &hFFFF))
        If sHandle >= 0 Then frame->eax = CUInt(sHandle)
    ElseIf sysNum = SYS_TCP_SEND Then
        frame->eax = &hFFFFFFFF
        Dim sIdx As Integer = CInt(frame->ebx)
        Dim sLen As UInteger = frame->edx
        If Tcp_IsOwner(sIdx, tid) <> 0 AndAlso sLen <= TCP_TX_BUF_SIZE Then
            If CopyFromUser(@NetFrameBuf(0), frame->ecx, sLen, pdPhys) <> 0 Then
                Dim sentN As Integer = Tcp_Send(sIdx, @NetFrameBuf(0), sLen)
                If sentN >= 0 Then frame->eax = CUInt(sentN)
            End If
        End If
    ElseIf sysNum = SYS_TCP_RECV Then
        frame->eax = &hFFFFFFFF
        If NicPresent <> 0 Then Net_Poll()
        Dim sIdx As Integer = CInt(frame->ebx)
        Dim maxR As UInteger = frame->edx
        If maxR > 1500 Then maxR = 1500          ' NetFrameBuf is 1536 B (was: up to 2048 -> overflow)
        If maxR > 0 AndAlso Tcp_IsOwner(sIdx, tid) <> 0 Then
            If ValidateUserRange(pdPhys, frame->ecx, maxR, 1) <> 0 Then
                Dim recN As Integer = Tcp_Recv(sIdx, @NetFrameBuf(0), maxR)
                If recN = 0 Then
                    frame->eax = 0
                ElseIf recN > 0 Then
                    If CopyToUser(frame->ecx, @NetFrameBuf(0), CUInt(recN), pdPhys) <> 0 Then
                        frame->eax = CUInt(recN)
                    End If
                End If
            End If
        End If
    ElseIf sysNum = SYS_TCP_CLOSE Then
        frame->eax = &hFFFFFFFF
        If Tcp_IsOwner(CInt(frame->ebx), tid) <> 0 Then
            If Tcp_Close(CInt(frame->ebx)) = 0 Then frame->eax = 0
        End If
    ElseIf sysNum = SYS_DNS_RESOLVE Then
        frame->eax = 0
        Dim kHost(0 To SYS_MAX_PATH_LEN - 1) As UByte
        If CopyUserString(@kHost(0), frame->ebx, SYS_MAX_PATH_LEN, pdPhys) > 0 Then
            Dim resIp As UInteger = 0
            If Dns_Resolve(@kHost(0), resIp) <> 0 Then
                frame->eax = resIp
            End If
        End If
    ElseIf sysNum = SYS_MEM_INFO Then
        frame->eax = &hFFFFFFFF
        If ValidateUserRange(pdPhys, frame->ebx, SizeOf(HxpMemInfo), 1) <> 0 Then
            Dim mInfo As HxpMemInfo
            mInfo.TotalFrames = PmmTotalFrames
            mInfo.FreeFrames  = PmmFreeFrames
            mInfo.UsedFrames  = PmmUsedFrames
            mInfo.MaxFrame    = PmmMaxFrame
            mInfo.Cr3Phys     = Tasks(tid).PdPhys
            mInfo.Ticks       = SystemTicks
            mInfo.Method      = PmmMethod
            mInfo.Reserved    = 0
            If CopyToUser(frame->ebx, Cast(UByte Ptr, @mInfo), SizeOf(HxpMemInfo), pdPhys) <> 0 Then
                frame->eax = 0
            End If
        End If
    ElseIf sysNum = SYS_TASK_INFO Then
        frame->eax = &hFFFFFFFF
        Dim tSlot As Integer = CInt(frame->ebx)
        If tSlot >= 0 AndAlso tSlot < MAX_TASKS AndAlso ValidateUserRange(pdPhys, frame->ecx, SizeOf(HxpTaskInfo), 1) <> 0 Then
            Dim tInfo As HxpTaskInfo
            tInfo.Id       = CUInt(Tasks(tSlot).Id)
            tInfo.State    = CUInt(Tasks(tSlot).State)
            tInfo.Priority = CUInt(Tasks(tSlot).Priority)
            tInfo.IsUser   = CUInt(Tasks(tSlot).IsUser)
            tInfo.PdPhys   = Tasks(tSlot).PdPhys
            tInfo.CpuTicks = Tasks(tSlot).CpuTicks
            MemCopyBytes(@tInfo.NameBuf(0), @Tasks(tSlot).NameBuf(0), 16)
            If CopyToUser(frame->ecx, Cast(UByte Ptr, @tInfo), SizeOf(HxpTaskInfo), pdPhys) <> 0 Then
                frame->eax = 0
            End If
        End If
    ElseIf sysNum = SYS_FLOOR_INFO Then
        frame->eax = &hFFFFFFFF
        Dim fSlot As Integer = CInt(frame->ebx)
        If fSlot >= 0 AndAlso fSlot < NUM_FLOORS AndAlso ValidateUserRange(pdPhys, frame->ecx, SizeOf(HxpFloorInfo), 1) <> 0 Then
            Dim fInfo As HxpFloorInfo
            fInfo.FloorIdx     = CUInt(fSlot)
            fInfo.Mounted      = CUInt(Floors(fSlot).Mounted)
            fInfo.PartType     = CUInt(Floors(fSlot).PartType)
            fInfo.FsVersion    = CUInt(Floors(fSlot).FsVersion)
            fInfo.StartLba     = Floors(fSlot).StartLba
            fInfo.TotalSectors = Floors(fSlot).TotalSectors
            fInfo.UsedSectors  = Floors(fSlot).UsedSectors
            fInfo.DirChecksum  = Floors(fSlot).DirChecksum
            MemCopyBytes(@fInfo.NameBuf(0), @Floors(fSlot).FloorName(0), 16)
            If CopyToUser(frame->ecx, Cast(UByte Ptr, @fInfo), SizeOf(HxpFloorInfo), pdPhys) <> 0 Then
                frame->eax = 0
            End If
        End If
    ElseIf sysNum = SYS_BLIT_TRUECOLOR Then
        frame->eax = &hFFFFFFFF
        Dim reqCells As UInteger = frame->ecx
        Dim activeCells As UInteger = CUInt(ConCols) * CUInt(ConRows)
        If reqCells > 0 And reqCells <= activeCells Then
            Dim totalBytes As UInteger = reqCells * 12
            If ValidateUserRange(pdPhys, frame->ebx, totalBytes, 0) <> 0 Then
                If HiResActive <> 0 Then
                    If tid = FocusedTask And TaskMgrOpen = 0 Then
                        Dim tcCurR As UByte = IIf((frame->edx And 1) <> 0, 255, Tasks(tid).VConRow)
                        HiRes_BlitTrueColor(Cast(HxpTermCell Ptr, frame->ebx), CInt(ConCols), CInt(ConRows), tcCurR, Tasks(tid).VConCol)
                    End If
                    frame->eax = 0
                ElseIf Tasks(tid).VConBuf <> 0 Then
                    ' Quantize 24-bit TrueColor cells to 16-color VGA in CONSOLE=TEXT
                    Dim vbuf As UShort Ptr = Tasks(tid).VConBuf
                    Dim rawPtr As UByte Ptr = Cast(UByte Ptr, frame->ebx)
                    For k As UInteger = 0 To reqCells - 1
                        Dim off As UInteger = k * 12
                        Dim ch As UByte = rawPtr[off]
                        Dim fl As UByte = rawPtr[off + 1]
                        Dim fgRgb As UInteger = *Cast(UInteger Ptr, rawPtr + off + 4)
                        Dim bgRgb As UInteger = *Cast(UInteger Ptr, rawPtr + off + 8)
                        Dim fg4 As UByte = HiRes_NearestVga16(fgRgb)
                        Dim bg4 As UByte = HiRes_NearestVga16(bgRgb) And &h07
                        If (fl And &h08) <> 0 Then
                            Dim sw As UByte = fg4 And &h07
                            fg4 = bg4
                            bg4 = sw
                        End If
                        vbuf[k] = (Cast(UShort, MAKE_COLOR(fg4, bg4)) Shl 8) Or ch
                    Next
                    If tid = FocusedTask And TaskMgrOpen = 0 Then Vga_BlitTask(tid)
                    frame->eax = 0
                End If
            End If
        End If
    ElseIf sysNum = SYS_FILE_OPEN Then
        Dim kPath(0 To SYS_MAX_PATH_LEN - 1) As UByte
        Dim fMode As UByte = CUByte(frame->ecx And &hFF)
        Dim preBytes As UInteger = frame->edx
        frame->eax = &hFFFFFFFF
        If CopyUserString(@kPath(0), frame->ebx, SYS_MAX_PATH_LEN, pdPhys) >= 0 Then
            Dim rId As Integer = -1
            Dim fName(0 To 31) As UByte
            If HouseFS_ParsePath(@kPath(0), rId, @fName(0)) <> 0 And fName(0) <> 0 Then
                Dim permMask As UInteger = CUInt(1) Shl CUInt(rId)
                If (Tasks(tid).RoomPermissions And permMask) <> 0 Then
                    Dim fd As Integer = HouseFS_StreamOpen(rId, @fName(0), fMode, preBytes, tid)
                    If fd >= 0 Then frame->eax = CUInt(fd)
                End If
            End If
        End If
    ElseIf sysNum = SYS_FILE_READ Then
        Dim fd As Integer = CInt(frame->ebx)
        Dim dstPtr As UInteger = frame->ecx
        Dim reqLen As UInteger = frame->edx
        frame->eax = &hFFFFFFFF
        If HouseFS_IsOwner(fd, tid) <> 0 And ValidateUserRange(pdPhys, dstPtr, reqLen, 1) <> 0 Then
            Dim totalRead As UInteger = 0
            Dim hadErr As Integer = 0
            While totalRead < reqLen
                Dim chunk As UInteger = reqLen - totalRead
                If chunk > 4096 Then chunk = 4096
                Dim n As Integer = HouseFS_StreamRead(fd, @FileIoBuf(0), chunk)
                If n < 0 Then
                    hadErr = 1
                    Exit While
                ElseIf n = 0 Then
                    Exit While
                End If
                If CopyToUser(dstPtr + totalRead, @FileIoBuf(0), CUInt(n), pdPhys) = 0 Then
                    hadErr = 1
                    Exit While
                End If
                totalRead += CUInt(n)
                If CUInt(n) < chunk Then Exit While
            Wend
            If hadErr = 0 Or totalRead > 0 Then frame->eax = totalRead
        End If
    ElseIf sysNum = SYS_FILE_WRITE Then
        Dim fd As Integer = CInt(frame->ebx)
        Dim srcPtr As UInteger = frame->ecx
        Dim reqLen As UInteger = frame->edx
        frame->eax = &hFFFFFFFF
        If HouseFS_IsOwner(fd, tid) <> 0 And ValidateUserRange(pdPhys, srcPtr, reqLen, 0) <> 0 Then
            Dim totalW As UInteger = 0
            Dim hadErr As Integer = 0
            While totalW < reqLen
                Dim chunk As UInteger = reqLen - totalW
                If chunk > 4096 Then chunk = 4096
                If CopyFromUser(@FileIoBuf(0), srcPtr + totalW, chunk, pdPhys) = 0 Then
                    hadErr = 1
                    Exit While
                End If
                Dim n As Integer = HouseFS_StreamWrite(fd, @FileIoBuf(0), chunk)
                If n <> CInt(chunk) Then
                    hadErr = 1
                    Exit While
                End If
                totalW += CUInt(n)
            Wend
            If hadErr = 0 Then frame->eax = totalW
        End If
    ElseIf sysNum = SYS_FILE_SEEK Then
        Dim fd As Integer = CInt(frame->ebx)
        frame->eax = &hFFFFFFFF
        If HouseFS_IsOwner(fd, tid) <> 0 Then
            Dim newPos As Integer = HouseFS_StreamSeek(fd, CInt(frame->ecx), frame->edx)
            If newPos >= 0 Then frame->eax = CUInt(newPos)
        End If
    ElseIf sysNum = SYS_FILE_CLOSE Then
        Dim fd As Integer = CInt(frame->ebx)
        frame->eax = &hFFFFFFFF
        If HouseFS_IsOwner(fd, tid) <> 0 Then
            If HouseFS_StreamClose(fd) = 0 Then frame->eax = 0
        End If
    ElseIf sysNum = SYS_GET_MOUSE Then
        frame->eax = &hFFFFFFFF
        If ValidateUserRange(pdPhys, frame->ebx, SizeOf(HxpMouseState), 1) <> 0 Then
            Dim ms As HxpMouseState
            ms.X       = MouseCellX
            ms.Y       = MouseCellY
            ms.DX      = MouseDX
            ms.DY      = MouseDY
            ms.Buttons = MouseButtons
            ms.Wheel   = 0
            MouseDX = 0
            MouseDY = 0
            If CopyToUser(frame->ebx, Cast(UByte Ptr, @ms), SizeOf(HxpMouseState), pdPhys) <> 0 Then
                frame->eax = CUInt(MousePresent)
            End If
        End If
    ElseIf sysNum = SYS_AUDIO_WRITE Then
        frame->eax = &hFFFFFFFF
        Dim pcmLen As UInteger = frame->ecx
        If AudioPresent <> 0 AndAlso AudioCur.WritePcmFn <> 0 Then
            If pcmLen = 0 Then
                frame->eax = 0
            ElseIf pcmLen <= 4096 AndAlso CopyFromUser(@FileIoBuf(0), frame->ebx, pcmLen, pdPhys) <> 0 Then
                Dim fnWr As Function cdecl (ByVal p As UByte Ptr, ByVal l As UInteger, ByVal fmt As UInteger) As Integer
                fnWr = Cast(Any Ptr, AudioCur.WritePcmFn)
                Dim qn As Integer = fnWr(@FileIoBuf(0), pcmLen, frame->edx)
                If qn >= 0 Then frame->eax = CUInt(qn)
            End If
        End If
    ElseIf sysNum = SYS_AUDIO_STOP Then
        frame->eax = &hFFFFFFFF
        If AudioPresent <> 0 AndAlso AudioCur.StopFn <> 0 Then
            Dim fnStp As Sub cdecl ()
            fnStp = Cast(Any Ptr, AudioCur.StopFn)
            fnStp()
            frame->eax = 0
        End If
    ElseIf sysNum = SYS_AUDIO_FM Then
        frame->eax = &hFFFFFFFF
        If AudioPresent <> 0 AndAlso AudioCur.FmWriteFn <> 0 Then
            Dim fnFm As Sub cdecl (ByVal reg As UInteger, ByVal value As UByte)
            fnFm = Cast(Any Ptr, AudioCur.FmWriteFn)
            fnFm(frame->ebx And &h1FF, CUByte(frame->ecx And &hFF))
            frame->eax = 0
        End If
    ElseIf sysNum = SYS_AUDIO_STATUS Then
        If AudioPresent <> 0 AndAlso AudioCur.StatusFn <> 0 Then
            Dim fnSt As Function cdecl () As UInteger
            fnSt = Cast(Any Ptr, AudioCur.StatusFn)
            frame->eax = fnSt()
        Else
            frame->eax = 0
        End If
    ElseIf sysNum = SYS_GFX_SET_MODE Then
        frame->eax = CUInt(Gfx_SetMode(tid, frame->ebx))
    ElseIf sysNum = SYS_GFX_BLIT Then
        frame->eax = CUInt(Gfx_Blit(tid, frame->ebx, frame->ecx, pdPhys))
    ElseIf sysNum = SYS_GFX_PALETTE Then
        frame->eax = CUInt(Gfx_SetPalette(tid, frame->ebx, frame->ecx, frame->edx, pdPhys))
    ElseIf sysNum = SYS_GET_SCANCODE Then
        frame->eax = CUInt(Task_PopScancode(tid))
    Else
        frame->eax = &hFFFFFFFF
    End If

    Return Cast(UInteger, frame)
End Function

' ============================================================================
' Milestone 4 Interactive Test Commands (Main> Task 0)
' ============================================================================
Sub Cmd_Disk()
    If AtaPresent = 0 And FloppyFloor0 = 0 Then
        VCon_PrintLine(0, @"ATA PIO Primary Master: NOT DETECTED")
        Exit Sub
    End If

    If AtaPresent <> 0 Then
        VCon_Print(0, @"IDE/ATA PIO Master: ")
        VCon_Print(0, Cast(ZString Ptr, @AtaModel(0)))
        VCon_Print(0, @" | ")
        VCon_PrintUInt(0, AtaTotalSectors \ 2)
        VCon_Print(0, @" KB (")
        VCon_PrintUInt(0, AtaTotalSectors)
        VCon_PrintLine(0, @" sectors)")
    Else
        VCon_Print(0, @"Live Boot RAM-Disk: ")
        VCon_PrintUInt(0, RamdiskSecs \ 2)
        VCon_Print(0, @" KB (")
        VCon_PrintUInt(0, RamdiskSecs)
        VCon_PrintLine(0, @" sectors)")
    End If

    VCon_PrintLine(0, @"FLOOR  PART  START_LBA  SECTORS  SIZE_KB  USED_SEC  STATUS")
    For f As Integer = 0 To NUM_FLOORS - 1
        VCon_PrintUInt(0, CUInt(f + 1))
        VCon_Print(0, @"      ")
        VCon_PrintHex(0, CUInt(Floors(f).PartType))
        VCon_Print(0, @" ")
        VCon_PrintUInt(0, Floors(f).StartLba)
        VCon_Print(0, @"      ")
        VCon_PrintUInt(0, Floors(f).TotalSectors)
        VCon_Print(0, @"    ")
        VCon_PrintUInt(0, Floors(f).TotalSectors \ 2)
        VCon_Print(0, @"     ")
        VCon_PrintUInt(0, Floors(f).UsedSectors)
        VCon_Print(0, @"        ")
        If Floors(f).Mounted <> 0 Then
            VCon_Print(0, Cast(ZString Ptr, @Floors(f).FloorName(0)))
            If Floors(f).FsVersion >= 2 Then VCon_PrintLine(0, @" [v1.1 CRC]") Else VCon_PrintLine(0, @" [v1.0]")
        Else
            VCon_PrintLine(0, @"UNMOUNTED")
        End If
    Next

    VCon_PrintLine(0, @"GARAGE: Attached IDE Drives:")
    For d As Integer = 0 To MAX_IDE_DRIVES - 1
        If IdeDrives(d).Present <> 0 Then
            VCon_Print(0, @"  ")
            VCon_PutChar(0, IdeDrives(d).Letter)
            VCon_Print(0, @": ")
            VCon_Print(0, Cast(ZString Ptr, @IdeDrives(d).Model(0)))
            VCon_Print(0, @" (")
            VCon_PrintUInt(0, IdeDrives(d).TotalSectors \ 2)
            VCon_Print(0, @" KB)")
            If d = 0 Then VCon_Print(0, @" [BOOT HOUSE]")
            VCon_NewLine(0)
        End If
    Next
End Sub

Sub Cmd_LookDrive(ByVal driveLetter As UByte)
    Dim uLetter As UByte = driveLetter
    If uLetter >= 97 And uLetter <= 122 Then uLetter -= 32
    If uLetter = 85 Then
        Dim uSecs As UInteger = Usb_GetInfo(1)
        If UsbPresent = 0 Or uSecs = 0 Then
            VCon_PrintLine(0, @"GARAGE: Drive U: (USB Mass Storage) not detected.")
            Exit Sub
        End If
        VCon_Print(0, @"GARAGE: Drive U: USB Mass Storage | ")
        VCon_PrintUInt(0, uSecs \ 2)
        VCon_Print(0, @" KB (")
        VCon_PrintUInt(0, uSecs)
        VCon_PrintLine(0, @" sec)")
        If Usb_ReadSector(0, @SectorBuf(0)) = 0 Then
            VCon_PrintLine(0, @"  [ERR] Failed reading USB sector 0 (MBR).")
            Exit Sub
        End If
        If SectorBuf(510) <> &h55 Or SectorBuf(511) <> &hAA Then
            VCon_PrintLine(0, @"  Status: Blank / Unformatted (no MBR signature 0x55AA).")
            Exit Sub
        End If
        Dim uParts(0 To 3) As MbrPartEntry
        MemCopyBytes(Cast(UByte Ptr, @uParts(0)), @SectorBuf(446), 64)
        For p As Integer = 0 To 3
            If uParts(p).SectorCount > 0 Then
                VCon_Print(0, @"  Part ") : VCon_PrintUInt(0, CUInt(p + 1))
                VCon_Print(0, @": Type=") : VCon_PrintHex(0, CUInt(uParts(p).PartType))
                VCon_Print(0, @" LBA=") : VCon_PrintUInt(0, uParts(p).StartLba)
                VCon_Print(0, @" Size=") : VCon_PrintUInt(0, uParts(p).SectorCount \ 2)
                VCon_PrintLine(0, @" KB")
            End If
        Next
        Exit Sub
    End If
    Dim slot As Integer = -1
    For d As Integer = 0 To MAX_IDE_DRIVES - 1
        If IdeDrives(d).Letter = uLetter Then
            slot = d
            Exit For
        End If
    Next
    If slot < 0 Or IdeDrives(slot).Present = 0 Then
        VCon_Print(0, @"GARAGE: Drive ")
        VCon_PutChar(0, uLetter)
        VCon_PrintLine(0, @": not detected.")
        Exit Sub
    End If

    VCon_Print(0, @"GARAGE: Drive ")
    VCon_PutChar(0, uLetter)
    VCon_Print(0, @": ")
    VCon_Print(0, Cast(ZString Ptr, @IdeDrives(slot).Model(0)))
    VCon_Print(0, @" | ")
    VCon_PrintUInt(0, IdeDrives(slot).TotalSectors \ 2)
    VCon_Print(0, @" KB (")
    VCon_PrintUInt(0, IdeDrives(slot).TotalSectors)
    VCon_PrintLine(0, @" sec)")

    If Ata_ReadDriveSector(slot, 0, @SectorBuf(0)) = 0 Then
        VCon_PrintLine(0, @"  [ERR] Failed reading sector 0 (MBR).")
        Exit Sub
    End If
    If SectorBuf(510) <> &h55 Or SectorBuf(511) <> &hAA Then
        VCon_PrintLine(0, @"  Status: Blank / Unformatted (no MBR signature 0x55AA).")
        Exit Sub
    End If

    Dim mbrParts(0 To 3) As MbrPartEntry
    MemCopyBytes(Cast(UByte Ptr, @mbrParts(0)), @SectorBuf(446), 64)
    Dim hfsCount As Integer = 0
    For p As Integer = 0 To 3
        If mbrParts(p).SectorCount > 0 Then
            VCon_Print(0, @"  Part ")
            VCon_PrintUInt(0, CUInt(p + 1))
            VCon_Print(0, @": Type=")
            VCon_PrintHex(0, CUInt(mbrParts(p).PartType))
            VCon_Print(0, @" LBA=")
            VCon_PrintUInt(0, mbrParts(p).StartLba)
            VCon_Print(0, @" Size=")
            VCon_PrintUInt(0, mbrParts(p).SectorCount \ 2)
            VCon_Print(0, @" KB")
            If mbrParts(p).PartType >= &h48 And mbrParts(p).PartType <= &h4B Then
                VCon_Print(0, @" [HouseFS Floor]")
                hfsCount += 1
            End If
            VCon_NewLine(0)
        End If
    Next
    If hfsCount = 0 Then
        VCon_PrintLine(0, @"  Status: MBR present, no HouseFS Floors (0x48-0x4B) found.")
    End If
End Sub

Sub Cmd_Drivers()
    VCon_Print(0, @"Blueprint (DRAWER:BLUEPRNT.TXT): ")
    If BlueprintLoaded = 0 Then
        VCon_PrintLine(0, @"NOT FOUND (using safe defaults)")
    Else
        VCon_PrintLine(0, @"LOADED")
    End If
    VCon_Print(0, @"  HOUSE_NAME=")
    VCon_Print(0, Cast(ZString Ptr, @HouseName(0)))
    VCon_Print(0, @" | PATIO=")
    If PatioEnabled <> 0 Then VCon_Print(0, @"ON") Else VCon_Print(0, @"OFF")
    VCon_Print(0, @" | MAILBOX=")
    If MailboxEnabled <> 0 Then VCon_PrintLine(0, @"ON") Else VCon_PrintLine(0, @"OFF")

    VCon_Print(0, @"  PS/2 Mouse: present=")
    VCon_PrintUInt(0, CUInt(MousePresent))
    VCon_Print(0, @" | irq12=")
    VCon_PrintUInt(0, MouseIrqCount)
    VCon_Print(0, @" | cfg=0x")
    VCon_PrintHexByte(0, MouseDbgCfg)
    VCon_Print(0, @" | f6=0x")
    VCon_PrintHexByte(0, MouseDbgF6)
    VCon_Print(0, @" | f4=0x")
    VCon_PrintHexByte(0, MouseDbgF4)
    VCon_Print(0, @" | last=0x")
    VCon_PrintHexByte(0, MouseLastRaw)
    VCon_NewLine(0)

    If DrvCount = 0 Then
        VCon_PrintLine(0, @"  Allow-Listed .DRV Modules: (none configured)")
        Exit Sub
    End If
    VCon_PrintLine(0, @"  Allow-Listed .DRV Modules (ABI v1):")
    For d As Integer = 0 To DrvCount - 1
        VCon_Print(0, @"    DRAWER:")
        VCon_Print(0, Cast(ZString Ptr, @DrvList(d).NameBuf(0)))
        VCon_Print(0, @" -> ")
        If DrvList(d).Status = DRV_ST_LOADED Then
            VCon_Print(0, @"LOADED @")
            VCon_PrintHex(0, DrvList(d).LoadBase)
            VCon_Print(0, @" (")
            VCon_PrintUInt(0, DrvList(d).CodeSize)
            VCon_PrintLine(0, @" B)")
        ElseIf DrvList(d).Status = DRV_ST_NO_HW Then
            VCon_PrintLine(0, @"NO_HW (rolled back)")
        ElseIf DrvList(d).Status = DRV_ST_OK Then
            VCon_Print(0, @"VERIFIED (")
            VCon_PrintUInt(0, DrvList(d).CodeSize)
            VCon_PrintLine(0, @" B)")
        ElseIf DrvList(d).Status = DRV_ST_MISSING Then
            VCon_PrintLine(0, @"MISSING (skipped)")
        Else
            VCon_PrintLine(0, @"BAD_ABI (rolled back)")
        End If
    Next
End Sub

Sub VCon_PrintHexByte(ByVal taskId As Integer, ByVal b As UByte)
    Dim hi As UByte = (b Shr 4) And &h0F
    Dim lo As UByte = b And &h0F
    If hi < 10 Then VCon_PutChar(taskId, hi + 48) Else VCon_PutChar(taskId, hi - 10 + 65)
    If lo < 10 Then VCon_PutChar(taskId, lo + 48) Else VCon_PutChar(taskId, lo - 10 + 65)
End Sub

Sub VCon_PrintHexWord(ByVal taskId As Integer, ByVal w As UShort)
    VCon_PrintHexByte(taskId, CUByte((w Shr 8) And &hFF))
    VCon_PrintHexByte(taskId, CUByte(w And &hFF))
End Sub

Sub Cmd_Pci()
    If PciCount = 0 Then
        VCon_PrintLine(0, @"PCI Bus: No devices detected (ISA-only system or no PCI host).")
        Exit Sub
    End If
    VCon_PrintLine(0, @"BUS:DEV.FN  VID :DID   CLS:SUB  IRQ  BAR0        NOTE")
    For i As Integer = 0 To PciCount - 1
        VCon_PrintHexByte(0, PciDevs(i).Bus)
        VCon_PutChar(0, 58)
        VCon_PrintHexByte(0, PciDevs(i).Dev)
        VCon_PutChar(0, 46)
        VCon_PrintUInt(0, CUInt(PciDevs(i).Func))
        VCon_Print(0, @"    ")
        VCon_PrintHexWord(0, PciDevs(i).VendorId)
        VCon_PutChar(0, 58)
        VCon_PrintHexWord(0, PciDevs(i).DeviceId)
        VCon_Print(0, @"  ")
        VCon_PrintHexByte(0, PciDevs(i).ClassCode)
        VCon_PutChar(0, 58)
        VCon_PrintHexByte(0, PciDevs(i).SubClass)
        VCon_Print(0, @"    ")
        VCon_PrintUInt(0, CUInt(PciDevs(i).IrqLine))
        If PciDevs(i).IrqLine < 10 Then VCon_Print(0, @"    ") Else VCon_Print(0, @"   ")
        VCon_PrintHex(0, PciDevs(i).Bar0)
        VCon_Print(0, @"  ")
        If PciDevs(i).VendorId = &h10EC And PciDevs(i).DeviceId = &h8139 Then
            VCon_PrintLine(0, @"Realtek RTL8139 NIC")
        ElseIf PciDevs(i).VendorId = &h10EC And PciDevs(i).DeviceId = &h8029 Then
            VCon_PrintLine(0, @"Realtek RTL8029 (NE2K PCI)")
        ElseIf PciDevs(i).VendorId = &h8086 And PciDevs(i).DeviceId = &h100E Then
            VCon_PrintLine(0, @"Intel E1000 NIC")
        ElseIf PciDevs(i).VendorId = &h8086 And (PciDevs(i).DeviceId = &h1502 Or PciDevs(i).DeviceId = &h1503 Or PciDevs(i).DeviceId = &h10D3) Then
            VCon_PrintLine(0, @"Intel E1000E NIC")
        ElseIf PciDevs(i).ClassCode = &h04 And PciDevs(i).SubClass = &h03 Then
            VCon_PrintLine(0, @"Intel HD Audio")
        ElseIf PciDevs(i).ClassCode = &h02 Then
            VCon_PrintLine(0, @"Network Controller")
        ElseIf PciDevs(i).ClassCode = &h01 Then
            VCon_PrintLine(0, @"Storage Controller")
        ElseIf PciDevs(i).ClassCode = &h03 Then
            VCon_PrintLine(0, @"Display Controller")
        ElseIf PciDevs(i).ClassCode = &h0C And PciDevs(i).SubClass = &h03 And PciDevs(i).ProgIf = &h00 Then
            VCon_PrintLine(0, @"UHCI USB 1.1 Controller")
        ElseIf PciDevs(i).ClassCode = &h06 Then
            VCon_PrintLine(0, @"PCI Bridge")
        Else
            VCon_NewLine(0)
        End If
    Next
End Sub

Sub Bp_AppendStr(ByVal dst As UByte Ptr, ByRef posIdx As Integer, ByVal maxLen As Integer, ByVal s As ZString Ptr)
    Dim sp As UByte Ptr = Cast(UByte Ptr, s)
    Dim i As Integer = 0
    While sp[i] <> 0 And posIdx < maxLen
        dst[posIdx] = sp[i]
        posIdx += 1
        i += 1
    Wend
End Sub

Function Blueprint_SaveNetConfig() As Integer
    Dim oldLen As Integer = HouseFS_ReadFile(ROOM_DRAWER, Cast(UByte Ptr, @"BLUEPRNT.TXT"), @FileIoBuf(0), 4095)
    If oldLen < 0 Then oldLen = 0

    Dim outBuf(0 To 4095) As UByte
    Dim outPos As Integer = 0
    Dim lineStart As Integer = 0

    If oldLen > 0 Then
        For posIdx As Integer = 0 To oldLen
            If posIdx = oldLen Or FileIoBuf(posIdx) = 10 Then
                Dim lLen As Integer = posIdx - lineStart
                If lLen > 0 Then
                    Dim lineTmp(0 To 95) As UByte
                    Dim cLen As Integer = lLen
                    If cLen > 95 Then cLen = 95
                    For k As Integer = 0 To cLen - 1 : lineTmp(k) = FileIoBuf(lineStart + k) : Next
                    lineTmp(cLen) = 0
                    Dim sIdx As Integer = 0
                    While lineTmp(sIdx) = 32 Or lineTmp(sIdx) = 9 : sIdx += 1 : Wend
                    Dim lp As UByte Ptr = @lineTmp(sIdx)
                    If StrStartsWithI(lp, @"NET_MODE=") = 0 And _
                       StrStartsWithI(lp, @"NET_IP=") = 0 And _
                       StrStartsWithI(lp, @"NET_MASK=") = 0 And _
                       StrStartsWithI(lp, @"NET_GW=") = 0 And _
                       StrStartsWithI(lp, @"NET_DNS=") = 0 Then
                        For k As Integer = 0 To lLen - 1
                            If outPos < 3800 Then
                                outBuf(outPos) = FileIoBuf(lineStart + k)
                                outPos += 1
                            End If
                        Next
                        If outPos < 3800 Then outBuf(outPos) = 10 : outPos += 1
                    End If
                End If
                lineStart = posIdx + 1
            End If
        Next
    End If

    Dim ipStr(0 To 19) As UByte
    If NetModeDhcp <> 0 Then
        Bp_AppendStr(@outBuf(0), outPos, 4090, @"NET_MODE=DHCP")
        outBuf(outPos) = 10 : outPos += 1
    Else
        Bp_AppendStr(@outBuf(0), outPos, 4090, @"NET_MODE=STATIC")
        outBuf(outPos) = 10 : outPos += 1
    End If

    Bp_AppendStr(@outBuf(0), outPos, 4090, @"NET_IP=")
    Net_FormatIp(NetIp, @ipStr(0))
    Bp_AppendStr(@outBuf(0), outPos, 4090, Cast(ZString Ptr, @ipStr(0)))
    outBuf(outPos) = 10 : outPos += 1

    Bp_AppendStr(@outBuf(0), outPos, 4090, @"NET_MASK=")
    Net_FormatIp(NetMask, @ipStr(0))
    Bp_AppendStr(@outBuf(0), outPos, 4090, Cast(ZString Ptr, @ipStr(0)))
    outBuf(outPos) = 10 : outPos += 1

    Bp_AppendStr(@outBuf(0), outPos, 4090, @"NET_GW=")
    Net_FormatIp(NetGateway, @ipStr(0))
    Bp_AppendStr(@outBuf(0), outPos, 4090, Cast(ZString Ptr, @ipStr(0)))
    outBuf(outPos) = 10 : outPos += 1

    Bp_AppendStr(@outBuf(0), outPos, 4090, @"NET_DNS=")
    Net_FormatIp(NetDns, @ipStr(0))
    Bp_AppendStr(@outBuf(0), outPos, 4090, Cast(ZString Ptr, @ipStr(0)))
    outBuf(outPos) = 10 : outPos += 1

    Return HouseFS_WriteFile(ROOM_DRAWER, Cast(UByte Ptr, @"BLUEPRNT.TXT"), @outBuf(0), CUInt(outPos))
End Function

Sub Cmd_Net(ByVal argPtr As UByte Ptr)
    If NicPresent = 0 Then
        VCon_PrintLine(0, @"NIC: None active. Check 'PCI' and 'DRIVERS' (DRAWER:BLUEPRNT.TXT).")
        Exit Sub
    End If

    If argPtr <> 0 AndAlso StrEqualsI(argPtr, @"dhcp") <> 0 Then
        VCon_PrintLine(0, @"DHCP: Requesting IPv4 lease (Esc/Ctrl+C to abort)...")
        If Dhcp_Request() <> 0 Then
            Blueprint_SaveNetConfig()
            VCon_Print(0, @"DHCP OK: IP=")
            Net_PrintIp(0, NetIp)
            VCon_Print(0, @" MASK=")
            Net_PrintIp(0, NetMask)
            VCon_Print(0, @" GW=")
            Net_PrintIp(0, NetGateway)
            VCon_Print(0, @" DNS=")
            Net_PrintIp(0, NetDns)
            VCon_PrintLine(0, @" (saved)")
        Else
            VCon_PrintLine(0, @"DHCP: Timed out (keeping current IPv4 config).")
        End If
        Exit Sub
    End If

    If argPtr <> 0 AndAlso StrStartsWithI(argPtr, @"dns ") <> 0 Then
        Dim dp As UByte Ptr = argPtr + 4
        While dp[0] = 32 Or dp[0] = 9 : dp += 1 : Wend
        Dim newDns As UInteger = 0
        If Net_ParseIp(dp, newDns) = 0 Then
            VCon_PrintLine(0, @"Usage: NET DNS <a.b.c.d>  (e.g. NET DNS 1.1.1.1)")
            Exit Sub
        End If
        NetDns = newDns
        Blueprint_SaveNetConfig()
        VCon_Print(0, @"DNS updated to ")
        Net_PrintIp(0, NetDns)
        VCon_PrintLine(0, @" (saved to DRAWER:BLUEPRNT.TXT)")
        Exit Sub
    End If

    If argPtr <> 0 AndAlso StrStartsWithI(argPtr, @"ip ") <> 0 Then
        Dim p As UByte Ptr = argPtr + 3
        Dim vals(0 To 3) As UInteger
        Dim cnt As Integer = 0
        While p[0] <> 0 And cnt < 4
            While p[0] = 32 Or p[0] = 9 : p += 1 : Wend
            If p[0] = 0 Then Exit While
            If Net_ParseIp(p, vals(cnt)) = 0 Then
                VCon_PrintLine(0, @"Usage: NET IP <ip> [mask] [gw] [dns]")
                Exit Sub
            End If
            cnt += 1
            While p[0] <> 0 And p[0] <> 32 And p[0] <> 9 : p += 1 : Wend
        Wend
        If cnt = 0 Then
            VCon_PrintLine(0, @"Usage: NET IP <ip> [mask] [gw] [dns]")
            Exit Sub
        End If
        NetIp = vals(0)
        If cnt >= 2 Then NetMask = vals(1)
        If cnt >= 3 Then NetGateway = vals(2)
        If cnt >= 4 Then NetDns = vals(3)
        NetModeDhcp = 0
        Arp_Clear()
        Blueprint_SaveNetConfig()
        VCon_Print(0, @"Static IPv4 set: IP=")
        Net_PrintIp(0, NetIp)
        VCon_Print(0, @" MASK=")
        Net_PrintIp(0, NetMask)
        VCon_Print(0, @" GW=")
        Net_PrintIp(0, NetGateway)
        VCon_Print(0, @" DNS=")
        Net_PrintIp(0, NetDns)
        VCon_PrintLine(0, @" (saved)")
        Exit Sub
    End If

    If argPtr <> 0 AndAlso StrEqualsI(argPtr, @"test") <> 0 Then
        ' Send a 60-byte raw Ethernet broadcast test frame (EtherType 0x88B5 Local Exp)
        For i As Integer = 0 To 5 : NetFrameBuf(i) = &hFF : Next
        For i As Integer = 0 To 5 : NetFrameBuf(6 + i) = NicCur.Mac(i) : Next
        NetFrameBuf(12) = &h88 : NetFrameBuf(13) = &hB5
        Dim msg As UByte Ptr = Cast(UByte Ptr, @"HOME-M8A-RAW-FRAME-TEST")
        For i As Integer = 14 To 59 : NetFrameBuf(i) = 0 : Next
        MemCopyBytes(@NetFrameBuf(14), msg, 23)
        Dim sRes As Integer = Nic_SendFrame(@NetFrameBuf(0), 60)
        If sRes >= 0 Then
            VCon_PrintLine(0, @"TX OK: Sent 60-byte raw Ethernet broadcast frame (0x88B5).")
        Else
            VCon_PrintLine(0, @"TX FAILED.")
        End If
        Exit Sub
    End If

    If argPtr <> 0 AndAlso StrEqualsI(argPtr, @"poll") <> 0 Then
        Dim rLen As Integer = Nic_PollFrame(@NetFrameBuf(0), NIC_MAX_FRAME)
        If rLen > 0 Then
            VCon_Print(0, @"RX OK: ")
            VCon_PrintUInt(0, CUInt(rLen))
            VCon_Print(0, @" B | EtherType=0x")
            VCon_PrintHexByte(0, NetFrameBuf(12))
            VCon_PrintHexByte(0, NetFrameBuf(13))
            VCon_NewLine(0)
        Else
            VCon_PrintLine(0, @"RX: No pending frames.")
        End If
        Exit Sub
    End If

    VCon_Print(0, @"Active NIC: ")
    VCon_Print(0, Cast(ZString Ptr, @NicCur.NameBuf(0)))
    VCon_Print(0, @" | MAC=")
    For m As Integer = 0 To 5
        VCon_PrintHexByte(0, NicCur.Mac(m))
        If m < 5 Then VCon_PutChar(0, 58)
    Next
    VCon_Print(0, @" | IRQ=")
    VCon_PrintUInt(0, CUInt(NicCur.IrqLine))
    VCon_NewLine(0)
    VCon_Print(0, @"Counters: TX=")
    VCon_PrintUInt(0, NicTxPackets)
    VCon_Print(0, @" | RX=")
    VCon_PrintUInt(0, NicRxPackets)
    VCon_Print(0, @" | Mode=")
    If NetModeDhcp <> 0 Then VCon_PrintLine(0, @"DHCP") Else VCon_PrintLine(0, @"STATIC")
    VCon_Print(0, @"IPv4: ")
    Net_PrintIp(0, NetIp)
    VCon_Print(0, @" | MASK=")
    Net_PrintIp(0, NetMask)
    VCon_Print(0, @" | GW=")
    Net_PrintIp(0, NetGateway)
    VCon_Print(0, @" | DNS=")
    Net_PrintIp(0, NetDns)
    VCon_NewLine(0)
    VCon_PrintLine(0, @"Usage: NET [DHCP | IP <ip> [mask] [gw] [dns] | DNS <ip> | TEST | POLL]")
End Sub

Sub Cmd_Usb(ByVal argPtr As UByte Ptr)
    If UsbPresent = 0 Then
        VCon_PrintLine(0, @"USB: No active controller (check 'PCI' and 'DRIVERS').")
        Exit Sub
    End If
    If argPtr <> 0 AndAlso StrStartsWithI(argPtr, @"read ") <> 0 Then
        Dim p As UByte Ptr = argPtr + 5
        While p[0] = 32 Or p[0] = 9 : p += 1 : Wend
        Dim lba As UInteger = 0
        While p[0] >= 48 And p[0] <= 57
            lba = (lba * 10) + CUInt(p[0] - 48)
            p += 1
        Wend
        If Usb_ReadSector(lba, @SectorBuf(0)) = 0 Then
            VCon_PrintLine(0, @"USB READ: Failed (no USB drive or LBA out of range).")
            Exit Sub
        End If
        VCon_Print(0, @"USB Sector ") : VCon_PrintUInt(0, lba) : VCon_PrintLine(0, @" (first 64 B):")
        For row As Integer = 0 To 3
            VCon_Print(0, @"  ")
            For b As Integer = 0 To 15
                VCon_PrintHexByte(0, SectorBuf((row * 16) + b))
                VCon_PutChar(0, 32)
            Next
            For b As Integer = 0 To 15
                Dim ch As UByte = SectorBuf((row * 16) + b)
                If ch >= 32 And ch <= 126 Then VCon_PutChar(0, ch) Else VCon_PutChar(0, 46)
            Next
            VCon_NewLine(0)
        Next
        Exit Sub
    End If
    Dim st As UInteger = Usb_GetInfo(0)
    Dim uSecs As UInteger = Usb_GetInfo(1)
    VCon_Print(0, @"USB: ") : VCon_Print(0, Cast(ZString Ptr, @UsbCur.NameBuf(0)))
    VCon_Print(0, @" @0x") : VCon_PrintHexWord(0, CUShort((st Shr 16) And &hFFFF))
    VCon_Print(0, @" | Devs=") : VCon_PrintUInt(0, (st Shr 8) And &hFF)
    VCon_Print(0, @" | KBD=") : If (st And 2) <> 0 Then VCon_Print(0, @"YES") Else VCon_Print(0, @"NO")
    VCon_Print(0, @" | MOUSE=") : If (st And 4) <> 0 Then VCon_Print(0, @"YES") Else VCon_Print(0, @"NO")
    VCon_Print(0, @" | MSC=")
    If (st And 8) <> 0 Then
        VCon_PrintUInt(0, uSecs \ 2)
        VCon_PrintLine(0, @" KB (LOOK U:)")
    Else
        VCon_PrintLine(0, @"NO")
    End If
End Sub

Sub Cmd_Rooms()
    VCon_PrintLine(0, @"ROOM       FLOOR     POLICY")
    VCon_PrintLine(0, @"UTILITY:   Basement  Read-Only, Executable (core system programs)")
    VCon_PrintLine(0, @"BASEMENT:  Basement  Hidden, Read/Write, Executable (logs/tools)")
    VCon_PrintLine(0, @"SHELF:     Living    Read/Write, Executable (projects & personal)")
    VCon_PrintLine(0, @"DRAWER:    Living    Read/Write, No-Exec (manuals & configs)")
    VCon_PrintLine(0, @"MEDIA:     Living    Read/Write, No-Exec (media assets)")
    VCon_PrintLine(0, @"ATTIC:     Attic     Read/Write, No-Exec (cold storage/archives)")
    VCon_PrintLine(0, @"ENTRY:     External  Quarantine, No-Exec (incoming files)")
    VCon_PrintLine(0, @"GARAGE:    External  Read/Write, No-Exec (workspaces/caches)")
End Sub

Sub Cmd_Dir(ByVal argPtr As UByte Ptr)
    Dim roomId As Integer = -1
    Dim dummyFile(0 To 31) As UByte

    If HouseFS_ParsePath(argPtr, roomId, @dummyFile(0)) = 0 Then
        ' Also allow bare room name without colon (e.g. "dir shelf")
        roomId = Room_NameToId(argPtr)
    End If
    If roomId < 0 Then
        VCon_PrintLine(0, @"Usage: LOOK <ROOM:>  (e.g. LOOK UTILITY:, LOOK SHELF:, LOOK ENTRY:)")
        Exit Sub
    End If

    Dim floorIdx As Integer = Room_GetFloor(roomId)
    If HouseFS_LoadFloorDir(floorIdx) = 0 Then
        VCon_PrintLine(0, @"Failed to read Floor directory from disk.")
        Exit Sub
    End If

    VCon_Print(0, @"Room ")
    VCon_Print(0, Room_GetName(roomId))
    VCon_Print(0, @" (Floor ")
    VCon_Print(0, Cast(ZString Ptr, @Floors(floorIdx).FloorName(0)))
    VCon_PrintLine(0, @"):")

    Dim entries As HouseFsEntry Ptr = Cast(HouseFsEntry Ptr, @DirBuf(0))
    Dim count As Integer = 0
    Dim maxDirEnt As Integer = CInt(Floors(floorIdx).DirSectorCount) * 8
    For i As Integer = 0 To maxDirEnt - 1
        If (entries[i].Flags And HFS_FLAG_IN_USE) <> 0 And entries[i].RoomId = CUByte(roomId) Then
            VCon_Print(0, @"  ")
            VCon_Print(0, Cast(ZString Ptr, @entries[i].NameBuf(0)))
            VCon_Print(0, @"  (")
            VCon_PrintUInt(0, entries[i].ByteSize)
            VCon_Print(0, @" B, ")
            VCon_PrintUInt(0, entries[i].SectorCount)
            VCon_Print(0, @" sec)")
            If (entries[i].Flags And HFS_FLAG_READONLY) <> 0 Then VCon_Print(0, @" [RO]")
            If (entries[i].Flags And HFS_FLAG_NO_EXEC)  <> 0 Then VCon_Print(0, @" [NOEXEC]")
            If (entries[i].Flags And HFS_FLAG_HIDDEN)   <> 0 Then VCon_Print(0, @" [HIDDEN]")
            VCon_NewLine(0)
            count += 1
        End If
    Next

    If count = 0 Then
        VCon_PrintLine(0, @"  (empty)")
    End If
    If roomId = ROOM_GARAGE Then
        VCon_PrintLine(0, @"  --- Connected Physical Drives (use 'LOOK C:', 'LOOK D:', etc.) ---")
        For d As Integer = 0 To MAX_IDE_DRIVES - 1
            If IdeDrives(d).Present <> 0 Then
                VCon_Print(0, @"  DRIVE_")
                VCon_PutChar(0, IdeDrives(d).Letter)
                VCon_Print(0, @"  (")
                VCon_Print(0, Cast(ZString Ptr, @IdeDrives(d).Model(0)))
                VCon_Print(0, @", ")
                VCon_PrintUInt(0, IdeDrives(d).TotalSectors \ 2)
                VCon_PrintLine(0, @" KB)")
            End If
        Next
        If UsbPresent <> 0 AndAlso Usb_GetInfo(1) > 0 Then
            VCon_Print(0, @"  DRIVE_U  (USB Mass Storage, ")
            VCon_PrintUInt(0, Usb_GetInfo(1) \ 2)
            VCon_PrintLine(0, @" KB)")
        End If
    End If
End Sub

Sub Cmd_Read(ByVal argPtr As UByte Ptr)
    Dim roomId As Integer = -1
    Dim fileName(0 To 31) As UByte
    If HouseFS_ParsePath(argPtr, roomId, @fileName(0)) = 0 Or fileName(0) = 0 Then
        VCon_PrintLine(0, @"Usage: read <ROOM:FILE>  (e.g. read DRAWER:README.TXT)")
        Exit Sub
    End If

    Dim nRead As Integer = HouseFS_ReadFile(roomId, @fileName(0), @FileIoBuf(0), HFS_MAX_FILE_BYTES - 1)
    If nRead < 0 Then
        VCon_PrintLine(0, @"File not found.")
        Exit Sub
    End If

    FileIoBuf(nRead) = 0
    VCon_Print(0, Cast(ZString Ptr, @FileIoBuf(0)))
    If nRead = 0 Or FileIoBuf(nRead - 1) <> 10 Then
        VCon_NewLine(0)
    End If
End Sub

Sub Cmd_Write(ByVal argPtr As UByte Ptr)
    ' Split "<ROOM:FILE> <text>"
    Dim spIdx As Integer = -1
    Dim i As Integer = 0
    While argPtr[i] <> 0
        If argPtr[i] = 32 Then
            spIdx = i
            Exit While
        End If
        i += 1
    Wend

    If spIdx <= 0 Or argPtr[spIdx + 1] = 0 Then
        VCon_PrintLine(0, @"Usage: write <ROOM:FILE> <text>")
        Exit Sub
    End If

    Dim roomId As Integer = -1
    Dim fileName(0 To 31) As UByte
    If HouseFS_ParsePath(argPtr, roomId, @fileName(0)) = 0 Or fileName(0) = 0 Then
        VCon_PrintLine(0, @"Usage: write <ROOM:FILE> <text>")
        Exit Sub
    End If

    If (Room_GetPolicy(roomId) And RPOL_READONLY) <> 0 Then
        VCon_Print(0, @"Denied: ")
        VCon_Print(0, Room_GetName(roomId))
        VCon_PrintLine(0, @" is Read-Only during normal operation.")
        Exit Sub
    End If

    Dim textPtr As UByte Ptr = argPtr + spIdx + 1
    Dim textLen As UInteger = StrLenUB(textPtr)
    If HouseFS_WriteFile(roomId, @fileName(0), textPtr, textLen) <> 0 Then
        VCon_Print(0, @"Saved ")
        VCon_PrintUInt(0, textLen)
        VCon_Print(0, @" bytes to ")
        VCon_Print(0, Room_GetName(roomId))
        VCon_PrintLine(0, Cast(ZString Ptr, @fileName(0)))
    Else
        VCon_PrintLine(0, @"Write failed (disk error or Floor full).")
    End If
End Sub

Sub Cmd_Del(ByVal argPtr As UByte Ptr)
    Dim roomId As Integer = -1
    Dim fileName(0 To 31) As UByte
    If HouseFS_ParsePath(argPtr, roomId, @fileName(0)) = 0 Or fileName(0) = 0 Then
        VCon_PrintLine(0, @"Usage: del <ROOM:FILE>")
        Exit Sub
    End If

    If (Room_GetPolicy(roomId) And RPOL_READONLY) <> 0 Then
        VCon_Print(0, @"Denied: ")
        VCon_Print(0, Room_GetName(roomId))
        VCon_PrintLine(0, @" is Read-Only.")
        Exit Sub
    End If

    If HouseFS_DeleteFile(roomId, @fileName(0)) <> 0 Then
        VCon_Print(0, @"Deleted ")
        VCon_Print(0, Room_GetName(roomId))
        VCon_PrintLine(0, Cast(ZString Ptr, @fileName(0)))
    Else
        VCon_PrintLine(0, @"File not found.")
    End If
End Sub

Sub Cmd_Move(ByVal argPtr As UByte Ptr)
    Dim spIdx As Integer = -1
    Dim i As Integer = 0
    While argPtr[i] <> 0
        If argPtr[i] = 32 Then
            spIdx = i
            Exit While
        End If
        i += 1
    Wend

    If spIdx <= 0 Or argPtr[spIdx + 1] = 0 Then
        VCon_PrintLine(0, @"Usage: move <SRC_ROOM:FILE> <DST_ROOM:FILE>")
        Exit Sub
    End If

    Dim srcRoom As Integer = -1
    Dim dstRoom As Integer = -1
    Dim srcFile(0 To 31) As UByte
    Dim dstFile(0 To 31) As UByte

    If HouseFS_ParsePath(argPtr, srcRoom, @srcFile(0)) = 0 Or srcFile(0) = 0 Then
        VCon_PrintLine(0, @"Invalid source path.")
        Exit Sub
    End If
    If HouseFS_ParsePath(argPtr + spIdx + 1, dstRoom, @dstFile(0)) = 0 Or dstFile(0) = 0 Then
        VCon_PrintLine(0, @"Invalid destination path.")
        Exit Sub
    End If
    If (Room_GetPolicy(srcRoom) And RPOL_READONLY) <> 0 Or (Room_GetPolicy(dstRoom) And RPOL_READONLY) <> 0 Then
        VCon_PrintLine(0, @"Denied: Cannot move from or into a Read-Only Room.")
        Exit Sub
    End If

    Dim nRead As Integer = HouseFS_ReadFile(srcRoom, @srcFile(0), @FileIoBuf(0), HFS_MAX_FILE_BYTES)
    If nRead < 0 Then
        VCon_PrintLine(0, @"Source file not found.")
        Exit Sub
    End If

    If HouseFS_WriteFile(dstRoom, @dstFile(0), @FileIoBuf(0), CUInt(nRead)) = 0 Then
        VCon_PrintLine(0, @"Failed writing destination file.")
        Exit Sub
    End If

    HouseFS_DeleteFile(srcRoom, @srcFile(0))
    VCon_Print(0, @"Moved ")
    VCon_Print(0, Room_GetName(srcRoom))
    VCon_Print(0, Cast(ZString Ptr, @srcFile(0)))
    VCon_Print(0, @" -> ")
    VCon_Print(0, Room_GetName(dstRoom))
    VCon_PrintLine(0, Cast(ZString Ptr, @dstFile(0)))
End Sub

Sub Cmd_Mem()
    Dim totalKb As UInteger = PmmTotalFrames * 4
    Dim usedKb  As UInteger = PmmUsedFrames * 4
    Dim freeKb  As UInteger = PmmFreeFrames * 4

    VCon_Print(0, @"RAM (")
    If PmmMethod = 1 Then
        VCon_Print(0, @"BIOS E820")
    ElseIf PmmMethod = 2 Then
        VCon_Print(0, @"INT15-88")
    Else
        VCon_Print(0, @"Fallback")
    End If
    VCon_Print(0, @"): Total=")
    VCon_PrintUInt(0, totalKb)
    VCon_Print(0, @" KB | Used=")
    VCon_PrintUInt(0, usedKb)
    VCon_Print(0, @" KB | Free=")
    VCon_PrintUInt(0, freeKb)
    VCon_PrintLine(0, @" KB")

    VCon_Print(0, @"Paging: CR3=")
    VCon_PrintHex(0, KernelPdPhys)
    VCon_PrintLine(0, @" | Kernel=0xC0011000 | App=0x00400000+")
End Sub

Sub Cmd_TestPage()
    Dim testVirt As UInteger = &h00400000
    Dim physFrame As UInteger = Pmm_AllocFrame()
    If physFrame = 0 Then
        VCon_PrintLine(0, @"[FAIL] Out of physical memory.")
        Exit Sub
    End If

    If Vmm_MapPage(KernelPdVirt, testVirt, physFrame, PAGE_WRITABLE) = 0 Then
        Pmm_FreeFrame(physFrame)
        VCon_PrintLine(0, @"[FAIL] Vmm_MapPage failed.")
        Exit Sub
    End If

    Dim p As UInteger Ptr = Cast(UInteger Ptr, testVirt)
    *p = &h484F4D45
    Dim readBack As UInteger = *p
    Dim resolved As UInteger = Vmm_GetPhysAddr(KernelPdVirt, testVirt)

    Vmm_UnmapPage(KernelPdVirt, testVirt)
    Pmm_FreeFrame(physFrame)

    VCon_Print(0, @"[OK] Mapped 0x00400000 -> ")
    VCon_PrintHex(0, resolved)
    VCon_Print(0, @" | ReadBack=")
    VCon_PrintHex(0, readBack)
    VCon_PrintLine(0, @" | Unmapped & Freed.")
End Sub

' ============================================================================
' Milestone 5 Modular Subsystems (TeleBASIC Shell + Full-Screen Text Editor)
' ============================================================================
' ============================================================================
' System Power Control (ACPI S5 Probe, Emulator Power-Off & Hardware Reset)
' ============================================================================
Sub Acpi_ReadBytes(ByVal physAddr As UInteger, ByVal dst As UByte Ptr, ByVal length As UInteger)
    Dim done As UInteger = 0
    While done < length
        Dim curPhys As UInteger = physAddr + done
        Dim pageBase As UInteger = curPhys And &hFFFFF000
        Dim pageOff  As UInteger = curPhys And &hFFF
        Dim chunk    As UInteger = PAGE_SIZE - pageOff
        If chunk > (length - done) Then chunk = length - done

        If pageBase < &h01FFF000 Then
            MemCopyBytes(dst + done, Cast(UByte Ptr, KERNEL_VIRT_BASE + curPhys), chunk)
        Else
            Dim savedFlags As UInteger = Cpu_SaveFlagsCli()
            Dim tmp As UByte Ptr = Vmm_MapTemp(pageBase)
            MemCopyBytes(dst + done, tmp + pageOff, chunk)
            Cpu_RestoreFlags(savedFlags)
        End If
        done += chunk
    Wend
End Sub

Function Acpi_CheckSum20(ByVal p As UByte Ptr) As Integer
    Dim sum As UInteger = 0
    For i As Integer = 0 To 19
        sum += CUInt(p[i])
    Next
    If (sum And &hFF) = 0 Then Return 1
    Return 0
End Function

Function Acpi_ScanRsdpRange(ByVal startPhys As UInteger, ByVal endPhys As UInteger) As UInteger
    Dim cur As UInteger = startPhys
    While cur + 20 <= endPhys
        Dim p As UByte Ptr = Cast(UByte Ptr, KERNEL_VIRT_BASE + cur)
        If p[0] = 82 And p[1] = 83 And p[2] = 68 And p[3] = 32 And _
           p[4] = 80 And p[5] = 84 And p[6] = 82 And p[7] = 32 Then
            If Acpi_CheckSum20(p) <> 0 Then
                Return *Cast(UInteger Ptr, p + 16) ' RsdtAddress
            End If
        End If
        cur += 16
    Wend
    Return 0
End Function

Function Acpi_FindRsdt() As UInteger
    Dim ebdaSeg As UShort = *Cast(UShort Ptr, KERNEL_VIRT_BASE + &h040E)
    Dim ebdaPhys As UInteger = CUInt(ebdaSeg) Shl 4
    If ebdaPhys >= &h00080000 And ebdaPhys < &h000A0000 Then
        Dim r1 As UInteger = Acpi_ScanRsdpRange(ebdaPhys, ebdaPhys + 1024)
        If r1 <> 0 Then Return r1
    End If
    Return Acpi_ScanRsdpRange(&h000E0000, &h00100000)
End Function

Sub Acpi_TryPowerOff()
    Dim rsdtPhys As UInteger = Acpi_FindRsdt()
    If rsdtPhys = 0 Then Exit Sub

    Dim hdr(0 To 35) As UByte
    Acpi_ReadBytes(rsdtPhys, @hdr(0), 36)
    If hdr(0) <> 82 Or hdr(1) <> 83 Or hdr(2) <> 68 Or hdr(3) <> 84 Then Exit Sub ' "RSDT"

    Dim rsdtLen As UInteger = *Cast(UInteger Ptr, @hdr(4))
    If rsdtLen < 40 Or rsdtLen > 65536 Then Exit Sub

    Dim entryCount As UInteger = (rsdtLen - 36) \ 4
    If entryCount > 128 Then entryCount = 128

    Dim fadtPhys As UInteger = 0
    For i As UInteger = 0 To entryCount - 1
        Dim tblPhys As UInteger = 0
        Acpi_ReadBytes(rsdtPhys + 36 + (i * 4), Cast(UByte Ptr, @tblPhys), 4)
        If tblPhys <> 0 Then
            Dim sig(0 To 3) As UByte
            Acpi_ReadBytes(tblPhys, @sig(0), 4)
            If sig(0) = 70 And sig(1) = 65 And sig(2) = 67 And sig(3) = 80 Then ' "FACP"
                fadtPhys = tblPhys
                Exit For
            End If
        End If
    Next
    If fadtPhys = 0 Then Exit Sub

    Dim fadt(0 To 115) As UByte
    Acpi_ReadBytes(fadtPhys, @fadt(0), 116)
    Dim dsdtPhys   As UInteger = *Cast(UInteger Ptr, @fadt(40))
    Dim smiCmd     As UInteger = *Cast(UInteger Ptr, @fadt(48))
    Dim acpiEnable As UByte    = fadt(52)
    Dim pm1aCnt    As UInteger = *Cast(UInteger Ptr, @fadt(64))
    Dim pm1bCnt    As UInteger = *Cast(UInteger Ptr, @fadt(68))
    If pm1aCnt = 0 Or pm1aCnt >= &h10000 Or dsdtPhys = 0 Then Exit Sub

    ' Read DSDT header and scan AML payload for static _S5_ package
    Acpi_ReadBytes(dsdtPhys, @hdr(0), 36)
    If hdr(0) <> 68 Or hdr(1) <> 83 Or hdr(2) <> 68 Or hdr(3) <> 84 Then Exit Sub ' "DSDT"
    Dim dsdtLen As UInteger = *Cast(UInteger Ptr, @hdr(4))
    If dsdtLen < 44 Then Exit Sub
    If dsdtLen > 262144 Then dsdtLen = 262144

    Dim foundS5 As Integer = 0
    Dim slpTypA As UByte = 0
    Dim slpTypB As UByte = 0
    Dim scanOff As UInteger = 36

    While scanOff < dsdtLen And foundS5 = 0
        Dim chunkLen As UInteger = dsdtLen - scanOff
        If chunkLen > 4096 Then chunkLen = 4096
        Acpi_ReadBytes(dsdtPhys + scanOff, @FileIoBuf(0), chunkLen)

        Dim i As UInteger = 1
        While i + 12 < chunkLen
            If FileIoBuf(i) = 95 And FileIoBuf(i + 1) = 83 And FileIoBuf(i + 2) = 53 And FileIoBuf(i + 3) = 95 Then ' "_S5_"
                Dim validPrefix As Integer = 0
                If FileIoBuf(i - 1) = &h08 Then
                    validPrefix = 1
                ElseIf i >= 2 AndAlso FileIoBuf(i - 2) = &h08 And FileIoBuf(i - 1) = &h5C Then
                    validPrefix = 1
                End If
                If validPrefix <> 0 And FileIoBuf(i + 4) = &h12 Then ' PackageOp
                    Dim posIdx As UInteger = i + 5
                    Dim pkgLenBytes As UInteger = CUInt(FileIoBuf(posIdx) Shr 6) + 1
                    posIdx += pkgLenBytes + 1 ' skip PkgLength + NumElements
                    If posIdx + 4 < chunkLen Then
                        Dim okA As Integer = 0
                        If FileIoBuf(posIdx) = &h0A Then
                            slpTypA = FileIoBuf(posIdx + 1) : posIdx += 2 : okA = 1
                        ElseIf FileIoBuf(posIdx) = &h00 Then
                            slpTypA = 0 : posIdx += 1 : okA = 1
                        ElseIf FileIoBuf(posIdx) = &h01 Then
                            slpTypA = 1 : posIdx += 1 : okA = 1
                        End If
                        If okA <> 0 Then
                            slpTypB = slpTypA
                            If FileIoBuf(posIdx) = &h0A Then
                                slpTypB = FileIoBuf(posIdx + 1)
                            ElseIf FileIoBuf(posIdx) = &h00 Then
                                slpTypB = 0
                            ElseIf FileIoBuf(posIdx) = &h01 Then
                                slpTypB = 1
                            End If
                            foundS5 = 1
                            Exit While
                        End If
                    End If
                End If
            End If
            i += 1
        Wend
        If chunkLen < 4096 Then Exit While
        scanOff += (4096 - 32)
    Wend

    If foundS5 = 0 Then Exit Sub

    ' Enable ACPI mode if SCI_EN (bit 0) is not already set
    If (InW(CUShort(pm1aCnt)) And 1) = 0 Then
        If smiCmd <> 0 And smiCmd < &h10000 And acpiEnable <> 0 Then
            OutB(CUShort(smiCmd), acpiEnable)
            For w As UInteger = 0 To 500000
                If (InW(CUShort(pm1aCnt)) And 1) <> 0 Then Exit For
                IoWait()
            Next
        End If
    End If

    Cpu_DisableInterrupts()
    OutW(CUShort(pm1aCnt), (CUShort(slpTypA) Shl 10) Or &h2000)
    If pm1bCnt <> 0 And pm1bCnt < &h10000 Then
        OutW(CUShort(pm1bCnt), (CUShort(slpTypB) Shl 10) Or &h2000)
    End If
    For d As UInteger = 0 To 200000 : IoWait() : Next
End Sub

Sub Sys_PreparePowerTransition()
    ' Silence active audio DMA/codec before closing tasks
    If AudioPresent <> 0 AndAlso AudioCur.StopFn <> 0 Then
        Dim fnStp As Sub cdecl ()
        fnStp = Cast(Any Ptr, AudioCur.StopFn)
        fnStp()
    End If

    ' Terminate any remaining user/background tasks and reclaim handles
    For i As Integer = 1 To MAX_TASKS - 1
        If Tasks(i).State <> TASK_UNUSED And Tasks(i).State <> TASK_DEAD Then
            Task_Kill(i)
        End If
    Next
    Sched_ReapDeadTasks()

    ' Flush primary IDE drive cache & spin down floppy motor
    If AtaPresent <> 0 Then
        If Ata_WaitNotBusy() <> 0 Then
            OutB(ATA_CMD, ATA_CMD_FLUSH)
            Ata_WaitNotBusy()
        End If
    End If
    If FdcMotorRunning <> 0 Then
        OutB(&h3F2, &h0C)
        FdcMotorRunning = 0
    End If

    SchedEnabled = 0
End Sub

Sub Sys_Shutdown()
    Sys_PreparePowerTransition()

    ' 1. Real ATX hardware: ACPI S5 soft power-off
    Acpi_TryPowerOff()

    ' 2. Emulator fallback power-off ports (QEMU, Bochs/PCem, VirtualBox)
    Cpu_DisableInterrupts()
    OutW(&h604,  &h2000)
    OutW(&hB004, &h2000)
    OutW(&h4004, &h3400)
    For d As UInteger = 0 To 200000 : IoWait() : Next

    ' 3. AT-era / unsupported power-off fallback
    VCon_PrintLine(0, @"It is now safe to power down Home.")
    Do
        Cpu_DisableInterrupts()
        Cpu_Halt()
    Loop
End Sub

Sub Sys_Cycle()
    Sys_PreparePowerTransition()
    Cpu_DisableInterrupts()

    ' 1. 8042 PS/2 keyboard controller CPU reset pulse
    For w As UInteger = 0 To 100000
        If (InB(&h64) And &h02) = 0 Then Exit For
    Next
    OutB(&h64, &hFE)
    For d As UInteger = 0 To 200000 : IoWait() : Next

    ' 2. PCI/ICH chipset reset register (0xCF9)
    OutB(&hCF9, &h02) : IoWait()
    OutB(&hCF9, &h06)
    For d As UInteger = 0 To 200000 : IoWait() : Next

    ' 3. Universal x86 fallback: Null-IDT triple fault
    IdtDescriptor.Limit = 0
    IdtDescriptor.Base  = 0
    idt_load(Cast(UInteger, @IdtDescriptor))
    Asm
        int 3
    End Asm
    Do
        Cpu_Halt()
    Loop
End Sub

#Include Once "hires.bas"
#Include Once "shell.bas"

' ============================================================================
' Kernel Entry Point (Higher-Half 0xC0011000+, becomes Task 0 MainShell)
' ============================================================================
Sub kernel_main cdecl Alias "kernel_main" ()
    Pmm_Init()
    tss_init()
    Sched_Init()
    Shell_Init()
    HouseFS_StreamInit()
    Net_Init()
    Gfx_InitState()

    VCon_PrintLine(0, @"HOME - Personal Digital Dwelling")
    VCon_PrintLine(0, @"Higher-Half 4 KB Paging | HouseFS v1.1 | Utility Apps")

    Pic_Remap()
    Idt_Init()
    Pit_Init(PIT_TARGET_HZ)

    ' Enumerate PCI Bus (0xCF8/0xCFC) before loading Ring 0 .DRV modules
    Dim pciFound As Integer = Pci_ScanBus()
    VCon_Print(0, @"PCI Bus: ")
    VCon_PrintUInt(0, CUInt(pciFound))
    VCon_PrintLine(0, @" device(s) discovered (use 'PCI' to inspect)")

    ' Initialize IDE/ATA PIO (if present), Mount HouseFS (IDE or Live RAM-Disk) & Read Blueprint
    Dim ideCnt As Integer = 0
    If Ata_Init() <> 0 Then
        ideCnt = Ata_ScanAllDrives()
    End If
    Dim mounted As Integer = HouseFS_MountAll()
    If AtaPresent <> 0 Then
        VCon_Print(0, @"Storage: ")
        VCon_PrintUInt(0, CUInt(ideCnt))
        VCon_Print(0, @" IDE drive(s) | Primary ")
        VCon_PrintUInt(0, AtaTotalSectors \ 2)
        VCon_Print(0, @" KB | HouseFS: ")
        VCon_PrintUInt(0, CUInt(mounted))
        VCon_PrintLine(0, @"/4 Floors")
    ElseIf FloppyFloor0 <> 0 Then
        VCon_Print(0, @"Storage: Live RAM-Disk (")
        VCon_PrintUInt(0, RamdiskSecs \ 2)
        VCon_Print(0, @" KB) | HouseFS: ")
        VCon_PrintUInt(0, CUInt(mounted))
        VCon_PrintLine(0, @"/4 Floors")
    Else
        VCon_PrintLine(0, @"Storage: [WARN] No IDE/ATA Primary Master or RAM-Disk detected.")
    End If
    If mounted = 0 Then
        If AtaPresent <> 0 Then
            VCon_PrintLine(0, @"Storage: [INFO] Primary drive is blank or unformatted (no HouseFS Floors).")
        End If
    ElseIf Blueprint_Load() <> 0 Then
        VCon_Print(0, @"Blueprint: ")
        VCon_Print(0, Cast(ZString Ptr, @HouseName(0)))
        VCon_Print(0, @" | Drivers: ")
        VCon_PrintUInt(0, CUInt(DrvCount))
        VCon_PrintLine(0, @" | PATIO/MAILBOX: OFF")
    End If
    If BpNetHasIp   <> 0 Then NetIp      = BpNetIp
    If BpNetHasMask <> 0 Then NetMask    = BpNetMask
    If BpNetHasGw   <> 0 Then NetGateway = BpNetGw
    If BpNetHasDns  <> 0 Then NetDns     = BpNetDns
    NetModeDhcp = BpNetModeDhcp

    ' Flush stale PS/2 byte and initialize PS/2 Mouse (IRQ12)
    KbdNumLock = 1
    Dim discard As UByte = InB(KBD_DATA_PORT)
    Mouse_Init()
    Serial_Init()

    HiRes_Detect()
    If ConsoleHiResCfg <> 0 And HiResAvailable <> 0 Then HiRes_Enable()
    SchedEnabled = 1
    Cpu_EnableInterrupts()
    If NetModeDhcp <> 0 And NicPresent <> 0 Then
        VCon_PrintLine(0, @"Network: Requesting DHCP lease...")
        If Dhcp_Request() <> 0 Then
            VCon_Print(0, @"Network: DHCP OK -> ")
            Net_PrintIp(0, NetIp)
            VCon_NewLine(0)
        Else
            VCon_PrintLine(0, @"Network: DHCP timed out (using fallback IPv4).")
        End If
    End If

    VCon_PrintLine(0, @"Try 'LOOK', 'GO SHELF', 'EDIT SHELF:NOTES.TXT', 'RUN SHELF:WELCOME.BAS', 'HELP'")
    Shell_PrintPrompt()

    ' Task 0 (MainShell) Resident Event Loop
    Do
        Sched_ReapDeadTasks()
        If NicPresent <> 0 Then
            Dim netFlags As UInteger = Cpu_SaveFlagsCli()
            Net_Poll()
            Cpu_RestoreFlags(netFlags)
        End If
        If UsbPresent <> 0 Then Usb_Poll()
        Dim keyByte As UByte = Kbd_Dequeue()

        If TaskMgrOpen <> 0 Then
            If keyByte <> 0 Then
                TaskMgr_HandleKey(keyByte)
            End If
            If TaskMgrOpen <> 0 Then
                If TaskMgrDirty <> 0 Or (SystemTicks - TaskMgrLastRefresh) >= 25 Then
                    TaskMgr_Render()
                End If
            End If
            If keyByte = 0 Then
                If Sched_HasOtherRunnable() <> 0 Then
                    Sched_Yield()
                Else
                    Cpu_Halt()
                End If
            End If
        Else
            If keyByte = 0 Then
                If Sched_HasOtherRunnable() <> 0 Then
                    Sched_Yield()
                Else
                    Cpu_Halt()
                End If
            ElseIf keyByte = KEY_HOTKEY_TASKMGR Then
                If GfxActive <> 0 Then Gfx_SuspendForConsole()
                TaskMgrOpen = 1
                TaskMgrSelected = FocusedTask
                TaskMgr_Render()
            ElseIf keyByte = KEY_HOTKEY_CYCLE Then
                For stepIdx As Integer = 1 To MAX_TASKS - 1
                    Dim cand As Integer = (FocusedTask + stepIdx) Mod MAX_TASKS
                    If Tasks(cand).State <> TASK_UNUSED And Tasks(cand).State <> TASK_DEAD Then
                        Console_SwitchFocus(cand)
                        Exit For
                    End If
                Next
            ElseIf keyByte = KEY_HOTKEY_HOME Then
                If FocusedTask <> 0 Then
                    Console_SwitchFocus(0)
                Else
                    For cand As Integer = 1 To MAX_TASKS - 1
                        If Tasks(cand).State <> TASK_UNUSED And Tasks(cand).State <> TASK_DEAD Then
                            Console_SwitchFocus(cand)
                            Exit For
                        End If
                    Next
                End If
            ElseIf FocusedTask = 0 Then
                Shell_HandleEditorKey(keyByte)
            Else
                ' Forward non-hotkey keypresses to the currently focused Ring 3 task
                Task_PushKey(FocusedTask, keyByte)
            End If
        End If
    Loop
End Sub
