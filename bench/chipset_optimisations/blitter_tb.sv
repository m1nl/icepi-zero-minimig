`timescale 1ns / 1ps
module blitter_tb;
  reg        clk = 0;
  reg        clk7_en = 0;
  reg        reset = 0;
  reg [ 1:0] ptrsel = 0;
  reg [ 1:0] modsel = 0;
  reg        enaptr = 0;
  reg [ 3:0] control = 0;
  reg [15:0] data_in = 0;
  reg [ 8:1] reg_address_in = 0;
  wire [20:1] address, gold_address;
  wire sign_out, gold_sign;
  reg [19:0] pointer;
  reg [14:0] modulo;
  integer m, c, p, i, j;
  integer seed = 32'h1937;

  agnus_blitter_adrgen dut (
      .clk           (clk),
      .clk7_en       (clk7_en),
      .reset         (reset),
      .ptrsel        (ptrsel),
      .modsel        (modsel),
      .enaptr        (enaptr),
      .incptr        (control[0]),
      .decptr        (control[1]),
      .addmod        (control[2]),
      .submod        (control[3]),
      .data_in       (data_in),
      .reg_address_in(reg_address_in),
      .address_out   (address),
      .sign_out      (sign_out)
  );
  agnus_blitter_adrgen_gold gold (
      .clk           (clk),
      .clk7_en       (clk7_en),
      .reset         (reset),
      .ptrsel        (ptrsel),
      .modsel        (modsel),
      .enaptr        (enaptr),
      .incptr        (control[0]),
      .decptr        (control[1]),
      .addmod        (control[2]),
      .submod        (control[3]),
      .data_in       (data_in),
      .reg_address_in(reg_address_in),
      .address_out   (gold_address),
      .sign_out      (gold_sign)
  );

  task check_arithmetic;
    begin
      if (dut.newptr !== gold.newptr || sign_out !== gold_sign)
        $fatal(1, "blitter arithmetic ptr=%h mod=%h control=%h", pointer, modulo, control);
    end
  endtask

  initial begin
    // Cut at the register-bank outputs: every modulo/control combination,
    // with carry/borrow and sign boundaries in the full 20-bit pointer.
    force dut.bltptr_out = pointer;
    force gold.bltptr_out = pointer;
    force dut.bltmod_out = modulo;
    force gold.bltmod_out = modulo;
    for (p = 0; p < 5; p = p + 1) begin
      case (p)
        0: pointer = 20'h00000;
        1: pointer = 20'h00001;
        2: pointer = 20'h07fff;
        3: pointer = 20'h08000;
        4: pointer = 20'hfffff;
      endcase
      for (m = 0; m < 32768; m = m + 1) begin
        modulo = m[14:0];
        for (c = 0; c < 16; c = c + 1) begin
          control = c[3:0];
          #1;
          check_arithmetic;
        end
      end
    end
    release dut.bltptr_out;
    release gold.bltptr_out;
    release dut.bltmod_out;
    release gold.bltmod_out;
    // Both original banks lack reset: seed identical arbitrary initial state.
    for (j = 0; j < 4; j = j + 1) begin
      dut.bltpth[j]  = 0;
      gold.bltpth[j] = 0;
      dut.bltptl[j]  = 0;
      gold.bltptl[j] = 0;
      dut.bltmod[j]  = 0;
      gold.bltmod[j] = 0;
    end
    // Exercise actual register writes, bank selection, enables and updates.
    for (i = 0; i < 20000; i = i + 1) begin
      clk     = 0;
      clk7_en = $random(seed);
      reset   = $random(seed);
      ptrsel  = $random(seed);
      modsel  = $random(seed);
      enaptr  = $random(seed);
      control = $random(seed);
      data_in = $random(seed);
      case (i % 3)
        0: reg_address_in = 8'h24 + (i % 8);  // pointer high/low words
        1: reg_address_in = 8'h30 + (i % 4);  // modulo registers
        2: reg_address_in = 0;
      endcase
      #2;
      check_arithmetic;
      if (address !== gold_address) $fatal(1, "blitter address before edge");
      clk = 1;
      #2;
      check_arithmetic;
      if (address !== gold_address) $fatal(1, "blitter address after edge");
      for (j = 0; j < 4; j = j + 1)
      if ({dut.bltpth[j], dut.bltptl[j], dut.bltmod[j]} !== {gold.bltpth[j], gold.bltptl[j], gold.bltmod[j]})
        $fatal(1, "blitter register bank %0d cycle %0d", j, i);
    end
    $display("PASS blitter: 2621440 arithmetic cases and 20000 bank-update cycles");
    $finish;
  end
endmodule
// @formatter: verible
