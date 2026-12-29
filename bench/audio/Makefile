RTL := ../../rtl

.PHONY: test
test: paula host

.PHONY: paula host
paula:
	@set -eu; tmp=$$(mktemp -d); trap 'rm -rf "$$tmp"' EXIT; \
	iverilog -g2005 -s paula_audio_filter_tb -o "$$tmp/paula" \
		paula_audio_filter_tb.v $(RTL)/audio/paula_audio_filter.v; \
	vvp "$$tmp/paula"

# GHDL emits the VHDL memory name "buf", a reserved Verilog primitive.
host:
	@set -eu; tmp=$$(mktemp -d); trap 'rm -rf "$$tmp"' EXIT; \
	ghdl synth --std=08 --out=verilog $(RTL)/rtg/VideoStream.vhd -e VideoStream  >"$$tmp/raw.v"; \
	sed 's/\<buf\>/sample_ram/g' "$$tmp/raw.v" >"$$tmp/fifo.v"; \
	for enabled in 0 1; do \
		iverilog -g2012 -i -s host_audio_tb -I../../fpga/icepi-zero-xl -I$(RTL)/soc \
			-Phost_audio_tb.ENABLED=$$enabled -o "$$tmp/audio" "$$tmp/fifo.v" \
			$(RTL)/soc/minimig_virtual_top.v host_audio_tb.sv; \
		vvp "$$tmp/audio"; \
	done
