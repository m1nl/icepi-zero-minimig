// Amiga 1200 switchable stereo LED low-pass filter.
module paula_audio_filter (
    input  wire               clk,       // Paula's 28.57 MHz clock
    input  wire               reset,     // synchronous, active high
    input  wire               enable,
    input  wire signed [14:0] left_in,
    input  wire signed [14:0] right_in,
    output wire signed [15:0] left_out,
    output wire signed [15:0] right_out
);

  // Two-pole Butterworth, 3275 Hz at clk / 256 (about 111.6 kHz).
  // Q16 coefficients. The numerator is B0 * (x0 + 2*x1 + x2).
  // B0_X4 scales the mixer samples to the two fractional bits in y.
  // B0_X4 + FEEDBACK_1 + FEEDBACK_2 = 65536 for unity DC gain.
  localparam signed [17:0] B0_X4 = 18'sd1968;
  localparam signed [17:0] FEEDBACK_1 = 18'sd114062;
  localparam signed [17:0] FEEDBACK_2 = -18'sd50494;

  wire signed [14:0] pcm_in[0:1];
  assign pcm_in[0] = left_in;
  assign pcm_in[1] = right_in;

  reg         [ 7:0] phase;

  reg signed  [14:0] x0                                           [0:1];
  reg signed  [14:0] x1                                           [0:1];
  reg signed  [14:0] x2                                           [0:1];
  // Two fractional bits and one guard bit for filter overshoot.
  reg signed  [17:0] y1                                           [0:1];
  reg signed  [17:0] y2                                           [0:1];
  reg         [15:0] remainder                                    [0:1];

  reg signed  [17:0] left_filtered;
  reg signed  [37:0] accumulator;

  wire               channel = phase[2];
  wire        [ 1:0] step = phase[1:0];
  wire signed [16:0] x0_ext = {{2{x0[channel][14]}}, x0[channel]};
  wire signed [16:0] x1_ext = {{2{x1[channel][14]}}, x1[channel]};
  wire signed [16:0] x2_ext = {{2{x2[channel][14]}}, x2[channel]};
  wire signed [16:0] numerator = x0_ext + (x1_ext <<< 1) + x2_ext;

  reg signed  [17:0] operand;
  reg signed  [17:0] coefficient;
  always @* begin
    case (step)
      2'd1: begin
        operand     = {numerator[16], numerator};
        coefficient = B0_X4;
      end
      2'd2: begin
        operand     = y1[channel];
        coefficient = FEEDBACK_1;
      end
      2'd3: begin
        operand     = y2[channel];
        coefficient = FEEDBACK_2;
      end
      default: begin
        operand     = 18'sd0;
        coefficient = 18'sd0;
      end
    endcase
  end

  wire signed [35:0] product = operand * coefficient;
  // Carry each channel's discarded fraction forward to avoid DC error
  // from repeatedly truncating the feedback.
  wire signed [37:0] base = step == 2'd1 ? $signed({22'd0, remainder[channel]}) : accumulator;
  wire signed [37:0] sum = base + $signed({{2{product[35]}}, product});

  integer            i;
  always @(posedge clk) begin
    if (reset || !enable) begin
      phase         <= 8'd0;
      // Seed the filter at the current bypass level for re-enabling.
      left_filtered <= reset ? 18'sd0 : {left_in[14], left_in, 2'b00};
      for (i = 0; i < 2; i = i + 1) begin
        x1[i]        <= reset ? 15'sd0 : pcm_in[i];
        x2[i]        <= reset ? 15'sd0 : pcm_in[i];
        y1[i]        <= reset ? 18'sd0 : {pcm_in[i][14], pcm_in[i], 2'b00};
        y2[i]        <= reset ? 18'sd0 : {pcm_in[i][14], pcm_in[i], 2'b00};
        remainder[i] <= 16'd0;
      end
    end else begin
      phase <= phase + 1'b1;
      // Capture both channels together, then use three MAC cycles per channel.
      if (phase == 8'd0) begin
        x0[0] <= left_in;
        x0[1] <= right_in;
      end
      if (phase[7:3] == 5'd0) begin
        case (step)
          2'd1, 2'd2: accumulator <= sum;
          2'd3: begin
            x1[channel]        <= x0[channel];
            x2[channel]        <= x1[channel];
            y1[channel]        <= sum[33:16];
            y2[channel]        <= y1[channel];
            remainder[channel] <= sum[15:0];
            // Publish the left result on the same edge as the right.
            if (channel) left_filtered <= y1[0];
          end
          default: ;
        endcase
      end
    end
  end

  function signed [15:0] to_pcm;
    input signed [17:0] value;
    begin
      if (value >= 18'sd65535) to_pcm = 16'sh7fff;
      else if (value < -18'sd65536) to_pcm = 16'sh8000;
      else to_pcm = value[16:1] + {15'd0, value[0]};
    end
  endfunction

  assign left_out  = enable ? to_pcm(left_filtered) : {left_in, 1'b0};
  assign right_out = enable ? to_pcm(y1[1]) : {right_in, 1'b0};

endmodule

// @formatter: verible
