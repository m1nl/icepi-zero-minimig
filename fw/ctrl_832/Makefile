# MINIMIG-DE1
# ctrl boot firmware
# 2012, rok.krajnc@gmail.com
# Ported to EightThirtyTwo by AMR

### tools ###

BASE	=
832DIR = ../../EightThirtyTwo
CC      = $(832DIR)/vbcc/bin/vbcc832
GCC		= gcc
LD      = $(832DIR)/832a/832l
AS      = $(832DIR)/832a/832a
CP      = objcopy
DUMP    = objdump

LIBDIR = $(832DIR)/lib832
BUILD_DIR = 832obj
INCLUDE_DIR = $(832DIR)/include

PROJECT=832OSDU0
PYTHON ?= python3
VERSION_TOOL = ../build_version.py
VERSION_DEFINITIONS = ../build_version.h
ifneq ($(origin FW_VERSION),undefined)
override export FW_VERSION := $(value FW_VERSION)
endif

FW_STACK_TOP := 0x1000
FW_LOAD_ADDRESS := 0x2000

CFLAGS  = -+ -c99 -O=1343 -unsigned-char -D__geta4= -DNULL=0 \
	-DFW_STACK_TOP=$(FW_STACK_TOP) -DFW_LOAD_ADDRESS=$(FW_LOAD_ADDRESS) \
	-DAUX_SPI_BUFFER_ADDRESS=0x1004 \
	-DAUX_SPI_BUFFER_SIZE=32 \
	-DFATBUFFER_ADDRESS=0x1024 \
	-I. -I$(INCLUDE_DIR)/ -I$(LIBDIR)/

ASFLAGS = -eb
LDFLAGS  = -eb

### variables ###

# headers
HEADERS=spr_defs.h or32_defs.h hardware.h string.h swap.h errors.h mmc.h fat.h

ALL_SOURCES=$(BUILD_DIR)/keyboard.o $(BUILD_DIR)/hardware.o $(BUILD_DIR)/config.o $(BUILD_DIR)/fat.o $(BUILD_DIR)/fdd.o $(BUILD_DIR)/fpga.o \
	$(BUILD_DIR)/boot.o $(BUILD_DIR)/cdrom_image.o $(BUILD_DIR)/cdrom.o $(BUILD_DIR)/hdd.o $(BUILD_DIR)/main.o $(BUILD_DIR)/menu.o $(BUILD_DIR)/mmc.o $(BUILD_DIR)/spi.o \
	$(BUILD_DIR)/osd.o $(BUILD_DIR)/rafile.o $(BUILD_DIR)/hexdump.o $(BUILD_DIR)/uart.o $(BUILD_DIR)/errors.o \
	$(BUILD_DIR)/audiotrack.o $(BUILD_DIR)/bincue.o $(BUILD_DIR)/interrupts.o $(BUILD_DIR)/c64keys.o $(BUILD_DIR)/akiko.o \
	$(BUILD_DIR)/audio.o $(BUILD_DIR)/drivesounds.o $(BUILD_DIR)/rtc.o $(BUILD_DIR)/usbhid.o $(BUILD_DIR)/aux_spi.o \
	$(BUILD_DIR)/aux_hid.o


### build rules ###

.PHONY: all clean FORCE
.DELETE_ON_ERROR:
all: $(PROJECT).bin

version.h: FORCE $(VERSION_TOOL) $(VERSION_DEFINITIONS)
	$(PYTHON) $(VERSION_TOOL) firmware $@

bootcustominit.h: bootcustominit.s
	vasmm68k_mot -Fbin bootcustominit.s -o bootcustominit.bin
	xxd -i bootcustominit.bin > bootcustominit.h

fpga.asm main.asm: version.h
fpga.asm: $(VERSION_DEFINITIONS) Makefile
boot.asm: bootcustominit.h

$(PROJECT).bin: Makefile $(ALL_SOURCES) | $(BUILD_DIR)
	$(LD) $(LDFLAGS) -s_STACKSIZE=0x0 -s_STACKTOP=$(FW_STACK_TOP) -b $(FW_LOAD_ADDRESS) -M $(PROJECT).map -o $@ $(LIBDIR)/crt0.a $(LIBDIR)/lib832.a $(ALL_SOURCES)
	@echo
	@echo "Firmware build complete - copy $@ to SD card."
# clean
clean:
	@echo clean
	@-rm $(BUILD_DIR)/*.o
	@-rm *.asm
	@-rm $(PROJECT).bin
	@-rm $(PROJECT).map

%.asm: %.c
	$(CC) $(CFLAGS) -o=$@ $<

$(BUILD_DIR)/%.o: %.asm | $(BUILD_DIR)
	$(AS) $(ASFLAGS) -o $@ $<

$(BUILD_DIR):
	mkdir $(BUILD_DIR)

