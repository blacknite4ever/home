; ============================================================================
; Home Loadable Ring 0 USB 1.1 UHCI Driver (DRAWER:UHCI.DRV)
; Slot: 0xD0020000 | ABI: HDRV v1
; - PCI Class 0x0C / SubClass 0x03 / ProgIf 0x00 (BAR4 I/O)
; - Root Port + 1-tier USB 1.1 Hub Enumeration (Low-Speed & Full-Speed)
; - HID Boot Protocol Keyboard (03/01/01) & Mouse (03/01/02)
; - Bulk-Only Transport Mass Storage (08/06/50): READ(10) / WRITE(10)
; ============================================================================

[BITS 32]
[ORG 0xD001FFE0]                    ; 0xD0020000 - 32-byte HDRV v1 header

API_PCI_READ    equ 0x04            ; +4:  PciRead32(bus, dev, fn, reg)
API_PCI_WRITE   equ 0x08            ; +8:  PciWrite32(bus, dev, fn, reg, val)
API_ALLOC_DMA   equ 0x0C            ; +12: AllocDmaPage() -> phys
API_FREE_DMA    equ 0x10            ; +16: FreeDmaPage(phys)
API_INJ_MOUSE   equ 0x20            ; +32: InjectMouse(dx, dy, buttons)
API_INJ_KEY     equ 0x24            ; +36: InjectKey(keyByte)
API_REG_USB     equ 0x2C            ; +44: RegisterUsb(UsbOps*)

KERN_VIRT_BASE  equ 0xC0000000

; UHCI I/O Registers
UHCI_USBCMD     equ 0x00
UHCI_USBSTS     equ 0x02
UHCI_USBINTR    equ 0x04
UHCI_FRNUM      equ 0x06
UHCI_FRBASEADD  equ 0x08
UHCI_SOFMOD     equ 0x0C
UHCI_PORTSC1    equ 0x10
UHCI_PORTSC2    equ 0x12

; Schedule Page (Page 1) Offsets (all 16-byte aligned)
QH_KBD_OFF      equ 0x000
QH_MOUSE_OFF    equ 0x010
QH_CTRL_OFF     equ 0x020
TD_KBD_OFF      equ 0x040
TD_MOUSE_OFF    equ 0x060
TD_POOL_OFF     equ 0x100           ; up to 64 TDs x 32 B = 0x800 B

; Buffer Page (Page 2) Offsets
BUF_SETUP_OFF   equ 0x000
BUF_KBD_OFF     equ 0x040
BUF_MOUSE_OFF   equ 0x080
BUF_CBW_OFF     equ 0x100
BUF_CSW_OFF     equ 0x140
BUF_DATA_OFF    equ 0x200

; USB PIDs & TD Flags
PID_SETUP       equ 0x2D
PID_IN          equ 0x69
PID_OUT         equ 0xE1
TD_ACTIVE       equ 0x00800000
TD_STALLED      equ 0x00400000
TD_ERR_MASK     equ 0x00760000      ; Stalled|DataBuf|Babble|CRC/TO|Bitstuff
TD_CERR3        equ 0x18000000
TD_LS           equ 0x04000000

PIT_CMD         equ 0x43
PIT_CH0         equ 0x40
PIT_RELOAD      equ 11931
PIT_PER_MS      equ 2386

; --- 32-byte HDRV v1 Header ---
hdr_start:
    db "HDRV"
    dw 1                            ; Version = 1
    dw 0                            ; Flags = 0
    dd drv_init - code_start        ; EntryOffset
    dd code_end - code_start        ; CodeSize
    dd data_end - data_start        ; DataSize
    dd BSS_SIZE                     ; BssSize
    dd 1                            ; ApiVersion = 1
    dd 0xD0020000                   ; LoadBase

code_start:

; ============================================================================
; int cdecl drv_init(DrvKernelApi *api)
; ============================================================================
drv_init:
    push ebp
    mov ebp, esp
    push ebx
    push esi
    push edi

    mov esi, [ebp + 8]
    test esi, esi
    jz .fail
    mov [g_api_ptr], esi

    ; 1. Scan PCI bus for UHCI controller (0C:03:00)
    call find_uhci_pci
    test eax, eax
    jz .fail

    ; 2. Allocate 3 zeroed DMA pages (Frame List, Schedule, Buffers)
    mov eax, [g_api_ptr]
    call [eax + API_ALLOC_DMA]
    test eax, eax
    jz .fail
    mov [g_fl_phys], eax
    add eax, KERN_VIRT_BASE
    mov [g_fl_virt], eax

    mov eax, [g_api_ptr]
    call [eax + API_ALLOC_DMA]
    test eax, eax
    jz .fail_free
    mov [g_sched_phys], eax
    add eax, KERN_VIRT_BASE
    mov [g_sched_virt], eax

    mov eax, [g_api_ptr]
    call [eax + API_ALLOC_DMA]
    test eax, eax
    jz .fail_free
    mov [g_buf_phys], eax
    add eax, KERN_VIRT_BASE
    mov [g_buf_virt], eax

    ; 3. Reset & initialize UHCI controller
    call uhci_reset_start

    ; 4. Enumerate Root Ports 0 and 1
    mov byte [g_next_addr], 1
    mov byte [g_dev_count], 0
    mov dword [g_cbw_tag], 1

    xor eax, eax
    call probe_root_port
    mov eax, 1
    call probe_root_port

    ; If a USB mouse was found, seed MousePresent=1 right away
    cmp byte [g_mouse_present], 0
    je .no_mouse_seed
    push dword 0
    push dword 0
    push dword 0
    mov eax, [g_api_ptr]
    call [eax + API_INJ_MOUSE]
    add esp, 12
.no_mouse_seed:

    ; 5. Populate UsbOps (36 B) and register with kernel
    cld
    mov edi, g_usb_ops
    mov esi, drv_name
    mov ecx, 16
    rep movsb

    mov al, [g_irq]
    mov [g_usb_ops + 16], al
    mov al, [g_dev_count]
    mov [g_usb_ops + 17], al

    xor ax, ax
    cmp byte [g_kbd_present], 0
    je .f_no_kbd
    or ax, 0x01
.f_no_kbd:
    cmp byte [g_mouse_present], 0
    je .f_no_mouse
    or ax, 0x02
.f_no_mouse:
    cmp byte [g_msc_present], 0
    je .f_no_msc
    or ax, 0x04
.f_no_msc:
    mov [g_usb_ops + 18], ax
    mov dword [g_usb_ops + 20], uhci_poll
    mov dword [g_usb_ops + 24], uhci_msc_read_sec
    mov dword [g_usb_ops + 28], uhci_msc_write_sec
    mov dword [g_usb_ops + 32], uhci_get_info

    push dword g_usb_ops
    mov eax, [g_api_ptr]
    call [eax + API_REG_USB]
    add esp, 4
    test eax, eax
    jz .fail_free

    mov eax, 1
    jmp .done

.fail_free:
    mov eax, [g_buf_phys]
    test eax, eax
    jz .f1
    push eax
    mov ebx, [g_api_ptr]
    call [ebx + API_FREE_DMA]
    add esp, 4
.f1:
    mov eax, [g_sched_phys]
    test eax, eax
    jz .f2
    push eax
    mov ebx, [g_api_ptr]
    call [ebx + API_FREE_DMA]
    add esp, 4
.f2:
    mov eax, [g_fl_phys]
    test eax, eax
    jz .fail
    push eax
    mov ebx, [g_api_ptr]
    call [ebx + API_FREE_DMA]
    add esp, 4
.fail:
    xor eax, eax
.done:
    pop edi
    pop esi
    pop ebx
    pop ebp
    ret

; ============================================================================
; PCI Discovery: find Class 0x0C, SubClass 0x03, ProgIf 0x00
; ============================================================================
find_uhci_pci:
    push ebx
    push esi
    push edi

    mov dword [g_scan_bus], 0
.bus_loop:
    mov dword [g_scan_dev], 0
.dev_loop:
    mov dword [g_scan_fn], 0
    mov dword [g_scan_maxfn], 0
.fn_loop:
    push dword 0
    push dword [g_scan_fn]
    push dword [g_scan_dev]
    push dword [g_scan_bus]
    mov eax, [g_api_ptr]
    call [eax + API_PCI_READ]
    add esp, 16

    cmp ax, 0xFFFF
    je .fn_empty
    test ax, ax
    jz .fn_empty

    ; Check multi-function bit on fn 0
    cmp dword [g_scan_fn], 0
    jne .chk_class
    push dword 0x0C
    push dword 0
    push dword [g_scan_dev]
    push dword [g_scan_bus]
    mov eax, [g_api_ptr]
    call [eax + API_PCI_READ]
    add esp, 16
    test eax, 0x00800000
    jz .chk_class
    mov dword [g_scan_maxfn], 7

