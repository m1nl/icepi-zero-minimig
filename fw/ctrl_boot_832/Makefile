BASE	=
832DIR = ../../EightThirtyTwo
CC      = $(832DIR)/vbcc/bin/vbcc832
GCC		= gcc
LD      = $(832DIR)/832a/832l
AS      = $(832DIR)/832a/832a
CP      = objcopy
DUMP    = objdump

BUILD_DIR = 832obj
LIB_DIR=$(832DIR)/lib832
INCLUDE_DIR = $(832DIR)/include
STARTUP_DIR = $(832DIR)/Lib

ROMGEN = $(832DIR)/romgen/romgen
PYTHON ?= python3
VERSION_TOOL = ../build_version.py
VERSION_DEFINITIONS = ../build_version.h
ifneq ($(origin CORE_VERSION),undefined)
override export CORE_VERSION := $(value CORE_VERSION)
endif

# we use mincrt0.s from here
STARTUP_DIR = .

# we fetch ROM prologue / epilogue from here
RTL_DIR = ./

PROJECT=OSDBoot_832

### flags ###

CFLAGS  = -+ -c99 -Dprg_start=0x2000 -DOSDNAME=\"832OSDU0BIN\" -O=1311 -size -unsigned-char -DNULL=0 -I. -I$(INCLUDE_DIR)/ -I$(COMMON_DIR)/ -I../OSD/
ASFLAGS = -eb
LDFLAGS  = -eb
override BOOT_STACK_SIZE := 0x240

### variables ###

# headers
HEADERS=spr_defs.h or32_defs.h hardware.h string.h swap.h errors.h mmc.h fat.h

# common sources
COMMON_SOURCES=$(BUILD_DIR)/boot.o $(BUILD_DIR)/spi.o $(BUILD_DIR)/swap.o \
	$(BUILD_DIR)/minfat.o $(BUILD_DIR)/uart.o $(BUILD_DIR)/checksum.o $(BUILD_DIR)/hexdump.o

# all sources
ALL_SOURCES = $(LIB_DIR)/crt0.a $(ASM_SOURCES) $(COMMON_SOURCES) $(LIB_DIR)/lib832.a

### build rules ###

.PHONY: all clean FORCE
.DELETE_ON_ERROR:
all: $(PROJECT).bin $(PROJECT)_ROM.vhd $(PROJECT)_ROM_word.vhd

$(BUILD_DIR)/core-version.bin: FORCE $(VERSION_TOOL) $(VERSION_DEFINITIONS) | $(BUILD_DIR)
	$(PYTHON) $(VERSION_TOOL) core $@

$(BUILD_DIR)/$(PROJECT).bin $(PROJECT).map &: Makefile $(ALL_SOURCES) | $(BUILD_DIR)
	$(LD) $(LDFLAGS) -s_STACKSIZE=$(BOOT_STACK_SIZE) -M $(PROJECT).map -o $(BUILD_DIR)/$(PROJECT).bin $(ALL_SOURCES)

$(PROJECT).bin: $(BUILD_DIR)/$(PROJECT).bin $(PROJECT).map $(BUILD_DIR)/core-version.bin $(VERSION_TOOL) $(VERSION_DEFINITIONS)
	$(PYTHON) $(VERSION_TOOL) rom $@ $(BUILD_DIR)/$(PROJECT).bin $(PROJECT).map $(BUILD_DIR)/core-version.bin --stack-size $(BOOT_STACK_SIZE)

# clean
clean:
	@echo clean
	@-rm -rf $(BUILD_DIR)/*.o
	@-rm *.asm

$(ROMGEN): $(832DIR)/romgen/romgen.c
	$(MAKE) -C $(832DIR)/romgen

%_ROM.vhd %_ROM_word.vhd &: %.bin $(ROMGEN) $(addprefix $(RTL_DIR),rom_prologue.vhd rom_epilogue.vhd rom_prologue_word.vhd rom_epilogue_word.vhd)
	{ sed 's/soc_firmware/$*_ROM/' $(RTL_DIR)/rom_prologue.vhd && \
	  $(ROMGEN) $*.bin && cat $(RTL_DIR)/rom_epilogue.vhd; } >$*_ROM.vhd.tmp
	{ sed 's/soc_firmware/$*_ROM/' $(RTL_DIR)/rom_prologue_word.vhd && \
	  $(ROMGEN) -w $*.bin && cat $(RTL_DIR)/rom_epilogue_word.vhd; } >$*_ROM_word.vhd.tmp
	mv $*_ROM.vhd.tmp $*_ROM.vhd
	mv $*_ROM_word.vhd.tmp $*_ROM_word.vhd

boot.asm: bootdiag.h

bootdiag.h: bootdiag.s
	vasmm68k_mot -Fbin bootdiag.s -o bootdiag.bin
	xxd -i bootdiag.bin > bootdiag.h

%.asm: %.c | $(BUILD_DIR)/core-version.bin
	$(CC) $(CFLAGS) -o=$@ $<

$(BUILD_DIR)/%.o: %.asm | $(BUILD_DIR)
	$(AS) $(ASFLAGS) -o $@ $<

$(BUILD_DIR)/%.o: $(STARTUP_DIR)/%.S | $(BUILD_DIR)
	$(AS) $(ASFLAGS) -o $@ $<

$(BUILD_DIR):
	mkdir $(BUILD_DIR)

