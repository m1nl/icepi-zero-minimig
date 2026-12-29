// SPDX-License-Identifier: GPL-3.0-or-later
// Stereo integration adapted from icepi-zero-c64 sid_weighted_pcm.
// All logic runs on Paula's clock. window_end is the synchronized HDMI
// acknowledgement, normally every 595 or 596 clocks. HDMI takes the previous
// result on that edge. The next one is ready after 54 clocks.
module paula_audio_filter #(
    parameter LED_FILTER = 1'b1
) (
    input  wire        clk,
    input  wire        reset,
    input  wire        window_end,
    input  wire        enable,
    input  wire [15:0] left_in,
    input  wire [15:0] right_in,
    output wire [15:0] left_out,
    output wire [15:0] right_out
);
  // A stopped pixel clock or reset invalidates the partial interval.
  reg  [10:0] ticks = 11'd1024;
  reg  [ 9:0] divisor = 0;
  wire        valid = !ticks[10] && ticks > 54;
  always @(posedge clk) begin
    if (reset) begin
      ticks   <= 11'd1024;
      divisor <= 0;
    end else if (window_end) begin
      ticks   <= 1;
      divisor <= valid ? ticks[9:0] : 0;
    end else if (!ticks[10]) ticks <= ticks + 1'b1;
  end

  // Offset binary allows unsigned accumulation and division. The sample
  // on the boundary belongs to the new window, even on restart.
  wire [31:0] pair = {right_in, left_in} ^ 32'h80008000;
  wire [51:0] totals;
  genvar ch;
  for (ch = 0; ch < 2; ch = ch + 1) begin : gen_sum
    reg  [15:0] delayed;
    reg  [25:0] sum;
    wire [25:0] total = sum + {10'd0, delayed};
    always @(posedge clk) begin
      delayed <= pair[ch*16+:16];
      sum     <= window_end || ticks[10] ? 0 : total;
    end
    assign totals[ch*26+:26] = total;
  end

  // One restoring divider, right then left. Each quotient replaces its
  // dividend in the shift register. Zero divisor marks a discarded window.
  reg  [51:0] data;
  reg  [ 9:0] remainder;
  wire [10:0] trial = {remainder, data[51]};
  wire [11:0] diff = {1'b0, trial} - {2'b0, divisor};
  always @(posedge clk) begin
    if (window_end) data <= totals;
    else if (ticks <= 52) data <= {data[50:0], !diff[11]};
    if (window_end || ticks == 26) remainder <= 0;
    else remainder <= diff[11] ? trial[9:0] : diff[9:0];
  end
  wire [31:0] mean = {data[41:26], data[15:0]} ^ 32'h80008000;
  wire [31:0] pcm;
  if (LED_FILTER) begin : gen_led
    // Two poles at 48 kHz. Update left at tick 53, then right at 54.
    // v' = (9*v + 2*(x-y))/16, y' = y + v'.
    // Four fractional bits and one guard bit keep the feedback unclipped.
    reg signed [20:0] y, y_next_channel, v, v_next_channel;
    reg                led;
    wire signed [15:0] x = ticks[0] ? mean[15:0] : mean[31:16];
    wire signed [20:0] target = {x[15], x, 4'd0};
    wire signed [24:0] velocity = {{4{v[20]}}, v};
    wire signed [24:0] error = {{4{target[20]}}, target} - {{4{y[20]}}, y};
    wire signed [24:0] numerator = (velocity <<< 3) + velocity + (error <<< 1) + 25'sd8;
    wire signed [20:0] step = numerator[24:4];
    always @(posedge clk) begin
      if (ticks == 52) led <= enable;
      if (ticks == 53 || ticks == 54) begin
        y              <= y_next_channel;
        v              <= v_next_channel;
        y_next_channel <= divisor == 0 ? 21'sd0 : led ? y + step : target;
        v_next_channel <= led && |divisor ? step : 21'sd0;
      end
    end

    function [15:0] clip;
      input signed [20:0] value;
      begin
        if (value[20] != value[19]) clip = value[20] ? 16'h8000 : 16'h7fff;
        else clip = value[19:4];
      end
    endfunction
    assign pcm = {clip(y_next_channel), clip(y)};
  end else begin : gen_dry
    assign pcm = mean;
  end
  assign {right_out, left_out} = valid && |divisor ? pcm : 32'd0;
endmodule

// @formatter: verible
