`timescale 1ns/1ps
// Compile with -DLATTICE and Lattice's ODDRX1F.v model.
module GSR_INST;
    wire GSRNET = 1'b1;
endmodule
module PUR_INST;
    wire PURNET = 1'b1;
endmodule
module serializer_lattice_tb;
    reg clk5 = 0, clk_pixel = 0, reset = 1;
    reg [9:0] pixel = 0;
    realtime pixel_edge;
    always @(posedge clk_pixel) begin
        pixel_edge = $realtime;
        pixel <= pixel + 10'd1;
    end
    wire [9:0] words [2:0];
    assign words[0] = pixel ^ 10'b1101010100;
    assign words[1] = pixel ^ 10'b0010101011;
    assign words[2] = pixel ^ 10'b1011001100;
    reg [9:0] loaded [2:0], expected [2:0];
    real tick;
    integer lane;
    wire [2:0] tmds;
    wire tmds_clock;
    serializer #(.VIDEO_RATE(28.5714)) dut (
        .clk_pixel(clk_pixel), .clk_pixel_x5(clk5), .reset(reset),
        .tmds_internal(words), .tmds(tmds), .tmds_clock(tmds_clock)
    );
    reg previous_clock = 0;
    reg [9:0] received [2:0];
    integer bit_index = -1, frames = 0, edges = 0, channel;
    integer ticks_since_load = 0;
    reg acquired = 0;
    always @(posedge clk5) begin
        if (dut.reset_x5) begin
            acquired = 0;
            ticks_since_load = 0;
        end else begin
            if (!acquired && dut.load_word !== dut.pixel_event)
                $fatal(1, "Initial word load moved from the acquisition event");
            if (dut.load_word) begin
                if (acquired && ticks_since_load != 4)
                    $fatal(1, "TMDS word loads must be five fast clocks apart");
                // Bound the capture phase against the transmitting pixel.
                if ($realtime - pixel_edge < 2*tick - 0.001 ||
                    $realtime - pixel_edge > 3*tick + 0.001)
                    $fatal(1, "Word loaded outside the 2-3 tick window");
                for (lane = 0; lane < 3; lane = lane + 1)
                    loaded[lane] = words[lane];
                acquired = 1;
                ticks_since_load = 0;
            end else if (acquired) begin
                ticks_since_load = ticks_since_load + 1;
                if (ticks_since_load > 4)
                    $fatal(1, "TMDS periodic word load missing");
            end
        end
    end
    always @(clk5) begin
        #0.01;
        if (reset) begin
            previous_clock = 0;
            bit_index = -1;
            edges = 0;
        end else begin
            edges = edges + 1;
            if (edges > 30) begin
                if (tmds_clock && !previous_clock) begin
                    bit_index = 0;
                    for (channel = 0; channel < 3; channel = channel + 1)
                        expected[channel] = loaded[channel];
                end
                if (bit_index >= 0) begin
                    for (channel = 0; channel < 3; channel = channel + 1)
                        received[channel][bit_index] = tmds[channel];
                    if (bit_index == 9) begin
                        for (channel = 0; channel < 3; channel = channel + 1)
                            if (received[channel] !== expected[channel])
                                $fatal(1, "TMDS channel %0d misaligned: got %b expected %b", channel, received[channel], expected[channel]);
                        frames = frames + 1;
                        bit_index = -1;
                    end else bit_index = bit_index + 1;
                end
            end
            previous_clock = tmds_clock;
        end
    end
    // Generate an exact 5:1 ratio in simulator ticks at both rates.
    task automatic check_mode(input real half_period, input real phase);
        integer start_frames;
        begin
            reset = 1;
            tick = 2*half_period;
            start_frames = frames;
            fork
                repeat (400) #(half_period) clk5 = ~clk5;
                begin
                    #(phase);
                    repeat (80) #(5*half_period) clk_pixel = ~clk_pixel;
                end
                begin
                    repeat (24) @(negedge clk5);
                    reset = 0;
                end
            join
            if (frames - start_frames < 28)
                $fatal(1, "Too few serialized words after restart");
        end
    endtask
    integer step;
    initial begin
        for (step = 0; step < 5; step = step + 1) begin
            check_mode(3.500, step*1.400);
            check_mode(1.515, step*0.606);
        end
        $display("PASS: native and RTG TMDS data/clock word alignment with Lattice DDR model");
        $finish;
    end
endmodule