.chk_class:
    push dword 0x08
    push dword [g_scan_fn]
    push dword [g_scan_dev]
    push dword [g_scan_bus]
    mov eax, [g_api_ptr]
    call [eax + API_PCI_READ]
    add esp, 16
    shr eax, 8
    cmp eax, 0x000C0300
    jne .fn_next

    ; Read BAR4 (offset 0x20) — UHCI I/O base
    push dword 0x20
    push dword [g_scan_fn]
    push dword [g_scan_dev]
    push dword [g_scan_bus]
    mov eax, [g_api_ptr]
    call [eax + API_PCI_READ]
    add esp, 16
    test eax, 1
    jz .fn_next
    and eax, 0xFFE0
    jz .fn_next
    mov [g_io_base], ax

    ; Enable PCI I/O Space (bit 0) + Bus Master (bit 2)
    push dword 0x04
    push dword [g_scan_fn]
    push dword [g_scan_dev]
    push dword [g_scan_bus]
    mov ebx, [g_api_ptr]
    call [ebx + API_PCI_READ]
    add esp, 16
    or eax, 0x0005
    push eax
    push dword 0x04
    push dword [g_scan_fn]
    push dword [g_scan_dev]
    push dword [g_scan_bus]
    mov ebx, [g_api_ptr]
    call [ebx + API_PCI_WRITE]
    add esp, 20

    ; Disable Legacy BIOS USB SMI/emulation (LEGSUP @ 0xC0)
    push dword 0x00008F00
    push dword 0xC0
    push dword [g_scan_fn]
    push dword [g_scan_dev]
    push dword [g_scan_bus]
    mov ebx, [g_api_ptr]
    call [ebx + API_PCI_WRITE]
    add esp, 20

    ; Read IRQ line (offset 0x3C)
    push dword 0x3C
    push dword [g_scan_fn]
    push dword [g_scan_dev]
    push dword [g_scan_bus]
    mov ebx, [g_api_ptr]
    call [ebx + API_PCI_READ]
    add esp, 16
    mov [g_irq], al

    mov eax, 1
    jmp .pci_done

.fn_empty:
    cmp dword [g_scan_fn], 0
    je .dev_next
.fn_next:
    inc dword [g_scan_fn]
    mov eax, [g_scan_fn]
    cmp eax, [g_scan_maxfn]
    jbe .fn_loop

.dev_next:
    inc dword [g_scan_dev]
    cmp dword [g_scan_dev], 32
    jb .dev_loop

    inc dword [g_scan_bus]
    cmp dword [g_scan_bus], 4
    jb .bus_loop

    xor eax, eax
.pci_done:
    pop edi
    pop esi
    pop ebx
    ret

; ============================================================================
; UHCI Reset, Queue Head Chain Setup & Start
; ============================================================================
uhci_reset_start:
    push ebx
    push edi

    movzx edx, word [g_io_base]

    ; Global reset (20 ms)
    mov ax, 0x0004
    out dx, ax
    mov eax, 20
    call delay_ms
    movzx edx, word [g_io_base]
    xor ax, ax
    out dx, ax
    mov eax, 10
    call delay_ms

    ; Host controller reset
    movzx edx, word [g_io_base]
    mov ax, 0x0002
    out dx, ax
    mov ecx, 50
.hcr_wait:
    mov eax, 1
    call delay_ms
    movzx edx, word [g_io_base]
    in ax, dx
    test ax, 0x0002
    jz .hcr_done
    dec ecx
    jnz .hcr_wait
.hcr_done:

    ; Build 3 Queue Heads: QH_KBD -> QH_MOUSE -> QH_CTRL -> T
    mov edi, [g_sched_virt]
    mov ebx, [g_sched_phys]

    lea eax, [ebx + QH_MOUSE_OFF]
    or eax, 0x02                    ; Q=1
    mov [edi + QH_KBD_OFF + 0], eax
    mov dword [edi + QH_KBD_OFF + 4], 1

    lea eax, [ebx + QH_CTRL_OFF]
    or eax, 0x02                    ; Q=1
    mov [edi + QH_MOUSE_OFF + 0], eax
    mov dword [g_sched_virt], edi   ; no-op keep
    mov dword [edi + QH_MOUSE_OFF + 4], 1

    mov dword [edi + QH_CTRL_OFF + 0], 1
    mov dword [edi + QH_CTRL_OFF + 4], 1

    ; Fill all 1024 Frame List entries with QH_KBD_PHYS | 2
    mov edi, [g_fl_virt]
    lea eax, [ebx + QH_KBD_OFF]
    or eax, 0x02
    mov ecx, 1024
    cld
    rep stosd

    ; Program UHCI registers
    movzx edx, word [g_io_base]
    add dx, UHCI_USBINTR
    xor ax, ax
    out dx, ax

    movzx edx, word [g_io_base]
    add dx, UHCI_FRNUM
    xor ax, ax
    out dx, ax

    movzx edx, word [g_io_base]
    add dx, UHCI_FRBASEADD
    mov eax, [g_fl_phys]
    out dx, eax

    movzx edx, word [g_io_base]
    add dx, UHCI_SOFMOD
    mov al, 0x40
    out dx, al

    movzx edx, word [g_io_base]
    add dx, UHCI_USBSTS
    mov ax, 0xFFFF
    out dx, ax

    ; Run controller: MAXP=64B (0x80) | CF (0x40) | RS (0x01)
    movzx edx, word [g_io_base]
    mov ax, 0x00C1
    out dx, ax

    pop edi
    pop ebx
    ret

; ============================================================================
; Root Port Reset & Enumeration (eax = port index 0 or 1)
; ============================================================================
probe_root_port:
    push ebx
    movzx edx, word [g_io_base]
    add dx, UHCI_PORTSC1
    test eax, eax
    jz .p_chk
    add dx, 2                       ; UHCI_PORTSC2
.p_chk:
    mov bx, dx
    in ax, dx
    test ax, 0x0001                 ; CCS (connected)?
    jz .p_done

    ; Assert Port Reset (PR = bit 9) for 55 ms
    or ax, 0x0200
    and ax, ~0x000A                 ; don't accidentally clear unrelated W1C
    out dx, ax
    mov eax, 55
    call delay_ms

    ; Clear Port Reset
    mov dx, bx
    in ax, dx
    and ax, ~0x0200
    out dx, ax
    mov eax, 10
    call delay_ms

    ; Enable port (PE = bit 2) and clear CSC/PEDC
    mov dx, bx
    in ax, dx
    or ax, 0x000E
    and ax, ~0x0200
    out dx, ax
    mov eax, 15
    call delay_ms

    ; Confirm connected & enabled
    mov dx, bx
    in ax, dx
    and ax, 0x0005
    cmp ax, 0x0005
    jne .p_done

    ; Low-Speed flag (bit 8)
    mov dx, bx
    in ax, dx
    xor ecx, ecx
    test ax, 0x0100
    jz .p_fs
    mov ecx, 1
.p_fs:
    mov eax, ecx
    call enumerate_device

.p_done:
    pop ebx
    ret

; ============================================================================
; enumerate_device(eax = is_low_speed [0|1])
; Assigns address, reads descriptors, configures HID / MSC / Hub.
; ============================================================================
enumerate_device:
    push ebx
    push esi
    push edi

    mov [g_en_ls], al
    mov byte [g_en_mps], 8
    mov byte [g_en_addr], 0

    ; 1. GET_DESCRIPTOR(Device, len=8) at addr 0 to learn bMaxPacketSize0
    mov edi, [g_buf_virt]
    mov dword [edi + BUF_SETUP_OFF + 0], 0x01000680
    mov dword [edi + BUF_SETUP_OFF + 4], 0x00080000
    mov byte [g_x_addr], 0
    mov byte [g_x_mps], 8
    mov al, [g_en_ls]
    mov [g_x_ls], al
    mov byte [g_x_dir_in], 1
    mov dword [g_x_len], 8
    call usb_ctrl_xfer
    test eax, eax
    jz .en_done

    mov edi, [g_buf_virt]
    mov al, [edi + BUF_DATA_OFF + 7]
    cmp al, 8
    jb .mps_dfl
    cmp al, 64
    ja .mps_dfl
    mov [g_en_mps], al
    jmp .do_setaddr
.mps_dfl:
    mov byte [g_en_mps], 8

