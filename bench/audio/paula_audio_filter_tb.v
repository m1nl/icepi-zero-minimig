`timescale 1ns / 1ps

module paula_audio_filter_tb;
  reg                clk = 1'b0;
  reg                reset = 1'b1;
  reg                enable = 1'b0;
  reg signed  [14:0] left_in = 15'sd0;
  reg signed  [14:0] right_in = 15'sd0;
  wire signed [15:0] left_out;
  wire signed [15:0] right_out;

  paula_audio_filter dut (
      .clk      (clk),
      .reset    (reset),
      .enable   (enable),
      .left_in  (left_in),
      .right_in (right_in),
      .left_out (left_out),
      .right_out(right_out)
  );

  always #5 clk = ~clk;

  task drive_sample(input signed [14:0] left, input signed [14:0] right);
    begin
      left_in  = left;
      right_in = right;
      repeat (256) @(negedge clk);
    end
  endtask

  task check_tone(input real frequency, input real min_db, input real max_db);
    integer n;
    real    angle;
    real    sine_sum;
    real    cosine_sum;
    real    gain_db;
    begin
      reset = 1'b1;
      @(negedge clk);
      reset      = 1'b0;
      sine_sum   = 0.0;
      cosine_sum = 0.0;
      for (n = 0; n < 4096; n = n + 1) begin
        angle = 6.28318530718 * frequency * n / 111607.142857;
        drive_sample($rtoi(12000.0 * $sin(angle)), 15'sd0);
        if (right_out !== 16'sd0) $fatal(1, "Tone leaked into the right channel");
        if (n >= 128) begin
          sine_sum   = sine_sum + $itor(left_out) * $sin(angle);
          cosine_sum = cosine_sum + $itor(left_out) * $cos(angle);
        end
      end
      gain_db = 20.0 * $log10($sqrt(sine_sum * sine_sum + cosine_sum * cosine_sum) / (24000.0 * (4096 - 128) / 2.0));
      if (gain_db < min_db || gain_db > max_db) $fatal(1, "%0.0f Hz gain was %0.3f dB", frequency, gain_db);
      $display("%0.0f Hz: %0.3f dB", frequency, gain_db);
    end
  endtask

  integer n;
  reg     left_clipped;
  reg     right_clipped;
  initial begin
    @(negedge clk);
    reset = 1'b0;
    drive_sample(-15'sd16384, 15'sd16383);
    if (left_out !== 16'sh8000 || right_out !== 16'sd32766) $fatal(1, "Bypass changed a mixer sample");

    enable = 1'b1;
    drive_sample(-15'sd16384, 15'sd16383);
    if (left_out !== 16'sh8000 || right_out !== 16'sd32766) $fatal(1, "Enabling the filter changed a steady input");
    left_clipped  = 1'b0;
    right_clipped = 1'b0;
    for (n = 0; n < 256; n = n + 1) begin
      drive_sample(15'sd16383, -15'sd16384);
      if (left_out === 16'sh7fff) left_clipped = 1'b1;
      if (right_out === 16'sh8000) right_clipped = 1'b1;
      if (n > 8 && (left_out < 0 || right_out > 0)) $fatal(1, "Full-scale step wrapped");
    end
    if (!left_clipped || !right_clipped || left_out !== 16'sd32766 || right_out !== 16'sh8000)
      $fatal(1, "Full-scale step failed to clip or settle");

    // Disable after the left MAC finishes and before the right MAC finishes.
    left_in  = -15'sd1234;
    right_in = 15'sd5678;
    repeat (4) @(negedge clk);
    if (left_out !== 16'sd32766 || right_out !== 16'sh8000)
      $fatal(1, "Stereo outputs updated before both channels were ready");
    enable = 1'b0;
    #1;
    if (left_out !== -16'sd2468 || right_out !== 16'sd11356)
      $fatal(1, "Disabling the filter did not immediately bypass it");
    @(negedge clk);
    enable = 1'b1;
    drive_sample(-15'sd1234, 15'sd5678);
    if (left_out !== -16'sd2468 || right_out !== 16'sd11356) $fatal(1, "Re-enable reused incomplete filter history");

    reset = 1'b1;
    @(negedge clk);
    if (left_out !== 16'sd0 || right_out !== 16'sd0) $fatal(1, "Reset did not clear the filtered output");
    check_tone(1000.0, -0.15, 0.05);
    check_tone(3275.0, -3.10, -2.90);
    check_tone(10000.0, -20.5, -19.3);
    $display("Paula audio filter passed");
    $finish;
  end
endmodule

// @formatter: verible
