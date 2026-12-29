// Feed a known 832 stereo burst into the production FIFO. Omit the CPUs,
// SDRAM controller and unrelated peripherals. Override only simulation parameters.
`timescale 1ns / 1ps
module host_audio_tb;
  parameter bit ENABLED = 0;
  reg fast = 0, slow = 0, tick = 0, enable = 0, fill = 0;
  reg [15:0] word_in = 0;
  always #5 fast = ~fast;
  always #20 slow = ~slow;
  wire [15:0] left, right;
  minimig_virtual_top #(
      .haveaudio(ENABLED)
  ) dut (
      .AUDIO_HDMI_L(left),
      .AUDIO_HDMI_R(right)
  );
  task automatic check_pair(input [15:0] l, input [15:0] r);
    repeat (2) @(negedge slow);
    if ({left, right} !== {l, r}) $fatal(1, "got %h %h, expected %h %h", left, right, l, r);
  endtask
  task automatic push(input [15:0] sample);
    word_in = {sample[7:0], sample[15:8]};
    fill    = 1;
    @(negedge fast);
    fill = 0;
  endtask
  task automatic advance;
    @(negedge slow);
    tick = 1;
    @(negedge slow);
    tick = 0;
  endtask
  initial begin
    force dut.CLK_114 = fast;
    force dut.CLK_28 = slow;
    force dut.AUDIO_TICK = tick;
    force dut.reset_out = 1;
    force dut.aud_ena_host = enable;
    force dut.aud_fill = fill;
    force dut.aud_ramack = 0;
    force dut.aud_fromram = word_in;
    force dut.paula_hdmi_l = 16'd50;
    force dut.paula_hdmi_r = -16'd50;
    force dut.ldata_toc = 16'd10;
    force dut.rdata_toc = -16'd10;
    check_pair(60, -60);
    enable = 1;
    advance();
    check_pair(60, -60);
    if (dut.aud_ramreq !== ENABLED) $fatal(1, "unexpected host audio request");
    if (ENABLED && dut.aud_ramaddr !== 26'h6f0000) $fatal(1, "wrong host buffer");
    @(negedge fast);
    push(100);
    push(-200);
    push(32767);
    push(-32768);
    push(-400);
    push(500);
    push(0);
    push(0);
    advance();
    if (ENABLED) check_pair(160, -260);
    else check_pair(60, -60);
    advance();
    if (ENABLED) check_pair(32767, -32768);
    else check_pair(60, -60);
    advance();
    if (ENABLED) check_pair(-340, 440);
    else check_pair(60, -60);
    enable = 0;
    check_pair(60, -60);
    if (dut.aud_ramreq !== 0) $fatal(1, "stale request after stop");
    $display("PASS host audio enabled=%b, stereo cadence, clipping and mute", ENABLED);
    $finish;
  end
endmodule

// @formatter: verible