.do_setaddr:
    ; 2. SET_ADDRESS(new_addr)
    movzx eax, byte [g_next_addr]
    cmp eax, 120
    jae .en_done
    mov [g_en_addr], al
    inc byte [g_next_addr]

    mov edi, [g_buf_virt]
    movzx eax, byte [g_en_addr]
    shl eax, 16
    or eax, 0x00000500              ; bmReq=0x00, bReq=0x05 (SET_ADDRESS)
    mov [edi + BUF_SETUP_OFF + 0], eax
    mov dword [edi + BUF_SETUP_OFF + 4], 0x00000000
    mov byte [g_x_addr], 0
    mov al, [g_en_mps]
    mov [g_x_mps], al
    mov al, [g_en_ls]
    mov [g_x_ls], al
    mov byte [g_x_dir_in], 0
    mov dword [g_x_len], 0
    call usb_ctrl_xfer
    test eax, eax
    jz .en_done

    mov eax, 5
    call delay_ms

    ; 3. GET_DESCRIPTOR(Device, len=18) at new address
    mov edi, [g_buf_virt]
    mov dword [edi + BUF_SETUP_OFF + 0], 0x01000680
    mov dword [edi + BUF_SETUP_OFF + 4], 0x00120000
    mov al, [g_en_addr]
    mov [g_x_addr], al
    mov al, [g_en_mps]
    mov [g_x_mps], al
    mov al, [g_en_ls]
    mov [g_x_ls], al
    mov byte [g_x_dir_in], 1
    mov dword [g_x_len], 18
    call usb_ctrl_xfer
    test eax, eax
    jz .en_done

    inc byte [g_dev_count]

    ; Check if device is a USB Hub (bDeviceClass == 0x09)
    mov edi, [g_buf_virt]
    mov al, [edi + BUF_DATA_OFF + 4]
    mov [g_en_devclass], al

    ; 4. GET_DESCRIPTOR(Configuration, index=0, len=9)
    mov dword [edi + BUF_SETUP_OFF + 0], 0x02000680
    mov dword [edi + BUF_SETUP_OFF + 4], 0x00090000
    mov byte [g_x_dir_in], 1
    mov dword [g_x_len], 9
    call usb_ctrl_xfer
    test eax, eax
    jz .en_done

    mov edi, [g_buf_virt]
    mov al, [edi + BUF_DATA_OFF + 5]
    test al, al
    jnz .cfg_nz
    mov al, 1
.cfg_nz:
    mov [g_en_cfgval], al

    movzx ecx, word [edi + BUF_DATA_OFF + 2]
    cmp ecx, 9
    jb .en_done
    cmp ecx, 256
    jbe .len_ok
    mov ecx, 256
.len_ok:
    mov [g_en_cfglen], ecx

    ; 5. GET_DESCRIPTOR(Configuration, full wTotalLength)
    mov dword [edi + BUF_SETUP_OFF + 0], 0x02000680
    mov eax, ecx
    shl eax, 16
    mov [edi + BUF_SETUP_OFF + 4], eax
    mov byte [g_x_dir_in], 1
    mov [g_x_len], ecx
    call usb_ctrl_xfer
    test eax, eax
    jz .en_done

    ; If Hub (bDeviceClass == 0x09), configure & enumerate downstream ports
    cmp byte [g_en_devclass], 0x09
    jne .parse_cfg
    call setup_usb_hub
    jmp .en_done

.parse_cfg:
    ; Walk Config Descriptor to detect HID Boot KBD/Mouse or BOT Mass Storage
    mov byte [g_cur_if_num], 0
    mov byte [g_cur_if_cls], 0
    mov byte [g_cur_if_sub], 0
    mov byte [g_cur_if_pro], 0
    mov byte [g_found_kbd], 0
    mov byte [g_found_mouse], 0
    mov byte [g_found_msc], 0
    mov byte [g_tmp_msc_in], 0
    mov byte [g_tmp_msc_out], 0
    mov word [g_tmp_msc_mps], 64

    mov esi, [g_buf_virt]
    add esi, BUF_DATA_OFF
    mov edi, esi
    add edi, [g_en_cfglen]

.walk_loop:
    cmp esi, edi
    jae .walk_done
    movzx ecx, byte [esi]           ; bLength
    cmp ecx, 2
    jb .walk_done
    lea eax, [esi + ecx]
    cmp eax, edi
    ja .walk_done

    mov al, [esi + 1]               ; bDescriptorType
    cmp al, 4                       ; Interface Descriptor
    je .on_iface
    cmp al, 5                       ; Endpoint Descriptor
    je .on_ep
    jmp .walk_next

.on_iface:
    cmp ecx, 9
    jb .walk_next
    mov al, [esi + 2]
    mov [g_cur_if_num], al
    mov al, [esi + 5]
    mov [g_cur_if_cls], al
    mov al, [esi + 6]
    mov [g_cur_if_sub], al
    mov al, [esi + 7]
    mov [g_cur_if_pro], al
    jmp .walk_next

.on_ep:
    cmp ecx, 7
    jb .walk_next
    mov al, [esi + 2]               ; bEndpointAddress
    mov dl, [esi + 3]               ; bmAttributes
    and dl, 0x03
    movzx ebx, word [esi + 4]       ; wMaxPacketSize
    and ebx, 0x07FF
    test ebx, ebx
    jnz .ep_mps_ok
    mov ebx, 8
.ep_mps_ok:

    ; Check HID Boot Keyboard (03/01/01) Interrupt IN
    cmp byte [g_cur_if_cls], 0x03
    jne .chk_msc
    cmp byte [g_cur_if_sub], 0x01
    jne .walk_next
    cmp dl, 3                       ; Interrupt
    jne .walk_next
    test al, 0x80                   ; IN
    jz .walk_next

    cmp byte [g_cur_if_pro], 0x01
    jne .chk_mouse
    cmp byte [g_kbd_present], 0
    jne .walk_next
    and al, 0x0F
    mov [g_tmp_kbd_ep], al
    mov [g_tmp_kbd_mps], bx
    mov al, [g_cur_if_num]
    mov [g_tmp_kbd_if], al
    mov byte [g_found_kbd], 1
    jmp .walk_next

.chk_mouse:
    cmp byte [g_cur_if_pro], 0x02
    jne .walk_next
    cmp byte [g_mouse_present], 0
    jne .walk_next
    and al, 0x0F
    mov [g_tmp_mouse_ep], al
    mov [g_tmp_mouse_mps], bx
    mov al, [g_cur_if_num]
    mov [g_tmp_mouse_if], al
    mov byte [g_found_mouse], 1
    jmp .walk_next

.chk_msc:
    ; Check Mass Storage BOT (08/06/50) Bulk IN & Bulk OUT
    cmp byte [g_cur_if_cls], 0x08
    jne .walk_next
    cmp byte [g_cur_if_sub], 0x06
    jne .walk_next
    cmp byte [g_cur_if_pro], 0x50
    jne .walk_next
    cmp byte [g_msc_present], 0
    jne .walk_next
    cmp dl, 2                       ; Bulk
    jne .walk_next

    mov [g_tmp_msc_mps], bx
    test al, 0x80
    jz .msc_out
    and al, 0x0F
    mov [g_tmp_msc_in], al
    jmp .chk_msc_both
.msc_out:
    and al, 0x0F
    mov [g_tmp_msc_out], al
.chk_msc_both:
    cmp byte [g_tmp_msc_in], 0
    je .walk_next
    cmp byte [g_tmp_msc_out], 0
    je .walk_next
    mov byte [g_found_msc], 1

.walk_next:
    add esi, ecx
    jmp .walk_loop

.walk_done:
    ; Only configure device if we matched a supported class
    mov al, [g_found_kbd]
    or al, [g_found_mouse]
    or al, [g_found_msc]
    jz .en_done

    ; 6. SET_CONFIGURATION(g_en_cfgval)
    mov edi, [g_buf_virt]
    movzx eax, byte [g_en_cfgval]
    shl eax, 16
    or eax, 0x00000900              ; bmReq=0x00, bReq=0x09 (SET_CONFIG)
    mov [edi + BUF_SETUP_OFF + 0], eax
    mov dword [edi + BUF_SETUP_OFF + 4], 0x00000000
    mov al, [g_en_addr]
    mov [g_x_addr], al
    mov al, [g_en_mps]
    mov [g_x_mps], al
    mov al, [g_en_ls]
    mov [g_x_ls], al
    mov byte [g_x_dir_in], 0
    mov dword [g_x_len], 0
    call usb_ctrl_xfer
    test eax, eax
    jz .en_done

    ; 7a. Activate HID Keyboard
    cmp byte [g_found_kbd], 0
    je .act_mouse
    mov al, [g_tmp_kbd_if]
    call hid_set_boot_idle
    mov al, [g_en_addr]
    mov [g_kbd_addr], al
    mov al, [g_en_ls]
    mov [g_kbd_ls], al
    mov al, [g_tmp_kbd_ep]
    mov [g_kbd_ep], al
    mov ax, [g_tmp_kbd_mps]
    cmp ax, 8
    jbe .kmps_ok
    mov ax, 8
.kmps_ok:
    mov [g_kbd_mps], ax
    mov byte [g_kbd_toggle], 0
    mov byte [g_kbd_present], 1
    call arm_kbd_td

.act_mouse:
    ; 7b. Activate HID Mouse
    cmp byte [g_found_mouse], 0
    je .act_msc
    mov al, [g_tmp_mouse_if]
    call hid_set_boot_idle
    mov al, [g_en_addr]
    mov [g_mouse_addr], al
    mov al, [g_en_ls]
    mov [g_mouse_ls], al
    mov al, [g_tmp_mouse_ep]
    mov [g_mouse_ep], al
    mov ax, [g_tmp_mouse_mps]
    cmp ax, 4
    jbe .mmps_ok
    mov ax, 4
