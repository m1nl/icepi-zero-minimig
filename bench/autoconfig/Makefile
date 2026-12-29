ROOT := ../..
RTL := $(ROOT)/rtl
SOURCES := $(RTL)/soc/minimig_virtual_top.v $(RTL)/minimig/minimig.v \
           $(RTL)/minimig/minimig_autoconfig.v $(RTL)/minimig/minimig_autoconfig_rom.v \
           $(RTL)/minimig/gary.v $(RTL)/minimig/minimig_bankmapper.v \
           $(RTL)/minimig/minimig_sram_bridge.v

.PHONY: test
test:
	@set -eu; tmp=$$(mktemp -d); trap 'rm -rf "$$tmp"' EXIT; \
	for board in icepi-zero icepi-zero-xl fleaohm; do \
		case $$board in icepi-zero) model=1;; icepi-zero-xl) model=2;; fleaohm) model=3;; esac; \
		for rtg in 0 1; do \
			iverilog -g2012 -i -s icepi_core_tb -I$(ROOT)/fpga/$$board -I$(RTL)/soc \
				-Picepi_core_tb.MODEL=$$model -Picepi_core_tb.RTG=$$rtg \
				-o "$$tmp/sim" $(SOURCES) icepi_core_tb.sv; \
			vvp "$$tmp/sim"; \
		done; \
	done
