`timescale 1ns / 1ps
`include "minimig_board.vh"
`include "minimig_defines.vh"
module mouse_tb;
  reg        clk = 0;
  reg        clk7_en = 0;
  reg        reset = 0;
  reg [ 8:1] reg_address_in = 0;
  reg [15:0] data_in = 0;
  wire [15:0] data_out, gold_out;
  reg [15:0] sampled = 0;
  reg [15:0] delayed = 0;
  reg [15:0] mouse = 0;
  reg        joystick_mode = 0;
  reg        analog_mode = 0;
  reg        second_joystick_mode = 0;
  reg [15:0] second_mouse = 0;
  integer old_pins, new_pins, value, mode, analog_case, m, d;
  reg [15:0] initial_count;

  // Cut only the
  // synchronized input/PS2 counters, leaving the changed production logic live.
  userio dut (
      .clk             (clk),
      .clk7_en         (clk7_en),
      .clk7n_en        (1'b0),
      .reset           (reset),
      .reg_address_in  (reg_address_in),
      .data_in         (data_in),
      .data_out        (data_out),
      .kbd_mouse_strobe(1'b0),
      .mouse0_btn      (3'd0),
      .mouse1_btn      (3'd0)
  );
  userio_gold gold (
      .clk             (clk),
      .clk7_en         (clk7_en),
      .clk7n_en        (1'b0),
      .reset           (reset),
      .reg_address_in  (reg_address_in),
      .data_in         (data_in),
      .data_out        (gold_out),
      .kbd_mouse_strobe(1'b0),
      .mouse0_btn      (3'd0),
      .mouse1_btn      (3'd0)
  );

  task check_counters;
    begin
      if ({dut.dmouse0dat, dut.dmouse1dat} !== {gold.dmouse0dat, gold.dmouse1dat})
        $fatal(
            1,
            "mouse counters old=%h new=%h value=%0d mode=%0d analog_case=%0d",
            delayed,
            sampled,
            value,
            mode,
            analog_case
        );
    end
  endtask

  initial begin
    force dut._sjoy1 = sampled;
    force gold._sjoy1 = sampled;
    force dut._djoy1 = delayed;
    force gold._djoy1 = delayed;
    force dut._tjoy2 = sampled;
    force gold._tjoy2 = sampled;
    force dut._djoy2 = delayed;
    force gold._djoy2 = delayed;
    force dut.anajoy = analog_mode;
    force gold.anajoy = analog_mode;
    force dut.mouse0dat = mouse;
    force gold.mouse0dat = mouse;
    force dut.joy1enable = joystick_mode;
    force gold.joy1enable = joystick_mode;
    force dut.joy2enable = second_joystick_mode;
    force gold.joy2enable = second_joystick_mode;
    force dut.mouse1dat = second_mouse;
    force gold.mouse1dat = second_mouse;
    // All four-pin transitions and all 8-bit starting values, on both axes
    // and both ports. Include digital and analog_case second-port pin mappings.
    for (analog_case = 0; analog_case < 2; analog_case = analog_case + 1) begin
      analog_mode = analog_case != 0;
      for (old_pins = 0; old_pins < 16; old_pins = old_pins + 1)
      for (new_pins = 0; new_pins < 16; new_pins = new_pins + 1) begin
        delayed = {4{old_pins[3:0]}};
        sampled = {4{new_pins[3:0]}};
        for (value = 0; value < 256; value = value + 1)
        for (mode = 0; mode < 3; mode = mode + 1) begin
          clk             = 0;
          initial_count   = {value[7:0], ~value[7:0]};
          dut.dmouse0dat  = initial_count;
          gold.dmouse0dat = initial_count;
          dut.dmouse1dat  = ~initial_count;
          gold.dmouse1dat = ~initial_count;
          clk7_en         = mode != 0;
          reg_address_in  = mode == 2 ? 8'h1b : 8'h00;  // JOYTEST
          data_in         = initial_count ^ 16'h5aa5;
          #2;
          clk = 1;
          #2;
          check_counters;
          if (mode == 0 && dut.dmouse0dat !== initial_count) $fatal(1, "mouse changed without clk7_en");
        end
      end
    end
    // Exhaust both bytes' mouse/docking inputs and both JOY0DAT modes.
    clk            = 0;
    clk7_en        = 0;
    reg_address_in = 8'h05;
    for (mode = 0; mode < 2; mode = mode + 1) begin
      joystick_mode = mode != 0;
      for (m = 0; m < 256; m = m + 1)
      for (d = 0; d < 256; d = d + 1) begin
        mouse           = {m[7:0], ~m[7:0]};
        dut.dmouse0dat  = {d[7:0], ~d[7:0]};
        gold.dmouse0dat = {d[7:0], ~d[7:0]};
        #2;
        if (data_out !== gold_out || ^data_out === 1'bx) $fatal(1, "JOY0DAT mismatch m=%0d d=%0d mode=%0d", m, d, mode);
      end
    end
    // Check the adjacent JOY1DAT branches while changing the JOY0DAT mux.
    reg_address_in = 8'h06;
    for (mode = 0; mode < 2; mode = mode + 1) begin
      second_joystick_mode = mode != 0;
      for (value = 0; value < 256; value = value + 1) begin
        second_mouse    = {value[7:0], ~value[7:0]};
        dut.dmouse1dat  = ~second_mouse;
        gold.dmouse1dat = ~second_mouse;
        #2;
        if (data_out !== gold_out || data_out !== (second_joystick_mode ? ~second_mouse : second_mouse))
          $fatal(1, "JOY1DAT mode %0d value %0d", mode, value);
      end
    end
    $display("PASS mouse: 393216 counter/enable/test-load cases and 131072 JOY0DAT cases and 512 JOY1DAT cases");
    $finish;
  end
endmodule
// @formatter: verible
