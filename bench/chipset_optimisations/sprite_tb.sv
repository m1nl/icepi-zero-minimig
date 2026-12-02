`timescale 1ns / 1ps
module sprite_tb;
  reg        clk = 0;
  reg        clk7_en = 0;
  reg        reset = 0;
  reg        aen = 0;
  reg [15:0] fmode = 0;
  reg [ 1:0] address = 0;
  reg [ 8:0] hpos = 0;
  reg        shift = 0;
  reg [15:0] spr_dat = 0;
  reg [ 1:0] spr_bankwr_idx = 0;
  reg [15:0] data_in = 0;
  wire [1:0] sprdata, gold_data;
  wire attach, gold_attach;
  integer i, j, width_mode, speed, reloads = 0, drains = 0;
  integer seed = 32'h1a2b3c;

  denise_sprites_shifter dut (
      .clk           (clk),
      .clk7_en       (clk7_en),
      .reset         (reset),
      .aen           (aen),
      .fmode         (fmode),
      .address       (address),
      .hpos          (hpos),
      .shift         (shift),
      .spr_dat       (spr_dat),
      .spr_bankwr_idx(spr_bankwr_idx),
      .data_in       (data_in),
      .sprdata       (sprdata),
      .attach        (attach)
  );
  denise_sprites_shifter_gold gold (
      .clk           (clk),
      .clk7_en       (clk7_en),
      .reset         (reset),
      .aen           (aen),
      .fmode         (fmode),
      .address       (address),
      .hpos          (hpos),
      .shift         (shift),
      .spr_dat       (spr_dat),
      .spr_bankwr_idx(spr_bankwr_idx),
      .data_in       (data_in),
      .sprdata       (gold_data),
      .attach        (gold_attach)
  );

  task tick;
    begin
      clk = 0;
      #2;
      if (dut.reload) reloads = reloads + 1;
      if (shift && dut.idx_last && !dut.reload && !(clk7_en && dut.load)) drains = drains + 1;
      clk = 1;
      #2;
      if ({sprdata, attach, dut.shiftidx, dut.bankrd_idx, dut.load, dut.armed} !==
          {gold_data, gold_attach, gold.shiftidx, gold.bankrd_idx, gold.load, gold.armed})
        $fatal(1, "sprite mismatch cycle %0d", i);
      if ({dut.bitb, dut.bita} !== {gold.shiftb[15], gold.shifta[15]})
        $fatal(1, "sprite selected bit mismatch cycle %0d index %0d", i, dut.shiftidx);
    end
  endtask

  task write_control(input reg [1:0] adr, input reg [15:0] value);
    begin
      clk7_en = 1;
      aen     = 1;
      address = adr;
      data_in = value;
      tick;
      aen = 0;
    end
  endtask

  initial begin
    // Seed unreset state once in both modules, plus the equivalent new encoding.
    dut.shifta       = 0;
    gold.shifta      = 0;
    dut.shiftb       = 0;
    gold.shiftb      = 0;
    dut.shiftidx     = 0;
    gold.shiftidx    = 0;
    dut.drained      = 0;
    dut.sprdata_r    = 0;
    gold.sprdata_r   = 0;
    dut.bankrd_idx   = 0;
    gold.bankrd_idx  = 0;
    dut.bankrd_buf   = 0;
    gold.bankrd_buf  = 0;
    dut.bankwr_buf   = 0;
    gold.bankwr_buf  = 0;
    dut.bankwr_reg   = 0;
    gold.bankwr_reg  = 0;
    dut.ram_wea      = 0;
    gold.ram_wea     = 0;
    dut.load         = 0;
    gold.load        = 0;
    dut.armed        = 0;
    gold.armed       = 0;
    dut.hstart       = 9'h1ff;
    gold.hstart      = 9'h1ff;
    dut.attach       = 0;
    gold.attach      = 0;
    dut.ram.addrb_r  = 0;
    gold.ram.addrb_r = 0;
    for (j = 0; j < 8; j = j + 1) begin
      dut.ram.mem0[j]  = 16'ha59c ^ (16'h1234 * j);
      gold.ram.mem0[j] = dut.ram.mem0[j];
      dut.ram.mem1[j]  = 16'h5a63 ^ (16'h4321 * j);
      gold.ram.mem1[j] = dut.ram.mem1[j];
    end
    // All four FMODE encodings, low/high/superhires shift rates, >64 shifts,
    // stalls, live FMODE changes after drain, and rearming/restarting.
    for (width_mode = 0; width_mode < 4; width_mode = width_mode + 1)
    for (speed = 1; speed <= 4; speed = speed * 2) begin
      shift = 0;
      hpos  = 0;
      write_control(0, 16'h0020);  // hstart = 64
      write_control(1, 0);
      fmode   = width_mode << 2;
      spr_dat = $random(seed);
      write_control(2, 0);
      for (i = 0; i < 420; i = i + 1) begin
        clk7_en = (i % 4 == 0);
        hpos    = i < 12 ? 9'd64 : 9'd100;
        shift   = (i % speed == 0) && (i % 19 != 0);
        if (i == 330) fmode = ~fmode;
        tick;
      end
      reset   = 1;
      clk7_en = 1;
      tick;
      reset = 0;
    end
    // Arbitrary CPU/Copper writes, DMA banks, hits, reset and overlapping shift/load.
    for (i = 0; i < 40000; i = i + 1) begin
      clk7_en        = (i % 4 == 0);
      shift          = ($random(seed) & 3) != 0;
      aen            = ($random(seed) & 7) == 0;
      address        = $random(seed);
      data_in        = $random(seed);
      spr_dat        = $random(seed);
      spr_bankwr_idx = $random(seed);
      fmode          = $random(seed);
      reset          = (i % 997 == 0);
      hpos           = (i % 101 < 8) ? dut.hstart : $random(seed);
      tick;
    end
    if (reloads == 0 || drains == 0) $fatal(1, "sprite coverage missing reload/drain");
    $display("PASS sprite: all FMODEs/rates, stalls, drain/restart/reset, 40000 random cycles; reloads=%0d drains=%0d",
             reloads, drains);
    $finish;
  end
endmodule
// @formatter: verible