.mmps_ok:
    mov [g_mouse_mps], ax
    mov byte [g_mouse_toggle], 0
    mov byte [g_mouse_present], 1
    call arm_mouse_td

.act_msc:
    ; 7c. Activate Bulk-Only Mass Storage
    cmp byte [g_found_msc], 0
    je .en_done
    mov al, [g_en_addr]
    mov [g_msc_addr], al
    mov al, [g_en_ls]
    mov [g_msc_ls], al
    mov al, [g_en_mps]
    mov [g_msc_ep0_mps], al
    mov al, [g_tmp_msc_in]
    mov [g_msc_ep_in], al
    mov al, [g_tmp_msc_out]
    mov [g_msc_ep_out], al
    mov ax, [g_tmp_msc_mps]
    cmp ax, 64
    jbe .bmps_ok
    mov ax, 64
.bmps_ok:
    mov [g_msc_mps], ax
    mov byte [g_msc_tog_in], 0
    mov byte [g_msc_tog_out], 0
    call msc_probe_capacity

.en_done:
    pop edi
    pop esi
    pop ebx
    ret

; ============================================================================
; 1-Tier USB 1.1 External Hub Support (so QEMU can attach >2 devices)
; ============================================================================
setup_usb_hub:
    push ebx
    push esi
    push edi

    cmp byte [g_in_hub], 0          ; limit to 1 hub tier (no recursion)
    jne .hub_done
    mov byte [g_in_hub], 1

    mov al, [g_en_addr]
    mov [g_hub_addr], al
    mov al, [g_en_mps]
    mov [g_hub_mps], al
    mov al, [g_en_ls]
    mov [g_hub_ls], al

    ; SET_CONFIGURATION(g_en_cfgval)
    mov edi, [g_buf_virt]
    movzx eax, byte [g_en_cfgval]
    shl eax, 16
    or eax, 0x00000900
    mov [edi + BUF_SETUP_OFF + 0], eax
    mov dword [edi + BUF_SETUP_OFF + 4], 0x00000000
    mov al, [g_hub_addr]
    mov [g_x_addr], al
    mov al, [g_hub_mps]
    mov [g_x_mps], al
    mov al, [g_hub_ls]
    mov [g_x_ls], al
    mov byte [g_x_dir_in], 0
    mov dword [g_x_len], 0
    call usb_ctrl_xfer
    test eax, eax
    jz .hub_exit

    ; GET_DESCRIPTOR(Hub = 0x29, len=9)
    mov edi, [g_buf_virt]
    mov dword [edi + BUF_SETUP_OFF + 0], 0x290006A0
    mov dword [edi + BUF_SETUP_OFF + 4], 0x00090000
    mov byte [g_x_dir_in], 1
    mov dword [g_x_len], 9
    call usb_ctrl_xfer
    test eax, eax
    jz .hub_exit

    mov edi, [g_buf_virt]
    movzx ebx, byte [edi + BUF_DATA_OFF + 2]  ; bNbrPorts
    cmp ebx, 1
    jb .hub_exit
    cmp ebx, 6
    jbe .hub_cnt_ok
    mov ebx, 6
.hub_cnt_ok:
    mov [g_hub_ports], bl

    ; Power on all hub ports (SET_FEATURE PORT_POWER=8)
    mov esi, 1
.pwr_loop:
    mov edi, [g_buf_virt]
    mov dword [edi + BUF_SETUP_OFF + 0], 0x00080323
    mov [edi + BUF_SETUP_OFF + 4], esi
    mov al, [g_hub_addr]
    mov [g_x_addr], al
    mov al, [g_hub_mps]
    mov [g_x_mps], al
    mov al, [g_hub_ls]
    mov [g_x_ls], al
    mov byte [g_x_dir_in], 0
    mov dword [g_x_len], 0
    call usb_ctrl_xfer
    inc esi
    movzx eax, byte [g_hub_ports]
    cmp esi, eax
    jbe .pwr_loop

    mov eax, 40
    call delay_ms

    ; Probe each downstream hub port
    mov esi, 1
.hport_loop:
    ; GET_PORT_STATUS (bmReq=0xA3, bReq=0, wVal=0, wIdx=port, wLen=4)
    mov edi, [g_buf_virt]
    mov dword [edi + BUF_SETUP_OFF + 0], 0x000000A3
    mov eax, 0x00040000
    or eax, esi
    mov [edi + BUF_SETUP_OFF + 4], eax
    mov al, [g_hub_addr]
    mov [g_x_addr], al
    mov al, [g_hub_mps]
    mov [g_x_mps], al
    mov al, [g_hub_ls]
    mov [g_x_ls], al
    mov byte [g_x_dir_in], 1
    mov dword [g_x_len], 4
    call usb_ctrl_xfer
    test eax, eax
    jz .hport_next

    mov edi, [g_buf_virt]
    movzx eax, word [edi + BUF_DATA_OFF]
    test eax, 0x0001                ; PORT_CONNECTION?
    jz .hport_next

    ; SET_FEATURE(PORT_RESET = 4)
    mov dword [edi + BUF_SETUP_OFF + 0], 0x00040323
    mov [edi + BUF_SETUP_OFF + 4], esi
    mov byte [g_x_dir_in], 0
    mov dword [g_x_len], 0
    call usb_ctrl_xfer
    mov eax, 55
    call delay_ms

    ; CLEAR_FEATURE(C_PORT_RESET = 20)
    mov edi, [g_buf_virt]
    mov dword [edi + BUF_SETUP_OFF + 0], 0x00140123
    mov [edi + BUF_SETUP_OFF + 4], esi
    mov byte [g_x_dir_in], 0
    mov dword [g_x_len], 0
    call usb_ctrl_xfer
    mov eax, 10
    call delay_ms

    ; Re-read GET_PORT_STATUS to verify enabled & Low-Speed bit (bit 9)
    mov edi, [g_buf_virt]
    mov dword [edi + BUF_SETUP_OFF + 0], 0x000000A3
    mov eax, 0x00040000
    or eax, esi
    mov [edi + BUF_SETUP_OFF + 4], eax
    mov byte [g_x_dir_in], 1
    mov dword [g_x_len], 4
    call usb_ctrl_xfer
    test eax, eax
    jz .hport_next

    mov edi, [g_buf_virt]
    movzx eax, word [edi + BUF_DATA_OFF]
    test eax, 0x0002                ; PORT_ENABLE?
    jz .hport_next

    xor ecx, ecx
    test eax, 0x0200                ; PORT_LOW_SPEED?
    jz .hp_fs
    mov ecx, 1
.hp_fs:
    push esi
    mov eax, ecx
    call enumerate_device
    pop esi

.hport_next:
    inc esi
    movzx eax, byte [g_hub_ports]
    cmp esi, eax
    jbe .hport_loop

.hub_exit:
    mov byte [g_in_hub], 0
.hub_done:
    pop edi
    pop esi
    pop ebx
    ret

; ============================================================================
; HID Boot Protocol Setup: SET_PROTOCOL(0) + SET_IDLE(0)
; al = interface number; uses current g_en_*
; ============================================================================
hid_set_boot_idle:
    push ebx
    movzx ebx, al
    mov edi, [g_buf_virt]

    ; SET_PROTOCOL(0 = Boot): bmReq=0x21, bReq=0x0B, wVal=0, wIdx=iface, wLen=0
    mov dword [edi + BUF_SETUP_OFF + 0], 0x00000B21
    mov [edi + BUF_SETUP_OFF + 4], ebx
    mov al, [g_en_addr]
    mov [g_x_addr], al
    mov al, [g_en_mps]
    mov [g_x_mps], al
    mov al, [g_en_ls]
    mov [g_x_ls], al
    mov byte [g_x_dir_in], 0
    mov dword [g_x_len], 0
    call usb_ctrl_xfer

    ; SET_IDLE(0): bmReq=0x21, bReq=0x0A, wVal=0, wIdx=iface, wLen=0
    mov edi, [g_buf_virt]
    mov dword [edi + BUF_SETUP_OFF + 0], 0x00000A21
    mov [edi + BUF_SETUP_OFF + 4], ebx
    mov byte [g_x_dir_in], 0
    mov dword [g_x_len], 0
    call usb_ctrl_xfer

    pop ebx
    ret

; ============================================================================
; Arm Periodic Interrupt IN TDs for Keyboard & Mouse
; ============================================================================
arm_kbd_td:
    mov edi, [g_sched_virt]
    mov dword [edi + QH_KBD_OFF + 4], 1

    mov dword [edi + TD_KBD_OFF + 0], 1       ; T=1
    mov eax, TD_CERR3 | TD_ACTIVE
    cmp byte [g_kbd_ls], 0
    je .ak_fs
    or eax, TD_LS
