\# Project Architecture Specification: Home  
\*\*Version:\*\* 1.2 (Self-Directing Handoff Spec)    
\*\*Status:\*\* Foundation Locked — Ready for Milestone 1

\---

\#\# 0\. AI Session & Handoff Protocol (Read First)  
\*Directives for the AI assistant operating on this document:\*  
1\. \*\*Single Source of Truth:\*\* Treat this document (\`home.md\`) as strict ground truth for all memory maps, register/calling conventions, hardware targets, and design rules. Do not deviate from locked decisions unless explicitly asked to revise them.  
2\. \*\*Scoped Execution:\*\* Focus strictly on the current active milestone requested by the user. Do not jump ahead into later subsystems unless needed to define a clean interface stub.  
3\. \*\*End-of-Session State Capture:\*\* Whenever a milestone, major feature, or debugging session reaches a stopping point, proactively generate an updated \*\*\`Implementation Log\` block\*\* (listing exact file paths, physical/virtual memory addresses, function signatures, structs, and any hardware quirks discovered) and prompt the user to copy-paste it into Section 7 of \`home.md\` before closing the chat.  
4\. \*\*Preventing Sprawl:\*\* If a chat grows long or shifts to a new subsystem, remind the user to save the updated \`home.md\` and start a fresh thread with the new spec.  
5\. \*\*Originality & Auditability (Zero Black Boxes):\*\* Write all higher-level subsystems (scheduler, \`HouseFS\`, \`.HXP\` loader, shell, and utilities) cleanly from scratch around Home's own design rather than copying or adapting third-party open-source OS codebases (only hardware-mandated register/port sequences such as GDT, IDT, PIC, PIT, PS/2, and ATA PIO follow standard PC specs). Never introduce undocumented hooks, hidden shortcuts, backdoors, or external binary blobs—every behavior must be explicit, plain-text, and directly auditable in source.

\---

\#\# 1\. Philosophy & Core Identity  
\- \*\*Name:\*\* Home (do not refer to it as "Home OS"; designed as a personal, safe, permanent digital dwelling rather than an abstract machine).  
\- \*\*Primary UX:\*\* Text-first, teleprinter-inspired command environment in VGA Text Mode (\`80x25\` default).  
\- \*\*Bottom-Up Console Convention (Apple II / Teleprinter Style):\*\*  
  \- \`CLEAR\` / boot initialization clears the \`80x25\` VGA buffer (\`0xB8000\`) and anchors the active prompt at \*\*Bottom-Left (\`Row 24, Col 0\`)\*\*.  
  \- Typing moves left-to-right across \`Row 24\`. Pressing Enter scrolls rows \`1..24\` upward into rows \`0..23\` and resets the active input prompt to \`Row 24, Col 0\`.  
\- \*\*Session & Multitasking Model:\*\*  
  \- Boots into \*\*Main Room / Shell (Task 0)\*\* — persistent interactive CLI (TeleBASIC-inspired command & scripting environment) that stays resident.  
  \- Launching any program spawns a \*\*new task with its own virtual 80x25 console buffer\*\*.  
  \- \*\*Native 101-Key Keyboard Hotkeys (IRQ1 Kernel Intercept):\*\*  
    \- \`Alt \+ Tab\` (or \`Alt \+ Esc\`): Jump directly to Main Shell (Task 0\) / cycle active terminals.  
    \- \`Alt \+ T\`: Summon the \*\*ASCII Task Manager\*\* (live view of all running tasks; select to switch focus).

\---

\#\# 2\. Target Hardware & Firmware  
\- \*\*Architecture:\*\* x86 32-bit (\`IA-32\`), \*\*i386 / i486DX2\*\* baseline.  
\- \*\*Reference Hardware:\*\* Intel 486DX2, 32 MB RAM, standard VGA (\`0xB8000\`), IDE/ATA PIO storage, PS/2 101-key AT keyboard.  
\- \*\*Emulators:\*\*  
  \- \*\*Fast Iteration / Debugging:\*\* \`qemu-system-i386 \-cpu 486 \-m 32\`  
  \- \*\*Hardware / Timing Validation:\*\* PCem (configured as 486DX2 / 32 MB RAM)  
\- \*\*Boot Firmware:\*\* Legacy BIOS (Stage 1 512-byte MBR \+ Stage 2 Protected Mode loader). UEFI stub deferred.

\---

\#\# 3\. Build Environment & Implementation Languages  
\- \*\*Build Host:\*\* Ubuntu Linux (24.04 LTS x86\_64) using \`Makefile\` automation.  
\- \*\*Primary Kernel & System Language:\*\* FreeBASIC (\`fbc\` 32-bit x86 freestanding mode, \`-nodefaultlibs\`, using fixed buffers, \`TYPE\` structs, and explicit pointers).  
\- \*\*Boot & Low-Level Hardware Layer:\*\* NASM (16-bit Real Mode boot, 32-bit Protected Mode transition, GDT, IDT, ISR/IRQ stubs, paging, context switch, port I/O).  
\- \*\*Linker & Build:\*\* GNU \`ld\` (\`-m elf\_i386\`) producing flat binary kernel image \+ raw partitioned IDE disk image.

\---

\#\# 4\. Memory & Execution Model  
\- \*\*CPU Mode:\*\* 32-bit Protected Mode with 4 KB Paging enabled.  
\- \*\*Virtual Address Space (Higher-Half Kernel):\*\*  
  \- \`0x00000000 – 0x003FFFFF\` (4 MB): Reserved / Unmapped (catches null pointers).  
  \- \`0x00400000 – 0xBFFFFFFF\` (\~3 GB): User Task flat linear space (Ring 3, isolated per task via Page Directory).  
  \- \`0xC0000000 – 0xFFFFFFFF\` (1 GB): Kernel space (Ring 0, mapped into all address spaces).  
\- \*\*Scheduling:\*\* Preemptive, priority-based round-robin driven by PIT timer (\`IRQ0\`).  
\- \*\*Executable Format (\`.HXP\` — Home Executable Program):\*\*  
  \- 32-byte header: \`Magic ("HOME")\`, \`Version/Flags\`, \`EntryOffset\`, \`CodeSize\`, \`DataSize\`, \`BssSize\`, \`RoomPermissions\` (bitmask), \`Priority\`.

\---

\#\# 5\. Storage & Device Architecture (\`HouseFS\` — Partitioned Floors)  
Physical/logical boot disk divided into \*\*4 enforced Floor Partitions\*\*, each hosting semantic Rooms:  
1\. \*\*Basement Floor (\~5–10% disk, fixed):\*\*  
   \- \`UTILITY:\` Standalone system executables & tools (\`.HXP\`, read-only during normal operation; shell resolves bare commands like \`edit\` \-\> \`UTILITY:EDIT.HXP\`).  
   \- \`BASEMENT:\` System logs, diagnostics, low-level tools (hidden by default).  
2\. \*\*Living Floor (\~65–70% disk, shared dynamic pool):\*\*  
   \- \`SHELF:\` Personal documents, source code, active projects.  
   \- \`DRAWER:\` Manuals, system configuration (\`DRAWER:BLUEPRNT.TXT\`), and loadable device driver modules (No-Exec for user shells; loaded strictly by kernel driver manager).  
   \- \`MEDIA:\` Movies, music, images, graphics assets (no-exec).  
3\. \*\*Attic Floor (\~15–20% disk, proportional to Living Floor):\*\*  
   \- \`ATTIC:\` Cold storage, compressed archives, long-term snapshots.  
4\. \*\*External Floor (\~5–10% disk, hard-capped limit):\*\*  
   \- \`ENTRY:\` Incoming files & downloads (strict quarantine / no-exec until moved).  
   \- \`GARAGE:\` Network workspaces, caches, IPC bridges, and \*\*connected secondary physical drives\*\* (\`DRIVE\_A\`, \`DRIVE\_C\`, \`DRIVE\_D\`).

\#\#\# 5.1 Multi-Drive & Minimal Kernel Architecture  
\- \*\*Active Boot House:\*\* Whichever device Home boots from mounts as the primary House (\`Main\>\`, \`SHELF:\`, \`UTILITY:\`, etc.).  
\- \*\*Secondary Drives in \`GARAGE:\`:\*\* Other detected floppy/IDE drives appear in \`GARAGE:\`. Running \`LOOK \<DRIVE:\>\` (e.g., \`LOOK C:\`) inspects the drive or mounts a secondary \`HouseFS\` disk under \`\<DRIVE\>:\<ROOM:\>\` (e.g., \`C:SHELF:\`).  
\- \*\*Minimal Kernel Boundary:\*\* \`kernel.bin\` contains only critical boot and core services (PMM/VMM, scheduler, \`INT 0x80\`, 80x25 VGA text, PS/2 keyboard, \`HouseFS\`, and minimal boot block I/O). All user-facing utilities (\`EDIT.HXP\`, \`FORMAT.HXP\`, \`INSTALL.HXP\`) live in \`UTILITY:\` as Ring 3 \`.HXP\` programs, and optional hardware drivers live in \`DRAWER:\` governed by \`DRAWER:BLUEPRNT.TXT\`.

\---

\#\# 6\. Milestone Roadmap  
\- \[COMPLETED 12/12/2026\] \*\*Milestone 1:\*\* Ubuntu toolchain setup, Stage 1/2 BIOS bootloader, A20 gate, GDT, 32-bit Protected Mode, and bottom-left (\`Row 24, Col 0\`) VGA teleprinter console.  
\- \[COMPLETED 12/12/2026\] \*\*Milestone 2:\*\* IDT, PIC remapping, PIT timer (\`IRQ0\`), PS/2 keyboard driver (\`IRQ1\`), bottom-line input buffer, and \`Alt+Tab\`/\`Alt+H\` & \`Alt+T\` hotkeys.  
\- \[COMPLETED 12/12/2026\] \*\*Milestone 3:\*\* 32 MB PMM bitmap, 4 KB higher-half paging (\`0xC0000000+\`), per-task virtual consoles, preemptive priority scheduler, and \`Alt+T\` ASCII Task Manager.  
\- \[COMPLETED 12/12/2026\] \*\*Milestone 4:\*\* IDE/ATA PIO driver, MBR partition reader, \`HouseFS\` (4 Floors, 8 Rooms), isolated Ring 3 \`.HXP\` loader, and \`INT 0x80\` syscalls.  
\- \[COMPLETED 12/12/2026\] \*\*Milestone 5:\*\* TeleBASIC Main Shell (\`LOOK\`, \`GO\`, \`RUN\`, stored BASIC interpreter) and multi-instance 80x25 text editor.  
\- \[ \] \*\*Milestone 6:\*\* Kernel Slimming & Hardware Hardening — Extract editor into Ring 3 \`UTILITY:EDIT.HXP\`, add \`DRAWER:BLUEPRNT.TXT\` driver manifest loader, expose secondary drives in \`GARAGE:\` (\`LOOK C:\`), add CHS fallback \+ floppy RAM-disk preload in \`stage2.asm\`, and verify boot in PCem (486DX2 / 32 MB RAM).  
\- \[ \] \*\*Milestone 7:\*\* Bootable 1.44 MB Floppy & Native \`FORMAT.HXP\` / \`INSTALL.HXP\` — Build \`make floppy\` image and Ring 3 installer utilities to partition, format, and install Home onto a blank IDE hard drive in PCem or real 486 hardware.

\---

\#\# 7\. Implementation Log (Updated After Each Milestone)  
\*(AI: Append exact file paths, memory addresses, structs, and verified symbols below as each milestone is completed.)\*  
\- \*\*Status:\*\* No code written yet. Ready to begin Milestone 1\.  
\- \*\*Milestone 1 (Completed & Verified in QEMU):\*\*  
  \- \*\*Files Created:\*\*  
    \- \`Makefile\` — Builds 32-bit flat binary kernel via \`nasm\`, \`fbc \-arch 486 \-c\`, and \`ld \-m elf\_i386\`, assembling raw disk image \`build/home.img\` (\`sector 0\` \= Stage 1, \`sectors 1..8\` \= Stage 2, \`sectors 9..72\` \= Kernel). Runs QEMU with \`-cpu 486 \-m 32 \-nic none \-no-reboot \-display curses \-drive format=raw,file=build/home.img,if=floppy \-boot a\`.  
    \- \`linker.ld\` — Flat binary linker script anchored at physical \`0x00010000\` (\`.text.entry\` first), exporting \`\_bss\_start\` and \`\_bss\_end\`.  
    \- \`boot/stage1.asm\` — 512-byte BIOS MBR (\`0x7C00\`), saves \`boot\_drive\`, reads 8 sectors (4 KB) of Stage 2 to \`0x0000:0x7E00\` via \`INT 13h\`, jumps to \`0x0000:0x7E00\`.  
    \- \`boot/stage2.asm\` — 4 KB Stage 2 loader (\`0x7E00\`), enables Fast A20 via port \`0x92\`, reads 64 sectors (32 KB) of kernel via LBA-to-CHS loop (resetting \`BX \= 0\` before each \`INT 13h\` read) to \`0x1000:0x0000\` (\`0x00010000\`), sets VGA mode \`0x03\`, loads flat 32-bit GDT (\`0x08\` Ring 0 Code, \`0x10\` Ring 0 Data), sets \`CR0.PE \= 1\`, far-jumps to \`0x08:0x10000\`.  
    \- \`kernel/entry.asm\` — 32-bit \`\_start\` stub; loads \`0x10\` data selectors, sets stack \`ESP \= 0x00090000\`, zeroes \`.bss\` (\`\_bss\_start\` to \`\_bss\_end\`), calls \`kernel\_main\`.  
    \- \`kernel/main.bas\` — Freestanding FreeBASIC kernel implementing VGA \`80x25\` (\`0x000B8000\`) bottom-up teleprinter console anchored at \`Row 24, Col 0\`.  
  \- \*\*Verified Symbols & Signatures (\`kernel/main.bas\`):\*\*  
    \- \`Dim Shared ConsoleCol As UByte\` / \`Dim Shared ConsoleAttr As UByte\`  
    \- \`Sub OutB(ByVal port As UShort, ByVal value As UByte)\`  
    \- \`Sub Console\_UpdateCursor()\`  
    \- \`Sub Console\_Clear()\`  
    \- \`Sub Console\_NewLine()\`  
    \- \`Sub Console\_PutChar(ByVal ch As UByte)\`  
    \- \`Sub Console\_Print(ByVal text As ZString Ptr)\`  
    \- \`Sub Console\_PrintLine(ByVal text As ZString Ptr)\`  
    \- \`Sub kernel\_main cdecl Alias "kernel\_main" ()\`  
  \- \*\*Toolchain & Quirks Discovered:\*\*  
    \- \`fbc\` 1.10.1 does not accept \`-nodefaultlibs\` (only \`-arch 486 \-c\` is needed for freestanding \`.o\` output; do not pass \`-exx\`).  
    \- Exported C-linkage entry points must use \`Sub name cdecl Alias "name" ()\` rather than \`Extern "C" Sub ...\`.  
    \- \`Pos\` is a reserved FreeBASIC keyword; avoid it as a local variable name (\`cursorPos\` used instead).  
    \- \`End Asm\` must appear on its own line in multi-line \`Asm\` blocks.  
    \- \`ZString Ptr\` indexing should be cast to \`UByte Ptr\` before passing elements to \`ByVal UByte\` parameters.  
    \- Use \`-display curses\` for fast QEMU VGA text rendering over SSH (\`Alt+2\`, \`quit\` to exit).  
\- \*\*Milestone 2 (Completed & Verified in QEMU):\*\*  
  \- \*\*Files Added / Updated:\*\*  
    \- \`kernel/isr.asm\` — 32-bit NASM interrupt layer providing \`idt\_load\`, \`get\_stub\_addr\`, CPU exception stubs (\`isr0\`–\`isr31\`), hardware IRQ stubs (\`irq0\`–\`irq15\` mapped to vectors \`32..47\`), and common register-saving dispatchers calling \`isr\_handler\` and \`irq\_handler\`.  
    \- \`kernel/main.bas\` — Added 256-entry IDT (\`Idt\_Init\`, \`Idt\_SetGate\`), 8259A PIC remapping (\`Pic\_Remap\`: Master \`0x20..0x27\`, Slave \`0x28..0x2F\`, unmasked \`IRQ0\` \+ \`IRQ1\`), 100 Hz PIT timer (\`Pit\_Init\`, \`SystemTicks\`), PS/2 Scancode Set 1 driver (\`Kbd\_OnIrq\`, 64-byte ring buffer \`KbdQueue\`), \`hlt\`-driven main event loop, bottom-line input buffer (\`InputBuf\`, Row 24\) with protected \`Backspace\` and \`Enter\` scrolling, and IRQ1 hotkey hooks (\`Alt+Tab\` / \`Alt+Esc\` / \`Alt+H\` \-\> Main Shell, \`Alt+T\` \-\> Task Manager).  
    \- \`Makefile\` — Added \`build/isr.o\` assembly and link dependency; preserved \`-display curses\` QEMU run target.  
  \- \*\*Verified Symbols & Structs (\`kernel/main.bas\` & \`kernel/isr.asm\`):\*\*  
    \- \`Type IdtEntry Field \= 1\` / \`Type IdtPtr Field \= 1\` / \`Type InterruptFrame Field \= 1\`  
    \- \`Dim Shared SystemTicks As UInteger\`  
    \- \`Sub isr\_handler cdecl Alias "isr\_handler" (ByVal frame As InterruptFrame Ptr)\`  
    \- \`Sub irq\_handler cdecl Alias "irq\_handler" (ByVal frame As InterruptFrame Ptr)\`  
    \- \`Sub Pic\_Remap()\` / \`Sub Idt\_Init()\` / \`Sub Pit\_Init(ByVal hz As UInteger)\`  
    \- \`Sub Kbd\_OnIrq()\` / \`Sub Kbd\_Enqueue(ByVal code As UByte)\` / \`Function Kbd\_Dequeue() As UByte\`  
    \- \`Sub Console\_Backspace()\` / \`Sub Console\_RedrawPrompt()\` / \`Sub Console\_PrintUInt()\` / \`Sub Console\_PrintHex()\`  
  \- \*\*Hardware / Emulator Quirks Discovered:\*\*  
    \- Over SSH (MobaXterm) with QEMU \`-display curses\`, Backspace sends \`^H\` (\`Ctrl+H\`, scancodes \`0x1D\` \+ \`0x23\`); \`Kbd\_OnIrq\` maps \`Ctrl+H\` to ASCII \`8\` so Backspace works seamlessly in both curses and bare metal.  
    \- Windows intercepts \`Alt+Tab\` and \`Alt+Esc\` before SSH; \`Alt+H\` (or \`Alt+Shift+H\`) is wired as an alias for the Main Shell (Task 0\) hotkey hook alongside \`Alt+Tab\` / \`Alt+Esc\`.  
    \- Prompt convention updated for Milestone 3+: use \`Main\> \` (length 6\) for Main Shell (Task 0\) instead of \`\> \` (avoiding \`Entry\>\` due to \`ENTRY:\` quarantine room).

\- \*\*Milestone 3 (Completed & Verified in QEMU):\*\*  
  \- \*\*Files Updated:\*\*  
    \- \`boot/stage2.asm\` — Bumped kernel sector load count from 64 sectors (32 KB) to 128 sectors (64 KB) at physical \`0x00010000..0x0001FFFF\`.  
    \- \`linker.ld\` — Higher-half linker script: \`.boot\` (\`.text.boot\`) anchored at physical \`0x00010000\`, higher-half kernel sections (\`.text\`, \`.rodata\`, \`.data\`, \`.bss\`) linked at VMA \`0xC0011000+\` with physical LMA \`ADDR \- 0xC0000000\`, exporting \`\_bss\_start\`, \`\_bss\_end\`, and \`\_kernel\_end\`.  
    \- \`kernel/entry.asm\` — 4 KB paging bootstrap: zeroes \`.bss\` at physical addresses, populates 8 page tables (\`boot\_page\_tables\`, 32 KB) mapping 32 MB physical RAM (\`0x00000000..0x01FFFFFF\`) to \`0xC0000000..0xC1FFFFFF\`, enables \`CR0.PG\`, jumps to higher-half \`higher\_half\_entry\`, installs higher-half GDT (\`0x08\`/\`0x10\` Ring 0 \+ \`0x18\`/\`0x20\` Ring 3 descriptors), unmaps \`0x00000000..0x003FFFFF\` (4 MB null-pointer guard) with TLB flush, switches to 16 KB higher-half \`kernel\_stack\_top\`, and calls \`kernel\_main\`.  
    \- \`kernel/isr.asm\` — Upgraded \`irq\_common\_stub\` for preemptive context switching (\`mov esp, eax\` from \`irq\_handler\` return value); added \`get\_cr2\`, \`get\_cr3\`, \`load\_cr3\`, and \`invlpg\_addr\` helpers.  
    \- \`kernel/main.bas\` — Implemented 32 MB Physical Memory Manager bitmap (\`8192\` 4 KB frames, low 1 MB \`0x00000000..0x000FFFFF\` reserved), Virtual Memory Manager (\`Vmm\_MapPage\`, \`Vmm\_UnmapPage\`, \`Vmm\_GetPhysAddr\`), Page Fault (\`\#14\`) \`CR2\` diagnostics, per-task virtual \`80x25\` bottom-up consoles blitted to \`0xC00B8000\`, preemptive priority round-robin scheduler (8 task slots, 100 Hz \`IRQ0\`, weighted \`Priority \* 2\` time slices), resident Task 0 \`MainShell\` (\`Main\> \` prompt, protected Backspace at Col 6), demo tasks (\`Clock\`, \`Counter\`) with auto-focus on spawn, and live \`Alt+T\` ASCII Task Manager (\`Up/Dn/W/S/0-7\` select, \`Enter\` focus, \`K\` kill, \`Alt+H\`/\`Alt+Tab\`/\`Alt+Esc\` return to \`Main\> \`).  
    \- \`Makefile\` — Updated disk layout comment (\`sectors 9..136\` \= 64 KB kernel); build and QEMU \`-display curses\` flags unchanged.  
  \- \*\*Verified Addresses, Structs & Symbols (\`kernel/main.bas\`, \`kernel/entry.asm\`, \`kernel/isr.asm\`):\*\*  
    \- \`KERNEL\_VIRT\_BASE \= 0xC0000000\` \| \`VGA\_MEMORY \= 0xC00B8000\` \| \`CR3 Phys \= 0x00016000\` (verified in QEMU)  
    \- \`Type TaskControlBlock\` (\`Id\`, \`State\`, \`Priority\`, \`SliceLeft\`, \`VConCol\`, \`VConAttr\`, \`SavedEsp\`, \`StackPhys\`, \`VConPhys\`, \`VConBuf\`, \`CpuTicks\`, \`NameBuf(0 To 15)\`)  
    \- PMM: \`Pmm\_Init()\`, \`Pmm\_AllocFrame() As UInteger\`, \`Pmm\_FreeFrame(ByVal physAddr As UInteger)\`  
    \- VMM: \`Vmm\_MapPage(...)\`, \`Vmm\_UnmapPage(...)\`, \`Vmm\_GetPhysAddr(...)\`  
    \- Consoles: \`Vga\_BlitTask()\`, \`Console\_SwitchFocus()\`, \`VCon\_Clear()\`, \`VCon\_NewLine()\`, \`VCon\_PutChar()\`, \`VCon\_Backspace()\`, \`VCon\_Print()\`, \`VCon\_PrintLine()\`  
    \- Scheduler & Tasks: \`Sched\_Init()\`, \`Task\_Spawn()\`, \`Task\_Kill()\`, \`Sched\_OnTick(ByVal currentEsp As UInteger) As UInteger\`, \`Function irq\_handler cdecl Alias "irq\_handler" (ByVal frame As InterruptFrame Ptr) As UInteger\`  
    \- UI & Commands: \`TaskMgr\_Render()\`, \`TaskMgr\_HandleKey()\`, \`mem\`, \`ps\`, \`spawn \<clock\|counter\>\`, \`kill \<1-7\>\`, \`testpage\`, \`ticks\`, \`clear\`, \`help\`  
  \- \*\*Verification Notes:\*\*  
    \- \`testpage\` verified dynamic 4 KB mapping (\`0x00400000 \-\> 0x00101000\`), write/readback (\`0x484F4D45\`), unmap, and frame reclamation.  
    \- Task spawn/kill verified exact 8 KB (1 stack frame \+ 1 VCon frame) allocation and reclamation in PMM bitmap (\`1032 KB\` idle vs. \`1040 KB\` with 1 task).  
    \- Keep all 80-column VGA status/help strings \`\<= 79\` chars to avoid Row 24 wrap/clipping.

\- \*\*Milestone 4 (Completed & Verified in QEMU):\*\*  
  \- \*\*Files Added / Updated:\*\*  
    \- \`boot/stage1.asm\` — Pads boot code to byte \`446\` (\`0x1BE\`) to preserve the 64-byte MBR Partition Table (\`0x1BE..0x1FD\`) before \`0x55AA\`.  
    \- \`boot/stage2.asm\` — Upgraded kernel loader to BIOS \`INT 13h\` Extensions (\`AH=0x42\` LBA) and bumped kernel ceiling to 192 sectors (96 KB) at physical \`0x00010000..0x00027FFF\`.  
    \- \`tools/mkhousefs.py\` — Generates 16 MB raw IDE disk image (\`32,768\` sectors) with 4 MBR Floor Partitions (\`0x48\` Basement, \`0x49\` Living, \`0x4A\` Attic, \`0x4B\` External), \`HOUSEFS1\` superblocks, 64-entry Floor directories, and preloaded sample files/\`.HXP\` apps.  
    \- \`apps/hello.asm\`, \`apps/uptime.asm\`, \`apps/untrusted.asm\` — Preloaded Ring 3 \`.HXP\` programs (\`\[ORG 0x003FFFE0\]\` with 32-byte \`HOME\` header; payload mapped at \`0x00400000\`, user stack at \`0x00800000\`).  
    \- \`kernel/entry.asm\` — Added 32-bit TSS (\`kernel\_tss\`, GDT selector \`0x28\`), \`tss\_init\`, \`tss\_set\_esp0\`, and \`get\_boot\_kstack\_top\`.  
    \- \`kernel/isr.asm\` — Added \`INT 0x80\` (\`isr128\`, \`get\_syscall\_stub\_addr\`, \`syscall\_common\_stub\` \-\> \`syscall\_handler\`) and Ring 3 exception recovery in \`isr\_common\_stub\`.  
    \- \`kernel/main.bas\` — Implemented IDE/ATA PIO LBA28 Primary Master driver (\`0x1F0..0x1F7\`), MBR Partition Table reader, \`HouseFS\` v1 (4 enforced Floors, 8 semantic Rooms with Read-Only / Hidden / No-Exec / Quarantine policies), isolated per-task User Page Directories (\`Vmm\_CreateUserPd\`, \`Vmm\_DestroyUserPd\`), Ring 3 \`.HXP\` loader (\`Task\_SpawnHxp\`), \`INT 0x80\` syscalls (\`SYS\_EXIT\`, \`SYS\_PRINT\`, \`SYS\_PRINT\_UINT\`, \`SYS\_CLEAR\`, \`SYS\_GET\_TICKS\`, \`SYS\_GET\_KEY\`, \`SYS\_YIELD\`, \`SYS\_READ\_FILE\` with \`RoomPermissions\` bitmask enforcement), and Ring 3/CR3 columns in \`Alt+T\` Task Manager.  
    \- \`Makefile\` — Builds \`.HXP\` apps, invokes \`tools/mkhousefs.py\`, and boots QEMU from IDE (\`-drive format=raw,file=build/home.img,if=ide,index=0 \-boot c\`).  
  \- \*\*Verified Addresses, Structs & Symbols:\*\*  
    \- \`MainShell\` (\`R0\`): \`CR3 Phys \= 0x0001A000\` \| Ring 3 \`.HXP\` (\`R3\`): isolated \`CR3 Phys \= 0x00103000+\`, \`USER\_LOAD\_BASE \= 0x00400000\`, \`USER\_STACK\_TOP \= 0x00800FF0\`  
    \- Structs: \`MbrPartEntry\`, \`HouseFsSuperblock\` (\`HOUSEFS1\`), \`HouseFsEntry\` (64 B), \`HxpHeader\` (32 B, \`HOME\`), \`FloorMount\`  
    \- ATA PIO: \`Ata\_Init()\`, \`Ata\_ReadSectors()\`, \`Ata\_WriteSectors()\` (with \`0xE7\` cache flush)  
    \- \`HouseFS\`: \`HouseFS\_MountAll()\`, \`HouseFS\_ParsePath()\`, \`HouseFS\_ReadFile()\`, \`HouseFS\_WriteFile()\`, \`HouseFS\_DeleteFile()\`  
    \- \`.HXP\` & Syscalls: \`Task\_SpawnHxp()\`, \`Sched\_ReapDeadTasks()\`, \`syscall\_handler()\` (\`INT 0x80\`, DPL=3)  
  \- \*\*Verification & Milestone 5 UX Notes:\*\*  
    \- Verified 16 MB IDE drive (\`QEMU HARDDISK\`, 32,768 sectors) and all 4 mounted Floors (\`BASEMENT\`, \`LIVING\`, \`ATTIC\`, \`EXTERNAL\`).  
    \- Verified \`UTILITY:\` read-only denial, \`SHELF:\` persistent read/write, \`ENTRY:\` quarantine blocking, \`.HXP\` \`HOME\` magic validation (rejected spoofed text file), and Ring 3 \`.HXP\` execution/exit/reaping.  
    \- \*\*Milestone 5 Shell UX Convention:\*\* Use \`LOOK\` as the primary inspection verb (\`LOOK\` lists Rooms/Partitions, \`LOOK \<ROOM:\>\` lists files in that Room, \`LOOK \<ROOM:FILE\>\` reads a file).

\- \*\*Milestone 5 (Completed & Verified in QEMU):\*\*  
  \- \*\*Files Added / Updated:\*\*  
    \- \`kernel/shell.bas\` — Resident Main Shell (Task 0\) TeleBASIC-style command & scripting interpreter plus core built-in utilities: context-aware \`LOOK\` (\`LOOK\`, \`LOOK ALL\`, \`LOOK \<ROOM:\>\`, \`LOOK \<ROOM:FILE\>\` with \`.HXP\` header detection), \`GO \<ROOM\|MAIN\>\` room navigation (\`Main\> \` / \`\<ROOM\>\> \` prompt with relative paths), Row 24 line editor (\`Left\`/\`Right\`/\`Home\`/\`End\`/\`Delete\`/\`Ctrl+C\`) \+ 12-entry \`Up\`/\`Down\` command history, \`NOTE\`, \`COPY\`, \`APPEND\`, \`FIND\`, \`UPTIME\`, \`COLOR\`, categorized \`HELP \[FILES\|BASIC\|SYS\]\`, and stored/direct-mode TeleBASIC (\`\<line\>\`, \`LIST\`, \`NEW\`, \`LOAD\`, \`SAVE\`, \`RUN \[F.BAS\|F.HXP\]\`, \`A\`–\`Z\`, \`A$`–`H$\`, recursive-descent integer math, \`TICKS\`/\`MEMFREE\`/\`TASKS\`/\`ROOM\$\`/\`ABS\`, \`PRINT\`/\`?\`, \`LET\`, \`INPUT\`, \`IF..THEN\`, \`GOTO\`, \`GOSUB\`/\`RETURN\`, \`FOR\`/\`NEXT\`, \`SLEEP\`, \`COLOR\`, \`CLS\`, \`SHELL\`, with \`Esc\`/\`Ctrl+C\` break and Room No-Exec/Quarantine enforcement on \`.BAS\` scripts).  
    \- \`kernel/editor.bas\` — Multi-instance full-screen 80×25 text editor (\`EDIT \<ROOM:FILE\>\`). Spawns each open document as its own preemptive task (\`ED:\<FILENAME\>\`, up to 7 concurrent documents) with a dedicated 80×25 \`VConBuf\`, per-task \`EditorState\` slot (\`EdSlots\`), and 3 dynamically allocated 4 KB PMM frames (144 lines × 78 chars \= 12 KB/doc), reclaimed cleanly via \`Ed\_OnTaskCleanup()\` on exit (\`Ctrl+Q\`/\`Esc\`) or \`Task\_Kill\`/\`Sched\_ReapDeadTasks\`. Supports \`Ctrl+S\` save, \`Ctrl+K\` delete line, unsaved-changes prompt, \`\[RO\]\` view-only mode, and binary \`.HXP\` protection.  
    \- \`kernel/main.bas\` — Added \`VConRow\` to \`TaskControlBlock\` so \`Vga\_BlitTask()\` restores exact cursor row/col per task; expanded \`Kbd\_OnIrq()\` for \`Left\`/\`Right\`/\`Home\`/\`End\`/\`Delete\`/\`PgUp\`/\`PgDn\`, \`Ctrl+C\`/\`H\`/\`K\`/\`Q\`/\`S\`, and \`KEY\_HOTKEY\_CYCLE\` (\`0x8C\`: \`Alt+Tab\` / \`Alt+Esc\` / \`Alt+N\` cycles all active tasks while \`Alt+H\` returns to \`Main\> \`); wired \`\#Include Once "shell.bas"\` and \`\#Include Once "editor.bas"\` plus \`Ed\_OnTaskCleanup()\` hooks.  
    \- \`Makefile\` — Added \`kernel/shell.bas\` and \`kernel/editor.bas\` as dependencies of \`build/main.o\`.  
    \- \`tools/mkhousefs.py\` — Seeded \`SHELF:WELCOME.BAS\` and \`SHELF:CALC.BAS\` TeleBASIC demo scripts and updated \`SHELF:NOTES.TXT\` / \`DRAWER:README.TXT\`.  
  \- \*\*Verified Addresses, Structs & Symbols:\*\*  
    \- \`MainShell\` (\`R0\`): \`CR3 Phys \= 0x00024000\` \| Concurrent \`ED:\*\` (\`R0\`): 20 KB/instance (stack \+ VCon \+ 3 document frames) \| Concurrent Ring 3 \`.HXP\` (\`R3\`): isolated \`CR3 Phys \= 0x00108000+\`  
    \- Structs: \`TbProgramLine\`, \`TbForFrame\`, \`EditorState\` (\`EdSlots(0 To 7)\`)  
    \- Key Routines: \`Shell\_Init()\`, \`Shell\_HandleEditorKey()\`, \`Shell\_ExecuteLine()\`, \`Cmd\_Look()\`, \`Cmd\_Go()\`, \`Cmd\_Edit()\`, \`Task\_EditEntry()\`, \`Ed\_OnTaskCleanup()\`, \`Tb\_RunProgram()\`, \`Tb\_EvalExpr()\`  
  \- \*\*Verification Notes:\*\*  
    \- Verified all 8 task slots active simultaneously (\`MainShell\` \+ 4 \`ED:\*\` documents \+ 3 Ring 3 \`UPTIME.HXP\` tasks, \`1192 KB\` used / \`31576 KB\` free, \`1417 s\` uptime) with clean \`Alt+T\`, \`Alt+N\`/\`Alt+Tab\`, and \`Alt+H\` switching.

