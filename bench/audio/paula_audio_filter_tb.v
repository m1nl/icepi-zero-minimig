`timescale 1ns / 1ps
module paula_audio_filter_tb;
  reg                clk = 0;
  reg                reset = 1;
  reg                enable = 0;
  reg                window_end = 0;
  reg signed  [15:0] left_in = 0;
  reg signed  [15:0] right_in = 0;
  wire signed [15:0] left_out;
  wire signed [15:0] right_out;
  always #5 clk = ~clk;
  paula_audio_filter dut (
      .clk       (clk),
      .reset     (reset),
      .window_end(window_end),
      .enable    (enable),
      .left_in   (left_in),
      .right_in  (right_in),
      .left_out  (left_out),
      .right_out (right_out)
  );

  // Start one interval. The output at the end of this task describes the
  // preceding interval, just before the CDC captures it.
  task drive_sample(input signed [15:0] left, input signed [15:0] right, input integer clocks);
    begin
      left_in    = left;
      right_in   = right;
      window_end = 1;
      @(negedge clk);
      window_end = 0;
      repeat (clocks - 1) @(negedge clk);
    end
  endtask

  task restart;
    begin
      reset = 1;
      @(negedge clk);
      if ({left_out, right_out} !== 32'd0) $fatal(1, "Reset did not mute");
      reset = 0;
    end
  endtask

  // Constant samples per window isolate the 48 kHz LED response.
  task check_tone(input real frequency, input real min_db, input real max_db);
    integer n;
    real angle, sine_sum, cosine_sum, gain_db;
    begin
      restart;
      enable     = 1;
      sine_sum   = 0;
      cosine_sum = 0;
      for (n = 0; n < 2048; n = n + 1) begin
        angle = 6.28318530718 * frequency * n / 48000.0;
        drive_sample($rtoi(24000.0 * $sin(angle)), 0, 595 + (n % 2));
        if (right_out !== 0) $fatal(1, "Stereo leak");
        if (n >= 128) begin
          sine_sum   = sine_sum + $itor(left_out) * $sin(angle);
          cosine_sum = cosine_sum + $itor(left_out) * $cos(angle);
        end
      end
      gain_db = 20.0 * $log10($sqrt(sine_sum * sine_sum + cosine_sum * cosine_sum) / (24000.0 * 1920 / 2.0));
      $display("%0.0f Hz LED gain %0.3f dB", frequency, gain_db);
      if (gain_db < min_db || gain_db > max_db) $fatal(1, "Unexpected LED gain");
    end
  endtask

  integer n;
  reg left_clipped, right_clipped;
  initial begin
    @(negedge clk);
    restart;
    drive_sample(-12000, 6000, 200);
    if ({left_out, right_out} !== 0) $fatal(1, "First interval was not muted");
    left_in  = 11800;
    right_in = -5900;
    repeat (395) @(negedge clk);
    drive_sample(32767, -32768, 596);
    // 200 * -12000 + 395 * 11800 = 595 * 3800
    if (left_out !== 16'sd3800 || right_out !== -16'sd1900) $fatal(1, "Incorrect time weighting");
    enable = 1;
    drive_sample(-32768, 32767, 595);
    // First step from bypass is y + (x-y)/8 with zero velocity.
    if (left_out !== 16'sd7420 || right_out !== -16'sd5759) $fatal(1, "Incorrect filter transition");
    enable = 0;
    drive_sample(-32768, 32767, 596);
    if (left_out !== 16'sh8000 || right_out !== 16'sh7fff) $fatal(1, "Bypass changed extrema");
    enable = 1;
    drive_sample(32767, -32768, 595);
    if (left_out !== 16'sh8000 || right_out !== 16'sh7fff) $fatal(1, "Stale history on re-enable");
    left_clipped  = 0;
    right_clipped = 0;
    for (n = 0; n < 80; n = n + 1) begin
      drive_sample(32767, -32768, 596);
      if (left_out === 16'sh7fff) left_clipped = 1;
      if (right_out === 16'sh8000) right_clipped = 1;
      if (n > 8 && (left_out < 0 || right_out > 0)) $fatal(1, "Step wrapped");
    end
    if (!left_clipped || !right_clipped) $fatal(1, "Step did not saturate");
    repeat (1200) @(negedge clk);
    if ({left_out, right_out} !== 0) $fatal(1, "Stalled HDMI retained a partial sample");
    drive_sample(0, 0, 595);
    drive_sample(0, 0, 596);
    if ({left_out, right_out} !== 0) $fatal(1, "Restart retained old state");
    check_tone(1000, -0.1, 0.1);
    check_tone(3275, -3.4, -3.15);
    check_tone(10000, -19.2, -18.9);
    $display("PASS Paula HDMI averaging and LED filter");
    $finish;
  end
endmodule

// @formatter: verible