.ak_fs:
    mov [edi + TD_KBD_OFF + 4], eax

    ; Token: PID_IN | (addr<<8) | (ep<<15) | (tog<<19) | ((mps-1)<<21)
    movzx eax, word [g_kbd_mps]
    dec eax
    shl eax, 21
    movzx ecx, byte [g_kbd_toggle]
    shl ecx, 19
    or eax, ecx
    movzx ecx, byte [g_kbd_ep]
    shl ecx, 15
    or eax, ecx
    movzx ecx, byte [g_kbd_addr]
    shl ecx, 8
    or eax, ecx
    or eax, PID_IN
    mov [edi + TD_KBD_OFF + 8], eax

    mov eax, [g_buf_phys]
    add eax, BUF_KBD_OFF
    mov [edi + TD_KBD_OFF + 12], eax

    mov eax, [g_sched_phys]
    add eax, TD_KBD_OFF
    mov [edi + QH_KBD_OFF + 4], eax
    ret

arm_mouse_td:
    mov edi, [g_sched_virt]
    mov dword [edi + QH_MOUSE_OFF + 4], 1

    mov dword [edi + TD_MOUSE_OFF + 0], 1     ; T=1
    mov eax, TD_CERR3 | TD_ACTIVE
    cmp byte [g_mouse_ls], 0
    je .am_fs
    or eax, TD_LS
.am_fs:
    mov [edi + TD_MOUSE_OFF + 4], eax

    movzx eax, word [g_mouse_mps]
    dec eax
    shl eax, 21
    movzx ecx, byte [g_mouse_toggle]
    shl ecx, 19
    or eax, ecx
    movzx ecx, byte [g_mouse_ep]
    shl ecx, 15
    or eax, ecx
    movzx ecx, byte [g_mouse_addr]
    shl ecx, 8
    or eax, ecx
    or eax, PID_IN
    mov [edi + TD_MOUSE_OFF + 8], eax

    mov eax, [g_buf_phys]
    add eax, BUF_MOUSE_OFF
    mov [edi + TD_MOUSE_OFF + 12], eax

    mov eax, [g_sched_phys]
    add eax, TD_MOUSE_OFF
    mov [edi + QH_MOUSE_OFF + 4], eax
    ret

; ============================================================================
; void cdecl uhci_poll(void) — Polls Completed HID KBD & Mouse Interrupt TDs
; ============================================================================
uhci_poll:
    push ebx
    push esi
    push edi

    ; --- 1. Poll HID Keyboard ---
    cmp byte [g_kbd_present], 0
    je .poll_mouse
    mov edi, [g_sched_virt]
    mov eax, [edi + TD_KBD_OFF + 4]
    test eax, TD_ACTIVE
    jnz .poll_mouse

    test eax, TD_ERR_MASK
    jnz .rearm_kbd
    call process_kbd_report
    xor byte [g_kbd_toggle], 1
.rearm_kbd:
    call arm_kbd_td

.poll_mouse:
    ; --- 2. Poll HID Mouse ---
    cmp byte [g_mouse_present], 0
    je .poll_done
    mov edi, [g_sched_virt]
    mov eax, [edi + TD_MOUSE_OFF + 4]
    test eax, TD_ACTIVE
    jnz .poll_done

    test eax, TD_ERR_MASK
    jnz .rearm_mouse

    mov esi, [g_buf_virt]
    movzx eax, byte [esi + BUF_MOUSE_OFF + 0]
    and eax, 0x07                   ; buttons: L=1, R=2, M=4
    movsx ebx, byte [esi + BUF_MOUSE_OFF + 1] ; dx
    movsx ecx, byte [esi + BUF_MOUSE_OFF + 2] ; dy

    push eax
    push ecx
    push ebx
    mov eax, [g_api_ptr]
    call [eax + API_INJ_MOUSE]
    add esp, 12

    xor byte [g_mouse_toggle], 1
.rearm_mouse:
    call arm_mouse_td

.poll_done:
    pop edi
    pop esi
    pop ebx
    ret

; ============================================================================
; HID Boot Keyboard Report -> Home ASCII / Hotkey Injector
; ============================================================================
process_kbd_report:
    push ebx
    push esi
    push edi

    mov esi, [g_buf_virt]
    add esi, BUF_KBD_OFF
    mov bl, [esi + 0]               ; modifiers

    ; Check each of the 6 key slots (bytes 2..7)
    mov ecx, 0
.k_slot:
    movzx eax, byte [esi + 2 + ecx]
    cmp al, 4
    jb .k_next

    ; Edge-detect: skip if key was already down in g_kbd_prev[0..5]
    push ecx
    mov edi, 0
.k_dup:
    cmp al, [g_kbd_prev + edi]
    je .k_already
    inc edi
    cmp edi, 6
    jb .k_dup
    pop ecx

    ; New keypress! Translate & inject
    push ecx
    push esi
    call translate_hid_key          ; al=usage, bl=mods -> al=home keyByte
    test al, al
    jz .k_no_inj
    movzx eax, al
    push eax
    mov edx, [g_api_ptr]
    call [edx + API_INJ_KEY]
    add esp, 4
.k_no_inj:
    pop esi
    pop ecx
    jmp .k_next

.k_already:
    pop ecx
.k_next:
    inc ecx
    cmp ecx, 6
    jb .k_slot

    ; Save current 6 keycodes into g_kbd_prev
    mov ecx, 0
.k_save:
    mov al, [esi + 2 + ecx]
    mov [g_kbd_prev + ecx], al
    inc ecx
    cmp ecx, 6
    jb .k_save

    pop edi
    pop esi
    pop ebx
    ret

; Input: al = HID Usage ID, bl = modifier byte -> Output: al = Home key token
translate_hid_key:
    cmp al, 0x39                    ; Caps Lock
    jne .not_caps
    xor byte [g_kbd_caps], 1
    xor al, al
    ret
.not_caps:
    ; Alt hotkeys (LAlt=0x04, RAlt=0x40)
    test bl, 0x44
    jz .not_alt
    cmp al, 0x0B                    ; Alt+H -> Main
    je .hk_home
    cmp al, 0x17                    ; Alt+T -> TaskMgr
    je .hk_tmgr
    cmp al, 0x11                    ; Alt+N -> Cycle
    je .hk_cyc
    cmp al, 0x2B                    ; Alt+Tab -> Cycle
    je .hk_cyc
    cmp al, 0x29                    ; Alt+Esc -> Cycle
    je .hk_cyc
    xor al, al
    ret
.hk_home:
    mov al, 0x81
    ret
.hk_tmgr:
    mov al, 0x82
    ret
.hk_cyc:
    mov al, 0x8C
    ret

.not_alt:
    ; Ctrl combinations (LCtrl=0x01, RCtrl=0x10)
    test bl, 0x11
    jz .not_ctrl
    cmp al, 0x06                    ; Ctrl+C
    je .ct_c
    cmp al, 0x0B                    ; Ctrl+H
    je .ct_h
    cmp al, 0x0E                    ; Ctrl+K
    je .ct_k
    cmp al, 0x14                    ; Ctrl+Q
    je .ct_q
    cmp al, 0x16                    ; Ctrl+S
    je .ct_s
    xor al, al
    ret
.ct_c:
    mov al, 3
    ret
.ct_h:
    mov al, 8
    ret
.ct_k:
    mov al, 11
    ret
.ct_q:
    mov al, 17
    ret
.ct_s:
    mov al, 19
    ret

.not_ctrl:
    ; Navigation keys 0x4A..0x52
    cmp al, 0x4A
    jb .std_key
    cmp al, 0x52
    ja .no_key
    sub al, 0x4A
    movzx edx, al
    mov al, [hid_nav_tbl + edx]
    ret

.std_key:
    cmp al, 0x04
    jb .no_key
    cmp al, 0x38
    ja .no_key

    ; Letters 0x04..0x1D honor Shift XOR CapsLock
    cmp al, 0x1D
    ja .non_alpha
    mov dl, bl
    and dl, 0x22                    ; LShift | RShift
    setnz dl
    xor dl, [g_kbd_caps]
    movzx eax, al
    test dl, dl
    jz .alpha_lo
    mov al, [hid_upper + eax - 4]
    ret
.alpha_lo:
    mov al, [hid_lower + eax - 4]
    ret

.non_alpha:
    movzx eax, al
    test bl, 0x22
    jz .na_lo
    mov al, [hid_upper + eax - 4]
    ret
.na_lo:
    mov al, [hid_lower + eax - 4]
    ret

.no_key:
    xor al, al
    ret

