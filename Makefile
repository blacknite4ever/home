NASM = nasm
FBC  = fbc
LD   = ld
QEMU = qemu-system-i386
PY   = python3

BUILD_DIR = build

STAGE1_BIN = $(BUILD_DIR)/stage1.bin
STAGE2_BIN = $(BUILD_DIR)/stage2.bin
ENTRY_OBJ  = $(BUILD_DIR)/entry.o
ISR_OBJ    = $(BUILD_DIR)/isr.o
KERNEL_OBJ = $(BUILD_DIR)/main.o
KERNEL_BIN = $(BUILD_DIR)/kernel.bin
DISK_IMG   = $(BUILD_DIR)/home.img
FLOPPY_IMG = $(BUILD_DIR)/home-disk1-install.img
USB_IMG    = $(BUILD_DIR)/home-usb.img
BLANK_HDD  = $(BUILD_DIR)/blank_c.img

HXP_CRT_OBJ = $(BUILD_DIR)/hxp_crt.o

# Auto-discover all .HXP apps (ASM + FreeBASIC) and .DRV drivers
ASM_APP_SRCS = $(filter-out apps/hxp_crt.asm,$(wildcard apps/*.asm))
BAS_APP_SRCS = $(filter-out apps/mon.bas,$(wildcard apps/*.bas))
DRV_SRCS     = $(wildcard drivers/*.asm)

ALL_HXPS = $(patsubst apps/%.asm,$(BUILD_DIR)/%.hxp,$(ASM_APP_SRCS)) \
           $(patsubst apps/%.bas,$(BUILD_DIR)/%.hxp,$(BAS_APP_SRCS))
ALL_DRVS = $(patsubst drivers/%.asm,$(BUILD_DIR)/%.drv,$(DRV_SRCS))

FBC_FLAGS = -arch 486 -O 1 -c

.PHONY: all floppy usb clean run run-hires run-net run-net-ne2k run-floppy run-usb

all: $(DISK_IMG) $(FLOPPY_IMG) $(USB_IMG)

floppy: $(FLOPPY_IMG)

usb: $(USB_IMG)

$(BUILD_DIR):
	mkdir -p $(BUILD_DIR)

$(STAGE1_BIN): boot/stage1.asm | $(BUILD_DIR)
	$(NASM) -f bin $< -o $@

$(STAGE2_BIN): boot/stage2.asm | $(BUILD_DIR)
	$(NASM) -f bin $< -o $@

$(ENTRY_OBJ): kernel/entry.asm | $(BUILD_DIR)
	$(NASM) -f elf32 $< -o $@

$(ISR_OBJ): kernel/isr.asm | $(BUILD_DIR)
	$(NASM) -f elf32 $< -o $@

$(KERNEL_OBJ): kernel/main.bas kernel/shell.bas kernel/net.bas kernel/hires.bas | $(BUILD_DIR)
	$(FBC) $(FBC_FLAGS) $< -o $@

$(KERNEL_BIN): $(ENTRY_OBJ) $(ISR_OBJ) $(KERNEL_OBJ) linker.ld
	$(LD) -m elf_i386 -T linker.ld $(ENTRY_OBJ) $(ISR_OBJ) $(KERNEL_OBJ) -o $@

$(HXP_CRT_OBJ): apps/hxp_crt.asm | $(BUILD_DIR)
	$(NASM) -f elf32 $< -o $@

# Pattern rules for auto-discovered ASM .HXP, FreeBASIC .HXP, and ASM .DRV
$(BUILD_DIR)/%.hxp: apps/%.asm | $(BUILD_DIR)
	$(NASM) -f bin $< -o $@

$(BUILD_DIR)/%.o: apps/%.bas | $(BUILD_DIR)
	$(FBC) $(FBC_FLAGS) $< -o $@

$(BUILD_DIR)/minimp3_wrap.o: apps/minimp3_wrap.c apps/minimp3.h | $(BUILD_DIR)
	gcc -m32 -march=i486 -mno-sse -mno-mmx -ffreestanding -fno-pic -fno-stack-protector -fno-builtin -U_FORTIFY_SOURCE -D_FORTIFY_SOURCE=0 -O2 -c $< -o $@

$(BUILD_DIR)/play.hxp: $(HXP_CRT_OBJ) $(BUILD_DIR)/play.o $(BUILD_DIR)/minimp3_wrap.o apps/hxp.ld
	$(LD) -m elf_i386 -T apps/hxp.ld $(HXP_CRT_OBJ) $(BUILD_DIR)/play.o $(BUILD_DIR)/minimp3_wrap.o -o $@

$(BUILD_DIR)/%.hxp: $(HXP_CRT_OBJ) $(BUILD_DIR)/%.o apps/hxp.ld
	$(LD) -m elf_i386 -T apps/hxp.ld $(HXP_CRT_OBJ) $(BUILD_DIR)/$*.o -o $@

$(BUILD_DIR)/%.drv: drivers/%.asm | $(BUILD_DIR)
	$(NASM) -f bin $< -o $@

$(DISK_IMG): $(STAGE1_BIN) $(STAGE2_BIN) $(KERNEL_BIN) $(ALL_HXPS) $(ALL_DRVS) tools/mkhousefs.py
	$(PY) tools/mkhousefs.py $(DISK_IMG) $(STAGE1_BIN) $(STAGE2_BIN) $(KERNEL_BIN) $(ALL_HXPS) $(ALL_DRVS)

$(FLOPPY_IMG): $(STAGE1_BIN) $(STAGE2_BIN) $(KERNEL_BIN) $(ALL_HXPS) $(ALL_DRVS) tools/mkfloppy.py tools/mkhousefs.py
	$(PY) tools/mkfloppy.py $(FLOPPY_IMG) $(STAGE1_BIN) $(STAGE2_BIN) $(KERNEL_BIN) $(ALL_HXPS) $(ALL_DRVS)

$(USB_IMG): $(STAGE1_BIN) $(STAGE2_BIN) $(KERNEL_BIN) $(ALL_HXPS) $(ALL_DRVS) tools/mkusb.py tools/mkhousefs.py
	$(PY) tools/mkusb.py $(USB_IMG) $(STAGE1_BIN) $(STAGE2_BIN) $(KERNEL_BIN) $(ALL_HXPS) $(ALL_DRVS)

run: $(DISK_IMG)
	$(QEMU) -cpu 486 -m 32 -nic none -no-reboot -display curses -drive format=raw,file=$(DISK_IMG),if=ide,index=0 -boot c

run-hires: $(DISK_IMG)
	$(QEMU) -cpu 486 -m 32 -vga std -nic none -no-reboot -drive format=raw,file=$(DISK_IMG),if=ide,index=0 -boot c

run-net: $(DISK_IMG)
	$(QEMU) -cpu 486 -m 32 -netdev user,id=n0 -device rtl8139,netdev=n0 -no-reboot -display curses -drive format=raw,file=$(DISK_IMG),if=ide,index=0 -boot c

run-net-ne2k: $(DISK_IMG)
	$(QEMU) -cpu 486 -m 32 -netdev user,id=n0 -device ne2k_pci,netdev=n0 -no-reboot -display curses -drive format=raw,file=$(DISK_IMG),if=ide,index=0 -boot c

run-floppy: $(FLOPPY_IMG)
	dd if=/dev/zero of=$(BLANK_HDD) bs=1M count=16 status=none
	$(QEMU) -cpu 486 -m 32 -nic none -no-reboot -display curses \
		-drive format=raw,file=$(FLOPPY_IMG),if=floppy \
		-drive format=raw,file=$(BLANK_HDD),if=ide,index=0 -boot a

run-usb: $(USB_IMG)
	$(QEMU) -cpu 486 -m 32 -nic none -no-reboot -display curses -device qemu-xhci -drive if=none,id=u0,format=raw,file=$(USB_IMG) -device usb-storage,drive=u0 -boot c

clean:
	rm -rf $(BUILD_DIR)
