`timescale 1ns / 1ps

module firmware_upload_tb;
  // The 832 bridge remaps the upper address bits before cfide sees them.
  localparam [31:0] CONTROL = 32'h0f97ff30;
  localparam [31:0] DATA = 32'h0f97ff34;

  reg            sysclk = 0;
  reg            usbclk = 0;
  reg            reset_n = 1;
  reg     [31:2] addr = 0;
  reg     [31:0] data = 0;
  reg            req = 0;
  wire           ack;
  tri0    [ 1:0] usb_dp;
  tri0    [ 1:0] usb_dn;
  integer        writes = 0;

  always #4.375 sysclk = ~sysclk;
  always #8.333 usbclk = ~usbclk;

  cfide dut (
      .sysclk              (sysclk),
      .usbclk              (usbclk),
      .reset_n             (reset_n),
      .addr                (addr),
      .d                   (data),
      .q                   (),
      .req                 (req),
      .wr                  (1'b1),
      .ack                 (ack),
      .aux_spi_csn         (1'b1),
      .aux_spi_clk         (1'b0),
      .aux_spi_mosi        (1'b0),
      .sd_di               (1'b1),
      .sd_dimm             (1'b1),
      .sd_ack              (1'b1),
      .debugRxD            (1'b1),
      .menu_button         (1'b1),
      .audio_buf           (1'b0),
      .audio_amiga         (1'b0),
      .vbl_int             (1'b0),
      .c64_keys            (64'd0),
      .c64_present         (1'b0),
      .keyboard_done       (1'b0),
      .keyboard_unavailable(1'b0),
      .amiga_addr          (8'd0),
      .amiga_req           (1'b0),
      .amiga_wr            (1'b0),
      .amiga_d             (16'd0),
      .usb_dp              (usb_dp),
      .usb_dn              (usb_dn),
      .clk_28              (sysclk),
      .tick_in             (1'b0)
  );

  `define HOST dut.gen_usbhid_usbhid_u_usb_hid_host

  always @(posedge `HOST.rom_b_clk) begin
    if (`HOST.rom_b_en && `HOST.rom_b_we) begin
      if (`HOST.reset !== 1'b1) $fatal(1, "RAM write with the host running");
      writes <= writes + 1;
    end
  end

  task automatic write_reg(input reg [31:0] address, input reg [31:0] value);
    integer writes_before;
    writes_before = writes;
    addr          = address[31:2];
    data          = value;
    req           = 1;
    @(negedge sysclk);
    if (ack !== 1'b0 || writes != writes_before) $fatal(1, "Early loader ACK or RAM write");
    @(negedge sysclk);
    if (address == DATA && ack !== 1'b1) $fatal(1, "Missing DATA ACK on the second sysclk edge");
    while (ack !== 1'b1) @(negedge sysclk);
    req = 0;
    do @(negedge sysclk); while (ack !== 1'b0);
  endtask

  function automatic [7:0] image_byte(input integer address);
    case (address)
      0: image_byte = 8'h79;  // BJMP 0x400
      1: image_byte = 8'h80;
      1024: image_byte = 8'h31;  // SETTYPE keyboard
      1025: image_byte = 8'h01;
      1026: image_byte = 8'h79;  // BJMP 0x400
      1027: image_byte = 8'h80;
      default: image_byte = 8'(address ^ (address >> 8));
    endcase
  endfunction

  task automatic upload_image(input reg [31:0] begin_cmd, input reg [31:0] run_cmd);
    integer writes_before;
    writes_before = writes;
    write_reg(CONTROL, begin_cmd);
    if (`HOST.reset !== 1'b1) $fatal(1, "BEGIN acknowledged before USB reset");
    for (integer index = 0; index < 2047; index++) write_reg(DATA, {24'd0, image_byte(index)});
    write_reg(CONTROL, run_cmd);
    if (`HOST.reset !== 1'b1) $fatal(1, "RUN accepted one byte early");
    write_reg(DATA, {24'd0, image_byte(2047)});
    if (writes != writes_before + 2048) $fatal(1, "Incorrect upload write count");
    write_reg(DATA, 32'hff);
    if (writes != writes_before + 2048) $fatal(1, "Write past end of RAM");
    for (integer index = 0; index < 2048; index++)
      if (`HOST.dual_rom.rom.mem[index] !== image_byte(index)) $fatal(1, "Wrong byte at address %0d", index);

    // Neither reserved opcode may release reset or restart the upload.
    write_reg(CONTROL, 0);
    write_reg(CONTROL, 3);
    if (`HOST.reset !== 1'b1) $fatal(1, "Reserved command released USB reset");
    write_reg(CONTROL, run_cmd);
    if (`HOST.reset !== 1'b0) $fatal(1, "RUN acknowledged before USB reset release");
    repeat (30) @(negedge usbclk);
    if (`HOST.typ_next[2:0] !== 3'd1) $fatal(1, "Host did not execute the uploaded image");
  endtask

  initial begin
    #1 reset_n = 0;
    repeat (6) @(negedge sysclk);
    reset_n = 1;
    repeat (8) @(negedge sysclk);
    if (`HOST.reset !== 1'b0) $fatal(1, "Built-in image was held in reset");

    write_reg(DATA, 32'hff);
    if (writes != 0) $fatal(1, "Data write accepted before BEGIN");

    write_reg(CONTROL, 1);
    write_reg(DATA, 32'hff);
    write_reg(CONTROL, 2);
    if (`HOST.reset !== 1'b1 || writes != 1) $fatal(1, "Incomplete image accepted");

    reset_n = 0;
    repeat (6) @(negedge sysclk);
    reset_n = 1;
    repeat (8) @(negedge sysclk);
    if (`HOST.reset !== 1'b1) $fatal(1, "Reset released an incomplete image");

    upload_image(1, 2);
    upload_image(32'hfd, 32'hfe);
    $display("PASS USB firmware upload across sysclk and usbclk");
    $finish;
  end

  initial #1_000_000 $fatal(1, "Timed out waiting for the firmware uploader");

  `undef HOST
endmodule

// @formatter: verible