; ============================================================================
; Synchronous UHCI Control Transfer (Setup + Data* + Status)
; Uses g_x_addr, g_x_mps, g_x_ls, g_x_dir_in, g_x_len, BUF_SETUP, BUF_DATA
; Returns 1 on success, 0 on error/timeout.
; ============================================================================
usb_ctrl_xfer:
    push ebx
    push esi
    push edi

    mov edi, [g_sched_virt]
    add edi, TD_POOL_OFF            ; current TD virt
    mov esi, [g_sched_phys]
    add esi, TD_POOL_OFF            ; current TD phys
    xor ebx, ebx                    ; td_count

    ; Status template
    mov edx, TD_CERR3 | TD_ACTIVE
    cmp byte [g_x_ls], 0
    je .cx_fs
    or edx, TD_LS
.cx_fs:
    mov [g_td_stat_tpl], edx

    ; --- 1. SETUP TD (8 bytes, toggle=0) ---
    lea eax, [esi + 32]
    or eax, 0x04                    ; Vf=1
    mov [edi + 0], eax
    mov [edi + 4], edx
    movzx eax, byte [g_x_addr]
    shl eax, 8
    or eax, (7 << 21) | PID_SETUP
    mov [edi + 8], eax
    mov eax, [g_buf_phys]
    add eax, BUF_SETUP_OFF
    mov [edi + 12], eax
    add edi, 32
    add esi, 32
    inc ebx

    ; --- 2. DATA TDs (if g_x_len > 0) ---
    mov ecx, [g_x_len]
    test ecx, ecx
    jz .cx_status

    mov byte [g_x_tog], 1
    mov dword [g_x_off], 0
    movzx eax, byte [g_x_mps]
    test eax, eax
    jnz .cx_data_loop
    mov eax, 8
    mov [g_x_mps], al

.cx_data_loop:
    movzx eax, byte [g_x_mps]
    cmp ecx, eax
    jae .cx_take_ok
    mov eax, ecx
.cx_take_ok:
    ; eax = chunk bytes (1..64)
    lea edx, [esi + 32]
    or edx, 0x04
    mov [edi + 0], edx
    mov edx, [g_td_stat_tpl]
    mov [edi + 4], edx

    push eax                        ; save chunk
    dec eax
    shl eax, 21
    movzx edx, byte [g_x_tog]
    shl edx, 19
    or eax, edx
    movzx edx, byte [g_x_addr]
    shl edx, 8
    or eax, edx
    cmp byte [g_x_dir_in], 0
    je .cx_out_pid
    or eax, PID_IN
    jmp .cx_pid_set
.cx_out_pid:
    or eax, PID_OUT
.cx_pid_set:
    mov [edi + 8], eax

    mov eax, [g_buf_phys]
    add eax, BUF_DATA_OFF
    add eax, [g_x_off]
    mov [edi + 12], eax

    pop eax
    add [g_x_off], eax
    sub ecx, eax
    xor byte [g_x_tog], 1
    add edi, 32
    add esi, 32
    inc ebx
    cmp ebx, 60
    jae .cx_status
    test ecx, ecx
    jnz .cx_data_loop

.cx_status:
    ; --- 3. STATUS TD (0 bytes -> MaxLen=0x7FF, toggle=1) ---
    mov dword [edi + 0], 1          ; T=1
    mov edx, [g_td_stat_tpl]
    mov [edi + 4], edx

    mov eax, (0x7FF << 21) | (1 << 19)
    movzx edx, byte [g_x_addr]
    shl edx, 8
    or eax, edx
    cmp dword [g_x_len], 0
    je .cx_st_in
    cmp byte [g_x_dir_in], 0
    je .cx_st_in
    or eax, PID_OUT
    jmp .cx_st_pid
.cx_st_in:
    or eax, PID_IN
.cx_st_pid:
    mov [edi + 8], eax
    mov dword [edi + 12], 0
    inc ebx

    mov ecx, ebx
    call uhci_exec_chain
    test eax, eax
    jnz .cx_fail
    mov eax, 1
    jmp .cx_done
.cx_fail:
    xor eax, eax
.cx_done:
    pop edi
    pop esi
    pop ebx
    ret

; ============================================================================
; Synchronous UHCI Bulk Transfer (for Mass Storage BOT)
; eax = PID (PID_IN / PID_OUT), ebx = buf_phys, ecx = len
; dl = ep_num, esi = ptr to toggle byte
; Returns: 0 = OK, -2 = STALL, -1 = timeout/other error
; ============================================================================
usb_bulk_xfer:
    push ebp
    mov ebp, esp
    push ebx
    push esi
    push edi

    mov [g_bk_pid], al
    mov [g_bk_buf], ebx
    mov [g_bk_ep], dl
    mov [g_bk_togptr], esi

    mov edi, [g_sched_virt]
    add edi, TD_POOL_OFF
    mov esi, [g_sched_phys]
    add esi, TD_POOL_OFF
    xor ebx, ebx                    ; td_count

    mov edx, TD_CERR3 | TD_ACTIVE
    cmp byte [g_msc_ls], 0
    je .bk_fs
    or edx, TD_LS
.bk_fs:
    mov [g_td_stat_tpl], edx

    movzx edx, word [g_msc_mps]
    test edx, edx
    jnz .bk_loop
    mov edx, 64

.bk_loop:
    mov eax, edx                    ; chunk = min(ecx, mps)
    cmp ecx, eax
    jae .bk_take
    mov eax, ecx
.bk_take:
    ; Last TD?
    cmp ecx, eax
    je .bk_last_lnk
    lea ebp, [esi + 32]
    or ebp, 0x04
    mov [edi + 0], ebp
    jmp .bk_lnk_done
.bk_last_lnk:
    mov dword [edi + 0], 1          ; T=1
.bk_lnk_done:

    mov ebp, [g_td_stat_tpl]
    mov [edi + 4], ebp

    push eax                        ; save chunk
    dec eax
    shl eax, 21
    mov ebp, [g_bk_togptr]
    movzx ebp, byte [ebp]
    shl ebp, 19
    or eax, ebp
    movzx ebp, byte [g_bk_ep]
    shl ebp, 15
    or eax, ebp
    movzx ebp, byte [g_msc_addr]
    shl ebp, 8
    or eax, ebp
    or al, [g_bk_pid]
    mov [edi + 8], eax

    mov eax, [g_bk_buf]
    mov [edi + 12], eax

    pop eax
    add [g_bk_buf], eax
    sub ecx, eax
    mov ebp, [g_bk_togptr]
    xor byte [ebp], 1

    add edi, 32
    add esi, 32
    inc ebx
    cmp ebx, 64
    jae .bk_run
    test ecx, ecx
    jnz .bk_loop

.bk_run:
    mov ecx, ebx
    call uhci_exec_chain

    pop edi
    pop esi
    pop ebx
    pop ebp
    ret

; ============================================================================
; int uhci_exec_chain(ecx = td_count)
; Submits TD_POOL to QH_CTRL, waits up to 500 ms, verifies every TD.
; Returns: 0 = OK, -2 = STALL, -1 = timeout/error
; ============================================================================
uhci_exec_chain:
    push ebx
    push esi
    push edi

    mov ebx, ecx                    ; save td_count
    mov edi, [g_sched_virt]
    mov esi, [g_sched_phys]
    add esi, TD_POOL_OFF

    ; Submit chain to QH_CTRL
    mov [edi + QH_CTRL_OFF + 4], esi

    ; Wait up to 500 ms using PIT Ch0
    mov eax, 500
    mov ecx, PIT_PER_MS
    mul ecx
    mov esi, eax                    ; remaining PIT half-ticks
    call pit_read_ch0
    movzx ecx, ax                   ; last PIT count

.wait_loop:
    mov eax, [edi + QH_CTRL_OFF + 4]
    test eax, 1                     ; Terminate -> chain completed!
    jnz .chain_done

    ; Check if active TD faulted (Active=0 & Err!=0)
    and eax, 0xFFFFFFF0
    sub eax, [g_sched_phys]
    cmp eax, TD_POOL_OFF
    jb .chk_time
    cmp eax, 0x0900
    jae .chk_time
    mov edx, [edi + eax + 4]
    test edx, TD_ACTIVE
    jnz .chk_time
    test edx, TD_ERR_MASK
    jnz .chain_done

.chk_time:
    test esi, esi
    jle .chain_done

    call pit_read_ch0
    movzx eax, ax
    cmp eax, ecx
    jbe .w_nowrap
    mov edx, ecx
    add edx, PIT_RELOAD
    sub edx, eax
    jmp .w_sub
.w_nowrap:
    mov edx, ecx
    sub edx, eax
.w_sub:
    mov ecx, eax
    cmp edx, PIT_RELOAD
    jbe .w_ok
    mov edx, 1
.w_ok:
    sub esi, edx
    jmp .wait_loop

.chain_done:
    ; Unlink chain from QH_CTRL immediately
    mov dword [edi + QH_CTRL_OFF + 4], 1

    ; Verify every TD finished inactive with no fatal errors
    add edi, TD_POOL_OFF
    xor ecx, ecx
