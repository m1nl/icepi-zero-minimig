`define LATTICE

`define MINIMIG_VIRTUAL
`define MINIMIG_STATIC_HDMI_TIMING
`define MINIMIG_ICEPI_MODEL 16'd2
`define MINIMIG_USB
`define MINIMIG_PAULA_AUDIO_FILTER
`define MINIMIG_TOCCATA_HDMI

// Four posted CPU writes with byte merging and same-row extended drains.
`define MINIMIG_SDRAM_WRITE_QUEUE

// Use combinational ECP5 DSPs for the blitter barrel shifters.
`define MINIMIG_ECP5_BLITTER_DSP
