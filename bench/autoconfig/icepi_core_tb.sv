// Exercise the chipset bus and the board headers. Unrelated devices are
// omitted by Icarus -i and their contributions to the read bus held at zero.
`timescale 1ns / 1ps
module icepi_core_tb;
  parameter integer MODEL = 1;
  parameter bit RTG = 1;
  localparam bit TOCCATA = MODEL == 2;
  localparam [15:0] CAPS = {11'b0, 2'b11, TOCCATA, 1'b1, RTG};
  reg clk = 0, reset = 1, rd = 0, wr = 0;
  reg  [23:0] addr = 0;
  wire [23:1] addr_bus = addr[23:1];
  reg  [15:0] data = 0;
  reg  [ 1:0] fast = 0;
  wire [ 6:0] memory_config = {1'b0, fast, 4'b0};
  always #5 clk = ~clk;

  minimig_virtual_top #(
      .haveusbhid(1),
      .haveaudio(0),
      .havertg(RTG),
      .havec2p(1),
      .ram_64meg(2'b01)
  ) dut ();

  // With the feature off, the last page must still look empty.
  wire [15:0] empty;
  minimig_autoconfig disabled (
      .clk           (clk),
      .clk7_en       (1'b1),
      .reset         (reset),
      .address_in    (addr[8:1]),
      .data_in       (data),
      .data_out      (empty),
      .sel           (1'b1),
      .rd            (rd),
      .hwr           (wr),
      .lwr           (1'b0),
      .slowram_config(2'b00),
      .fastram_config(2'b00),
      .m68020        (1'b1),
      .ram_64meg     (2'b01)
  );

  task automatic write_byte(input [23:0] a, input [7:0] value);
    addr = a;
    data = {value, value};
    wr   = 1;
    @(negedge clk);
    if (dut.minimig.RAM1._we !== 1) $fatal(1, "RAM write at %h", a);
    wr = 0;
    @(negedge clk);
  endtask

  task automatic read_word(input [23:0] a, input [15:0] value);
    addr = a;
    rd   = 1;
    repeat (2) @(negedge clk);
    if (dut.minimig.cpu_data_in !== value) $fatal(1, "addr %h got %h expected %h", a, dut.minimig.cpu_data_in, value);
    if (dut.minimig.RAM1._oe !== 1) $fatal(1, "RAM read at %h", a);
    if (empty !== 16'hffff) $fatal(1, "Core advertised on disabled build");
    rd = 0;
  endtask

  task automatic restart(input [1:0] ram_size);
    fast  = ram_size;
    reset = 1;
    repeat (4) @(negedge clk);
    reset = 0;
    repeat (3) @(negedge clk);
    if (dut.minimig.icepi_configured !== 0) $fatal(1, "stale mapping after reset");
    if (fast != 0) begin
      read_word('he80000, 'hefff);
      write_byte('he80048, 'h20);
    end
    if (fast == 3)
      repeat (3) begin
        read_word('he80000, 'hafff);
        write_byte('he80044, 'h40);
      end
    if (TOCCATA) begin
      read_word('he80006, 'h3fff);
      if (ram_size[0]) write_byte('he80048, 'he9);
      else write_byte('he8004c, 0);
    end
    read_word('he80000, 'hcfff);
    read_word('he80002, 'h1fff);
    read_word('he80004, 'hcfff);
    read_word('he80006, 'hefff);
    read_word('he80010, 'hefff);
    read_word('he80012, 'hcfff);
    read_word('he80014, 'h6fff);
    read_word('he80016, 'h3fff);
  endtask

  integer        slot;
  reg     [23:0] base;
  initial begin
    force dut.minimig.clk = clk;
    force dut.minimig.clk7_en = 1;
    force dut.minimig.reset = reset;
    force dut.minimig.memory_config = memory_config;
    force dut.minimig.cpu_config = 4'b0011;
    force dut.minimig.dbr = 0;
    force dut.minimig.cpu_address_out = addr_bus;
    force dut.minimig.cpu_data_out = data;
    force dut.minimig.cpu_rd = rd;
    force dut.minimig.cpu_hwr = wr;
    force dut.minimig.cpu_lwr = 0;
    force dut.minimig.custom_data_out = 0;
    force dut.minimig.ramdata_in = 16'hffff;
    force dut.minimig.cia_data_out = 0;
    force dut.minimig.gayle_data_out = 0;
    force dut.minimig.toc_data_out = 0;
    force dut.minimig.ctrl_data_out = 0;
    force dut.minimig.cart_data_out = 0;
    force dut.minimig.sel_cart = 0;
    force dut.minimig.ovl = 0;
    for (slot = 'he9; slot <= 'hef; slot = slot + 1) begin
      base = slot << 16;
      restart(slot - 'he9);
      read_word(base, 0);
      write_byte(base, 8'hff);
      write_byte('he8004a, slot << 4);
      read_word('he80000, 'hcfff);
      write_byte('he80048, slot);
      read_word('he80000, 'hffff);
      read_word(base, 'h4943);
      read_word(base + 2, 1);
      read_word(base + 4, MODEL);
      read_word(base + 6, CAPS);
      read_word(base + 8, 0);
      read_word(base + 'h100, 0);
      read_word(base + 'hfffe, 0);
      write_byte(base, 'hff);
      write_byte('he80048, 8'hea);
      read_word(base, 'h4943);
    end
    restart(0);
    write_byte('he8004c, 0);
    write_byte('he80048, 'heb);
    read_word('he80000, 'hffff);
    read_word('heb0000, 0);
    $display("PASS IcePi Core model=%0d RTG=%b caps=%h, Zorro II enumeration and RAM isolation", MODEL, RTG, CAPS);
    $finish;
  end
endmodule

// @formatter: verible