.ver_loop:
    mov eax, [edi + 4]
    test eax, TD_STALLED
    jnz .ret_stall
    test eax, TD_ACTIVE | TD_ERR_MASK
    jnz .ret_err
    add edi, 32
    inc ecx
    cmp ecx, ebx
    jb .ver_loop

    xor eax, eax
    jmp .ex_done

.ret_stall:
    mov eax, -2
    jmp .ex_done
.ret_err:
    mov eax, -1
.ex_done:
    pop edi
    pop esi
    pop ebx
    ret

; ============================================================================
; USB Mass Storage Bulk-Only Transport (BOT) SCSI Engine
; ============================================================================
msc_clear_halt:
    ; al = endpoint address (with bit 7 = dir)
    push ebx
    movzx ebx, al
    mov edi, [g_buf_virt]
    mov dword [edi + BUF_SETUP_OFF + 0], 0x00000102  ; CLEAR_FEATURE(HALT)
    mov [edi + BUF_SETUP_OFF + 4], ebx
    mov al, [g_msc_addr]
    mov [g_x_addr], al
    mov al, [g_msc_ep0_mps]
    mov [g_x_mps], al
    mov al, [g_msc_ls]
    mov [g_x_ls], al
    mov byte [g_x_dir_in], 0
    mov dword [g_x_len], 0
    call usb_ctrl_xfer
    pop ebx
    ret

; Executes a BOT command already populated in BUF_CBW[15..30]
; Input: eax = data_len, bl = flags (0x80=IN, 0x00=OUT), cl = cdb_len
; Returns: 1 = CSW OK (status 0), 0 = failed
msc_bot_cmd:
    push ebx
    push esi
    push edi

    mov [g_bot_dlen], eax
    mov [g_bot_flg], bl

    mov edi, [g_buf_virt]
    add edi, BUF_CBW_OFF
    mov dword [edi + 0], 0x43425355 ; "USBC"
    mov edx, [g_cbw_tag]
    inc dword [g_cbw_tag]
    mov [g_cur_tag], edx
    mov [edi + 4], edx
    mov [edi + 8], eax              ; dCBWDataTransferLength
    mov [edi + 12], bl              ; bmCBWFlags
    mov byte [edi + 13], 0          ; LUN 0
    mov [edi + 14], cl              ; bCBWCBLength

    ; 1. Send 31-byte CBW (Bulk OUT)
    mov eax, PID_OUT
    mov ebx, [g_buf_phys]
    add ebx, BUF_CBW_OFF
    mov ecx, 31
    mov dl, [g_msc_ep_out]
    mov esi, g_msc_tog_out
    call usb_bulk_xfer
    test eax, eax
    jnz .bot_fail

    ; 2. Data Stage (if g_bot_dlen > 0)
    mov ecx, [g_bot_dlen]
    test ecx, ecx
    jz .bot_csw

    mov ebx, [g_buf_phys]
    add ebx, BUF_DATA_OFF
    test byte [g_bot_flg], 0x80
    jz .bot_data_out

    mov eax, PID_IN
    mov dl, [g_msc_ep_in]
    mov esi, g_msc_tog_in
    call usb_bulk_xfer
    cmp eax, -2
    jne .bot_d_chk
    mov al, [g_msc_ep_in]
    or al, 0x80
    call msc_clear_halt
    mov byte [g_msc_tog_in], 0
    jmp .bot_csw

.bot_data_out:
    mov eax, PID_OUT
    mov dl, [g_msc_ep_out]
    mov esi, g_msc_tog_out
    call usb_bulk_xfer
    cmp eax, -2
    jne .bot_d_chk
    mov al, [g_msc_ep_out]
    call msc_clear_halt
    mov byte [g_msc_tog_out], 0
    jmp .bot_csw

.bot_d_chk:
    test eax, eax
    jnz .bot_fail

.bot_csw:
    ; 3. Read 13-byte CSW (Bulk IN)
    mov eax, PID_IN
    mov ebx, [g_buf_phys]
    add ebx, BUF_CSW_OFF
    mov ecx, 13
    mov dl, [g_msc_ep_in]
    mov esi, g_msc_tog_in
    call usb_bulk_xfer
    cmp eax, -2
    jne .csw_chk
    ; Retry CSW once after clearing halt
    mov al, [g_msc_ep_in]
    or al, 0x80
    call msc_clear_halt
    mov byte [g_msc_tog_in], 0
    mov eax, PID_IN
    mov ebx, [g_buf_phys]
    add ebx, BUF_CSW_OFF
    mov ecx, 13
    mov dl, [g_msc_ep_in]
    mov esi, g_msc_tog_in
    call usb_bulk_xfer
.csw_chk:
    test eax, eax
    jnz .bot_fail

    mov edi, [g_buf_virt]
    add edi, BUF_CSW_OFF
    cmp dword [edi + 0], 0x53425355 ; "USBS"
    jne .bot_fail
    mov eax, [g_cur_tag]
    cmp [edi + 4], eax
    jne .bot_fail
    cmp byte [edi + 12], 0          ; bCSWStatus == Passed
    jne .bot_fail

    mov eax, 1
    jmp .bot_done
.bot_fail:
    xor eax, eax
.bot_done:
    pop edi
    pop esi
    pop ebx
    ret

msc_zero_cdb:
    mov edi, [g_buf_virt]
    add edi, BUF_CBW_OFF + 15
    xor eax, eax
    mov [edi + 0], eax
    mov [edi + 4], eax
    mov [edi + 8], eax
    mov [edi + 12], eax
    ret

msc_probe_capacity:
    push ebx
    push edi

    ; Up to 3 retries of TEST UNIT READY (+ REQUEST SENSE on check condition)
    mov ebx, 3
.tur_loop:
    call msc_zero_cdb               ; CDB[0] = 0x00 (TEST UNIT READY)
    xor eax, eax
    xor bl, bl
    mov cl, 6
    push ebx
    call msc_bot_cmd
    pop ebx
    test eax, eax
    jnz .do_cap

    ; Issue REQUEST SENSE (0x03, 18 bytes) to clear Unit Attention
    call msc_zero_cdb
    mov edi, [g_buf_virt]
    mov byte [edi + BUF_CBW_OFF + 15], 0x03
    mov byte [edi + BUF_CBW_OFF + 19], 18
    mov eax, 18
    mov bl, 0x80
    mov cl, 6
    push ebx
    call msc_bot_cmd
    pop ebx

    dec ebx
    jnz .tur_loop

.do_cap:
    ; SCSI READ CAPACITY (10): CDB[0] = 0x25, returns 8 bytes BE
    call msc_zero_cdb
    mov edi, [g_buf_virt]
    mov byte [edi + BUF_CBW_OFF + 15], 0x25
    mov eax, 8
    mov bl, 0x80
    mov cl, 10
    call msc_bot_cmd
    test eax, eax
    jz .cap_done

    mov edi, [g_buf_virt]
    mov eax, [edi + BUF_DATA_OFF + 4] ; block_size (BE)
    bswap eax
    cmp eax, 512
    jne .cap_done

    mov eax, [edi + BUF_DATA_OFF + 0] ; last_lba (BE)
    bswap eax
    inc eax
    mov [g_msc_sectors], eax
    mov byte [g_msc_present], 1

.cap_done:
    pop edi
    pop ebx
    ret

; ============================================================================
; int cdecl uhci_msc_read_sec(uint32_t lba, void *dst512) -> 1 OK / 0 fail
; ============================================================================
uhci_msc_read_sec:
    push ebp
    mov ebp, esp
    push ebx
    push esi
    push edi

    cmp byte [g_msc_present], 0
    je .rd_fail
    mov eax, [ebp + 8]              ; lba
    cmp eax, [g_msc_sectors]
    jae .rd_fail

    call msc_zero_cdb
    mov edi, [g_buf_virt]
    mov byte [edi + BUF_CBW_OFF + 15], 0x28  ; READ(10)
    mov eax, [ebp + 8]
    bswap eax
    mov [edi + BUF_CBW_OFF + 17], eax        ; LBA (BE)
    mov byte [edi + BUF_CBW_OFF + 23], 1     ; 1 sector

    mov eax, 512
    mov bl, 0x80                    ; IN
    mov cl, 10
    call msc_bot_cmd
    test eax, eax
    jz .rd_fail

    mov esi, [g_buf_virt]
    add esi, BUF_DATA_OFF
    mov edi, [ebp + 12]
    mov ecx, 128
    cld
    rep movsd

    mov eax, 1
    jmp .rd_done
.rd_fail:
    xor eax, eax
.rd_done:
    pop edi
    pop esi
    pop ebx
    pop ebp
    ret

