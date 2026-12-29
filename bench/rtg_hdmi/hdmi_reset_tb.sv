`timescale 1ns/1ps
module hdmi_reset_tb;
    parameter LEAD=2;
    parameter FW=1344,FH=806,SW=1024,SH=768;
    parameter HS_START=24,HS_SIZE=136,VS_START=3,VS_SIZE=6;
    parameter [1:0] POLARITY=2'b11;
    parameter [7:0] CEA_MODE=0;
    parameter MODE_720P=1'b0;
    localparam OSD_X = MODE_720P ? 768 : 640;
    localparam NEXT_FW = MODE_720P ? 1344 : 1650;
    localparam NEXT_FH = MODE_720P ? 806 : 750;
    localparam NEXT_SW = MODE_720P ? 1024 : 1280;
    localparam NEXT_SH = MODE_720P ? 768 : 720;
    reg clk = 0, reset = 1, rtg = 0;
    reg native_hs = 1, native_vs = 1;
    reg mode_request = MODE_720P;
    reg pal = 1, long_frame = 1, interlace = 0;
    reg [1:0] screen = 0;
    always #5 clk = ~clk;
    wire [10:0] x = dut.cx;
    wire [9:0] y = dut.cy;
    wire frame_start = x==0 && y==0 && !reset;
    wire vblank_start = x==0 && y==SH && !reset;
    wire frame_toggle,blank_toggle,scan_pixel,scan_frame,scan_line,osd_pixel,osd_frame;
    hdmi #(.DVI_OUTPUT(1),.AUDIO_BIT_WIDTH(16),.RTG_REQUEST_LEAD(LEAD)) dut (
        .clk_pixel(clk), .clk_pixel_x5(clk), .reset(reset), .rtg_en(rtg), .rtg_mode(mode_request),
        .pal_mode(pal), .long_frame(long_frame), .interlace(interlace),
        .screen_mode(screen), .offset_x(8'd0), .offset_y(7'd0),
        .hsync_in(native_hs), .vsync_in(native_vs), .rgb(24'd0),
        .audio_sample_word_0(16'd0), .audio_sample_word_1(16'd0),
        .audio_sample_en(), .tmds(), .tmds_clock(),
        .frame_start_toggle(frame_toggle), .vblank_start_toggle(blank_toggle),
        .rtg_pixel_request(scan_pixel),.rtg_frame_request(scan_frame),.rtg_line_prepare(scan_line),
        .osd_pixel_request(osd_pixel),.osd_frame_request(osd_frame)
    );
    integer cycles, blanks, expected_x, expected_y;
    integer expected_request_x, expected_request_y;
    initial begin
        repeat (3) @(negedge clk);
        if (x !== 0 || y !== 0 || dut.screen_width !== 720 || dut.screen_height !== 576)
            $fatal(1, "Native reset configuration incorrect");
        // Input-dependent reset values change only on a pixel clock edge.
        #1 rtg = 1;
        #1;
        if (dut.screen_width !== 720 || dut.screen_height !== 576)
            $fatal(1, "Timing registers changed asynchronously");
        @(negedge clk);
        if (x !== 0 || y !== 0 || dut.screen_width !== SW || dut.screen_height !== SH ||
            dut.last_line_y !== FH-1 || dut.video_id_code !== CEA_MODE)
            $fatal(1, "RTG reset configuration incorrect");
        reset = 0;
        blanks = 0;
        for (cycles = 1; cycles <= FW*FH; cycles = cycles + 1) begin
            @(negedge clk);
            // Native sync is unrelated to the selected RTG pixel clock.
            if (dut.hsync_in_d !== 1'b1 || dut.vsync_in_d !== 1'b1)
                $fatal(1, "Native sync history active in RTG mode");
            native_hs = cycles[0];
            native_vs = cycles[1];
            expected_x = cycles % FW;
            expected_y = (cycles / FW) % FH;
            if (x !== expected_x || y !== expected_y)
                $fatal(1, "RTG coordinates %0d,%0d expected %0d,%0d", x, y, expected_x, expected_y);
            if (cycles < FW*FH) begin
                if (dut.hsync !== (POLARITY[0] ^ (x>=SW+HS_START && x<SW+HS_START+HS_SIZE)))
                    $fatal(1,"RTG HSync width/polarity");
                // VSync edges align to HSync start, one line early.
                if (dut.vsync !== (POLARITY[1] ^
                    (expected_y*FW+expected_x >= (SH+VS_START-1)*FW+SW+HS_START &&
                     expected_y*FW+expected_x < (SH+VS_START+VS_SIZE-1)*FW+SW+HS_START)))
                    $fatal(1,"RTG VSync width/polarity");
            end
            // Toggles describe the coordinate before the edge; the first
            // frame edge toggles SOF, and the first blank edge toggles vblank.
            if (frame_toggle !== 1'b1 || blank_toggle !== (cycles>FW*SH))
                $fatal(1, "RTG toggle alignment at %0d,%0d", x, y);
            expected_request_x = (cycles + LEAD) % FW;
            expected_request_y = ((cycles + LEAD) / FW) % FH;
            if (scan_pixel !== (expected_request_x<SW && expected_request_y<SH) ||
                // Frame setup precedes the first pixel request by one cycle.
                scan_frame !== (expected_request_x==FW-1 && expected_request_y==FH-1) ||
                scan_line !== (expected_request_x==SW))
                $fatal(1,"RTG event alignment at %0d,%0d",x,y);
            if (osd_pixel !== (expected_request_x>=OSD_X && expected_request_x<OSD_X+256 &&
                               expected_request_y>=512 && expected_request_y<640) ||
                osd_frame !== (expected_request_x==OSD_X && expected_request_y==512))
                $fatal(1,"OSD event alignment at %0d,%0d",x,y);
            if (vblank_start) blanks = blanks + 1;
            // Request the other raster in the active picture. All timing
            // and scan requests above must still match this entire frame.
            if (cycles == 2*FW+16)
                mode_request = ~MODE_720P;
            // Native mode changes must not disturb RTG timing.
            pal = ~pal; long_frame = ~long_frame; interlace = ~interlace; screen = screen + 1'b1;
        end
        if (!frame_start || blanks != 1) $fatal(1, "RTG frame/vblank events incorrect");
        if (dut.screen_width !== NEXT_SW || dut.screen_height !== NEXT_SH || dut.last_line_y !== NEXT_FH-1)
            $fatal(1, "New raster did not take effect at frame wrap");
        repeat (NEXT_FW) @(negedge clk);
        if (x !== 0 || y !== 1)
            $fatal(1, "New raster horizontal total incorrect");
        native_hs = 1; native_vs = 1;
        reset = 1; rtg = 0; pal = 1; long_frame = 1; interlace = 0; screen = 0;
        repeat (3) @(negedge clk);
        if (x !== 0 || y !== 0 || dut.screen_width !== 720 || dut.screen_height !== 576 ||
            dut.last_line_y !== 625 || dut.video_id_code !== 17)
            $fatal(1, "Return to native reset configuration failed");
        reset = 0;
        repeat (5) @(negedge clk);
        if (dut.screen_width !== 720 || dut.screen_height !== 576)
            $fatal(1, "Native timing lost after reset release");
        // Reacquire both edges after switching back. VS is sampled on HS fall.
        native_vs = 0;
        @(negedge clk);
        if (dut.vsync_in_d !== 1'b1 || dut.sync_done !== 1'b1)
            $fatal(1, "Native VS sampled before HS fell");
        native_hs = 0;
        @(negedge clk);
        if (dut.hsync_in_d !== 1'b0 || dut.vsync_in_d !== 1'b0 || dut.sync_done !== 1'b0)
            $fatal(1, "Native falling sync edge missed after RTG");
        @(negedge clk);
        if (dut.sync_done !== 1'b1 || x !== 0 || y !== 0)
            $fatal(1, "Native sync did not restart the frame");
        $display("PASS: synchronous reset, complete %0dx%0d RTG frame, live raster change and native fallback", SW, SH);
        $finish;
    end
endmodule