; ============================================================================
; int cdecl uhci_msc_write_sec(uint32_t lba, const void *src512) -> 1 OK / 0 fail
; ============================================================================
uhci_msc_write_sec:
    push ebp
    mov ebp, esp
    push ebx
    push esi
    push edi

    cmp byte [g_msc_present], 0
    je .wr_fail
    mov eax, [ebp + 8]
    cmp eax, [g_msc_sectors]
    jae .wr_fail

    mov esi, [ebp + 12]
    mov edi, [g_buf_virt]
    add edi, BUF_DATA_OFF
    mov ecx, 128
    cld
    rep movsd

    call msc_zero_cdb
    mov edi, [g_buf_virt]
    mov byte [edi + BUF_CBW_OFF + 15], 0x2A  ; WRITE(10)
    mov eax, [ebp + 8]
    bswap eax
    mov [edi + BUF_CBW_OFF + 17], eax
    mov byte [edi + BUF_CBW_OFF + 23], 1

    mov eax, 512
    xor bl, bl                      ; OUT
    mov cl, 10
    call msc_bot_cmd
    test eax, eax
    jz .wr_fail

    mov eax, 1
    jmp .wr_done
.wr_fail:
    xor eax, eax
.wr_done:
    pop edi
    pop esi
    pop ebx
    pop ebp
    ret

; ============================================================================
; uint32_t cdecl uhci_get_info(uint32_t what)
; what=0: bit0=present, bit1=kbd, bit2=mouse, bit3=msc, 8..15=devs, 16..31=iobase
; what=1: MSC total 512-byte sectors
; ============================================================================
uhci_get_info:
    mov eax, [esp + 4]
    cmp eax, 1
    je .gi_secs

    mov eax, 1
    cmp byte [g_kbd_present], 0
    je .gi_nk
    or eax, 0x02
.gi_nk:
    cmp byte [g_mouse_present], 0
    je .gi_nm
    or eax, 0x04
.gi_nm:
    cmp byte [g_msc_present], 0
    je .gi_ns
    or eax, 0x08
.gi_ns:
    movzx ecx, byte [g_dev_count]
    shl ecx, 8
    or eax, ecx
    movzx ecx, word [g_io_base]
    shl ecx, 16
    or eax, ecx
    ret

.gi_secs:
    mov eax, [g_msc_sectors]
    ret

; ============================================================================
; PIT Channel 0 Timing Helpers (Safe under both IF=0 and IF=1)
; ============================================================================
pit_read_ch0:
    pushfd
    cli
    xor al, al
    out PIT_CMD, al
    in al, PIT_CH0
    mov ah, al
    in al, PIT_CH0
    xchg al, ah
    popfd
    ret

delay_ms:
    push esi
    push edi
    mov ecx, PIT_PER_MS
    mul ecx
    mov esi, eax
    mov edi, 4000000
    call pit_read_ch0
    movzx ecx, ax
.dm_loop:
    test esi, esi
    jle .dm_done
    dec edi
    jz .dm_done
    call pit_read_ch0
    movzx eax, ax
    cmp eax, ecx
    jbe .dm_nowrap
    mov edx, ecx
    add edx, PIT_RELOAD
    sub edx, eax
    jmp .dm_sub
.dm_nowrap:
    mov edx, ecx
    sub edx, eax
.dm_sub:
    mov ecx, eax
    cmp edx, PIT_RELOAD
    jbe .dm_ok
    mov edx, 1
.dm_ok:
    sub esi, edx
    jmp .dm_loop
.dm_done:
    pop edi
    pop esi
    ret

align 4
code_end:

data_start:
drv_name:       db "UHCI", 0
                times 11 db 0

; USB HID Usage IDs 0x04..0x38 (Lowercase / Unshifted)
hid_lower:
    db "abcdefghijklmnopqrstuvwxyz"
    db "1234567890"
    db 10, 27, 8, 9, 32
    db "-", "=", "[", "]", 92, "#", ";", 39, 96, ",", ".", "/"

; USB HID Usage IDs 0x04..0x38 (Uppercase / Shifted)
hid_upper:
    db "ABCDEFGHIJKLMNOPQRSTUVWXYZ"
    db "!@#$%^&*()"
    db 10, 27, 8, 9, 32
    db "_", "+", "{", "}", "|", "~", ":", 34, "~", "<", ">", "?"

; USB HID Navigation Keys 0x4A..0x52 -> Home extended tokens
hid_nav_tbl:
    db 0x87, 0x8A, 0x89, 0x88, 0x8B, 0x86, 0x85, 0x84, 0x83
align 4
data_end:

; Uninitialized BSS (zero-filled by Pmm_AllocLowFrame)
g_api_ptr       equ data_end + 0    ; dd
g_fl_phys       equ data_end + 4    ; dd
g_fl_virt       equ data_end + 8    ; dd
g_sched_phys    equ data_end + 12   ; dd
g_sched_virt    equ data_end + 16   ; dd
g_buf_phys      equ data_end + 20   ; dd
g_buf_virt      equ data_end + 24   ; dd
g_scan_bus      equ data_end + 28   ; dd
g_scan_dev      equ data_end + 32   ; dd
g_scan_fn       equ data_end + 36   ; dd
g_scan_maxfn    equ data_end + 40   ; dd
g_io_base       equ data_end + 44   ; dw
g_irq           equ data_end + 46   ; db
g_dev_count     equ data_end + 47   ; db
g_next_addr     equ data_end + 48   ; db
g_in_hub        equ data_end + 49   ; db
g_hub_addr      equ data_end + 50   ; db
g_hub_mps       equ data_end + 51   ; db
g_hub_ls        equ data_end + 52   ; db
g_hub_ports     equ data_end + 53   ; db

g_en_ls         equ data_end + 54   ; db
g_en_mps        equ data_end + 55   ; db
g_en_addr       equ data_end + 56   ; db
g_en_devclass   equ data_end + 57   ; db
g_en_cfgval     equ data_end + 58   ; db
g_cur_if_num    equ data_end + 59   ; db
g_en_cfglen     equ data_end + 60   ; dd
g_cur_if_cls    equ data_end + 64   ; db
g_cur_if_sub    equ data_end + 65   ; db
g_cur_if_pro    equ data_end + 66   ; db
g_found_kbd     equ data_end + 67   ; db
g_found_mouse   equ data_end + 68   ; db
g_found_msc     equ data_end + 69   ; db
g_tmp_kbd_ep    equ data_end + 70   ; db
g_tmp_kbd_if    equ data_end + 71   ; db
g_tmp_kbd_mps   equ data_end + 72   ; dw
g_tmp_mouse_ep  equ data_end + 74   ; db
g_tmp_mouse_if  equ data_end + 75   ; db
g_tmp_mouse_mps equ data_end + 76   ; dw
g_tmp_msc_in    equ data_end + 78   ; db
g_tmp_msc_out   equ data_end + 79   ; db
g_tmp_msc_mps   equ data_end + 80   ; dw

g_kbd_present   equ data_end + 82   ; db
g_kbd_addr      equ data_end + 83   ; db
g_kbd_ls        equ data_end + 84   ; db
g_kbd_ep        equ data_end + 85   ; db
g_kbd_toggle    equ data_end + 86   ; db
g_kbd_caps      equ data_end + 87   ; db
g_kbd_mps       equ data_end + 88   ; dw
g_kbd_prev      equ data_end + 90   ; 6 bytes

g_mouse_present equ data_end + 96   ; db
g_mouse_addr    equ data_end + 97   ; db
g_mouse_ls      equ data_end + 98   ; db
g_mouse_ep      equ data_end + 99   ; db
g_mouse_toggle  equ data_end + 100  ; db
g_mouse_pad     equ data_end + 101  ; db
g_mouse_mps     equ data_end + 102  ; dw

g_msc_present   equ data_end + 104  ; db
g_msc_addr      equ data_end + 105  ; db
g_msc_ls        equ data_end + 106  ; db
g_msc_ep0_mps   equ data_end + 107  ; db
g_msc_ep_in     equ data_end + 108  ; db
g_msc_ep_out    equ data_end + 109  ; db
g_msc_tog_in    equ data_end + 110  ; db
g_msc_tog_out   equ data_end + 111  ; db
g_msc_mps       equ data_end + 112  ; dw
g_msc_sectors   equ data_end + 116  ; dd

g_x_addr        equ data_end + 120  ; db
g_x_mps         equ data_end + 121  ; db
g_x_ls          equ data_end + 122  ; db
g_x_dir_in      equ data_end + 123  ; db
g_x_tog         equ data_end + 124  ; db
g_bk_pid        equ data_end + 125  ; db
g_bk_ep         equ data_end + 126  ; db
g_bot_flg       equ data_end + 127  ; db
g_x_len         equ data_end + 128  ; dd
g_x_off         equ data_end + 132  ; dd
g_td_stat_tpl   equ data_end + 136  ; dd
g_bk_buf        equ data_end + 140  ; dd
g_bk_togptr     equ data_end + 144  ; dd
g_cbw_tag       equ data_end + 148  ; dd
g_cur_tag       equ data_end + 152  ; dd
g_bot_dlen      equ data_end + 156  ; dd
g_usb_ops       equ data_end + 160  ; 36 bytes
BSS_SIZE        equ 196
