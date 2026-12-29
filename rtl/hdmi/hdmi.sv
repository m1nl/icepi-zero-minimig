// Implementation of HDMI Spec v1.4a
// By Sameer Puri https://github.com/sameer

// The original hdmi.sv generated its own timing completely independent.
// This version synchronizes to an external sync signal which is expected to
// have exactly half the horizontal refresh rate.

// RTG mode generates free-running timing from the selected RTG profile.

module hdmi
#(
    // The IT content bit indicates that image samples are generated in an ad-hoc
    // manner (e.g. directly from values in a framebuffer, as by a PC video
    // card) and therefore aren't suitable for filtering or analog
    // reconstruction.  This is probably what you want if you treat pixels
    // as "squares".  If you generate a properly bandlimited signal or obtain
    // one from elsewhere (e.g. a camera), this can be turned off.
    //
    // This flag also tends to cause receivers to treat RGB values as full
    // range (0-255).
    parameter bit IT_CONTENT = 1'b1,

    // A true HDMI signal sends auxiliary data (i.e. audio, preambles) which prevents it from being parsed by DVI signal sinks.
    // HDMI signal sinks are fortunately backwards-compatible with DVI signals.
    // Enable this flag if the output should be a DVI signal. You might want to do this to reduce resource usage or if you're only outputting video.
    parameter bit DVI_OUTPUT = 1'b0,

    // Pixel periods by which RTG/OSD requests lead HDMI coordinates (0..3).
    // Use 3 for a rising-edge RGB output register, 2 for a falling-edge one.
    parameter int RTG_REQUEST_LEAD = 3,

    // **All parameters below matter ONLY IF you plan on sending auxiliary data (DVI_OUTPUT == 1'b0)**

    parameter int VIDEO_RATE = 28571400,
    parameter int RTG_VIDEO_RATE = 66000000,

    // As specified in Section 7.3, the minimal audio requirements are met: 16-bit or more L-PCM audio at 32 kHz, 44.1 kHz, or 48 kHz.
    // See Table 7-4 or README.md for an enumeration of sampling frequencies supported by HDMI.
    // Note that sinks may not support rates above 48 kHz.
    parameter int AUDIO_RATE = 48000,

    // Defaults to 16-bit audio, the minmimum supported by HDMI sinks. Can be anywhere from 16-bit to 24-bit.
    parameter int AUDIO_BIT_WIDTH = 24,

    // Some HDMI sinks will show the source product description below to users (i.e. in a list of inputs instead of HDMI 1, HDMI 2, etc.).
    // If you care about this, change it below.
    parameter bit [8*8-1:0] VENDOR_NAME = {"Unknown", 8'd0}, // Must be 8 bytes null-padded 7-bit ASCII
    parameter bit [8*16-1:0] PRODUCT_DESCRIPTION = {"FPGA", 96'd0}, // Must be 16 bytes null-padded 7-bit ASCII
    parameter bit [7:0] SOURCE_DEVICE_INFORMATION = 8'h00, // See README.md or CTA-861-G for the list of valid codes

    // RTG mode parameters
    parameter bit [10:0] RTG_FRAME_WIDTH = 1344,
    parameter bit [ 9:0] RTG_FRAME_HEIGHT = 806,
    parameter bit [10:0] RTG_SCREEN_WIDTH = 1024,
    parameter bit [ 9:0] RTG_SCREEN_HEIGHT = 768,
    parameter bit [10:0] RTG_HSYNC_PULSE_START = 24,
    parameter bit [10:0] RTG_HSYNC_PULSE_SIZE = 136,
    parameter bit [ 9:0] RTG_VSYNC_PULSE_START = 3,
    parameter bit [ 9:0] RTG_VSYNC_PULSE_SIZE = 6,
    parameter bit [ 1:0] RTG_POLARITY_INVERT = 2'b11,
    parameter bit [ 7:0] RTG_CEA_MODE = 8'd0,

    parameter bit [10:0] RTG_720P_FRAME_WIDTH = 1650,
    parameter bit [ 9:0] RTG_720P_FRAME_HEIGHT = 750,
    parameter bit [10:0] RTG_720P_SCREEN_WIDTH = 1280,
    parameter bit [ 9:0] RTG_720P_SCREEN_HEIGHT = 720,
    parameter bit [10:0] RTG_720P_HSYNC_PULSE_START = 110,
    parameter bit [10:0] RTG_720P_HSYNC_PULSE_SIZE = 40,
    parameter bit [ 9:0] RTG_720P_VSYNC_PULSE_START = 5,
    parameter bit [ 9:0] RTG_720P_VSYNC_PULSE_SIZE = 5,
    parameter bit [ 1:0] RTG_720P_POLARITY_INVERT = 2'b00,
    parameter bit [ 7:0] RTG_720P_CEA_MODE = 8'd0
)
(
    input wire clk_pixel_x5,
    input wire clk_pixel,
    // synchronous reset back to 0,0
    input wire reset,

    output reg frame_start_toggle,
    output reg vblank_start_toggle,

    // Registered requests, consumed synchronously by the RTG PLL domain.
    output reg rtg_pixel_request,
    output reg rtg_frame_request,
    output reg rtg_line_prepare,
    output reg osd_pixel_request,
    output reg osd_frame_request,

    input wire       rtg_en,      // 1 for free-running RTG timing
    input wire       rtg_mode,    // clk_sys request, 1 for 720p framing
    input wire       pal_mode,    // 1 for pal timing
    input wire       long_frame,  // 1 if short frame has been detected
    input wire       interlace,   // 1 if interlace has been detected
    input wire [1:0] screen_mode, // 1 for overscan, 2 for wide, other default

    input wire [7:0] offset_x,
    input wire [6:0] offset_y,

    input wire vsync_in,
    input wire hsync_in,

    input wire [23:0] rgb,

    input  wire [AUDIO_BIT_WIDTH-1:0] audio_sample_word_0,
    input  wire [AUDIO_BIT_WIDTH-1:0] audio_sample_word_1,
    output wire                       audio_sample_en,

    // These outputs go to your HDMI port
    output wire [2:0] tmds,
    output wire tmds_clock
);

localparam int NUM_CHANNELS = 3;

localparam [10:0] NATIVE_FRAME_WIDTH = 11'd908;

logic hsync;
logic vsync;

(* ASYNC_REG = "TRUE" *) logic [1:0] rtg_mode_sync = 2'b00;
logic rtg_720p_active = 1'b0;
wire rtg_720p = rtg_en && rtg_720p_active;
wire [1:0] invert = rtg_720p ? RTG_720P_POLARITY_INVERT : rtg_en ? RTG_POLARITY_INVERT : 2'b11;

localparam [7:0] CEA_PAL    = 8'd17; // 720x576p @ 50Hz
localparam [7:0] CEA_PAL_I  = 8'd21; // 720(1440)x576i @ 50Hz
localparam [7:0] CEA_NTSC   = 8'd02; // 720x480p @ 59.94/60Hz
localparam [7:0] CEA_NTSC_I = 8'd06; // 720(1440)x480i @ 59.94/60Hz

// Build all horizontal boundaries from constants before selecting a profile.
typedef struct packed {
    logic [10:0] width;
    logic [10:0] last_active;
    logic [10:0] hsync_start;
    logic [10:0] hsync_end;
    logic [10:0] island_preamble;
    logic [10:0] island_guard;
    logic [10:0] island_start;
    logic [10:0] island_end;
    logic [10:0] island_guard_end;
    logic        has_packets;
} horizontal_timing_t;

function automatic logic [$bits(horizontal_timing_t)-1:0] horizontal_timing(
    input logic [10:0] total_width,
    input logic [10:0] active_width,
    input logic [10:0] sync_offset,
    input logic [10:0] sync_width
);
    int packets;
    logic [10:0] island_end;
    horizontal_timing_t timing;
    begin
        // HDMI control, preambles and guard bands consume 30 blank pixels.
        packets = (int'(total_width) - int'(active_width) - 30) / 32;
        if (packets > 18)
            packets = 18;
        timing.width = active_width;
        timing.last_active = active_width - 11'd1;
        timing.hsync_start = active_width + sync_offset;
        timing.hsync_end = active_width + sync_offset + sync_width;
        timing.island_preamble = active_width + 11'd4;
        timing.island_guard = active_width + 11'd12;
        timing.island_start = active_width + 11'd14;
        island_end = active_width + 11'd14 + 11'(packets * 32);
        timing.island_end = island_end;
        timing.island_guard_end = island_end + 11'd2;
        timing.has_packets = packets > 0;
        horizontal_timing = timing;
    end
endfunction

horizontal_timing_t h_timing;
localparam [$bits(horizontal_timing_t)-1:0] NATIVE_DEFAULT = horizontal_timing(NATIVE_FRAME_WIDTH, 11'd720, 11'd24, 11'd72);
localparam [$bits(horizontal_timing_t)-1:0] NATIVE_OVERSCAN = horizontal_timing(NATIVE_FRAME_WIDTH, 11'd768, 11'd24, 11'd72);
localparam [$bits(horizontal_timing_t)-1:0] NATIVE_WIDE = horizontal_timing(NATIVE_FRAME_WIDTH, 11'd832, 11'd24, 11'd48);
localparam [$bits(horizontal_timing_t)-1:0] RTG_DEFAULT = horizontal_timing(RTG_FRAME_WIDTH, RTG_SCREEN_WIDTH, RTG_HSYNC_PULSE_START, RTG_HSYNC_PULSE_SIZE);
localparam [$bits(horizontal_timing_t)-1:0] RTG_720P = horizontal_timing(RTG_720P_FRAME_WIDTH, RTG_720P_SCREEN_WIDTH, RTG_720P_HSYNC_PULSE_START, RTG_720P_HSYNC_PULSE_SIZE);

wire [10:0] screen_width = h_timing.width;
logic [9:0] last_line_y;
logic [9:0] screen_height;
wire [9:0] rtg_last_line_y = rtg_mode_sync[1] ? RTG_720P_FRAME_HEIGHT - 10'd1 : RTG_FRAME_HEIGHT - 10'd1;
wire [9:0] rtg_screen_height = rtg_mode_sync[1] ? RTG_720P_SCREEN_HEIGHT : RTG_SCREEN_HEIGHT;
wire [7:0] rtg_cea_mode = rtg_mode_sync[1] ? RTG_720P_CEA_MODE : RTG_CEA_MODE;
logic [7:0] video_id_code;

logic [10:0] cx;
logic  [9:0] cy;

wire [10:0] last_pixel_x = rtg_720p ? RTG_720P_FRAME_WIDTH - 11'd1 :
    rtg_en ? RTG_FRAME_WIDTH - 11'd1 : NATIVE_FRAME_WIDTH - 11'd1;
wire last_pixel = cx == last_pixel_x;
wire last_line = cy == last_line_y;
wire last_frame_pixel = last_pixel && last_line;

// Keep even the final blanking pixels on the old raster. The registered
// timing boundaries and mode bit all take effect at the same frame wrap.
always_ff @(posedge clk_pixel) begin
    rtg_mode_sync <= {rtg_mode_sync[0], rtg_mode};
    if (reset || last_frame_pixel)
        rtg_720p_active <= rtg_mode_sync[1];
end

// Registration adds one pixel to the lookahead. Move the request boundaries
// earlier by that amount so the raster needs only one incrementer per axis.
localparam [10:0] REGISTERED_LEAD = 11'(RTG_REQUEST_LEAD + 1);
wire [10:0] scan_wrap_x = rtg_720p ? RTG_720P_FRAME_WIDTH - REGISTERED_LEAD : RTG_FRAME_WIDTH - REGISTERED_LEAD;
wire [10:0] scan_blank_x = rtg_720p ? RTG_720P_SCREEN_WIDTH - REGISTERED_LEAD : RTG_SCREEN_WIDTH - REGISTERED_LEAD;
wire [10:0] scan_frame_x = rtg_720p ? RTG_720P_FRAME_WIDTH - REGISTERED_LEAD - 11'd1 :
    RTG_FRAME_WIDTH - REGISTERED_LEAD - 11'd1;

`ifndef SYNTHESIS
initial begin
    if (RTG_REQUEST_LEAD < 0 || RTG_REQUEST_LEAD > 3)
        $fatal(1, "RTG_REQUEST_LEAD must be in 0..3");
end
`endif

wire [9:0] last_active_y = rtg_720p ? RTG_720P_SCREEN_HEIGHT - 10'd1 :
    rtg_en ? RTG_SCREEN_HEIGHT - 10'd1 : screen_height == 10'd576 ? 10'd575 : 10'd479;
wire scan_next_line = cx >= scan_wrap_x;
wire scan_active_line = scan_next_line ? (last_line || cy < last_active_y) : cy < screen_height;

// The 256x128 OSD starts at X=640 by default or X=768 in 720p, Y=512.
// Only custom rasters that wrap inside the window need a wrap check.
wire [10:0] osd_x = cx + REGISTERED_LEAD;
wire osd_same_line = (RTG_FRAME_WIDTH >= 11'd896 && RTG_720P_FRAME_WIDTH >= 11'd1024) || !scan_next_line;
wire osd_window = osd_same_line && cy[9:7] == 3'd4 &&
                  (rtg_720p ? osd_x[10:8] == 3'd3 :
                   (osd_x[10:7] == 4'd5 || osd_x[10:7] == 4'd6));

always @(posedge clk_pixel) begin
    if (reset || !rtg_en) begin
        rtg_pixel_request <= 0;
        rtg_frame_request <= 0;
        rtg_line_prepare  <= 0;

        osd_pixel_request <= 0;
        osd_frame_request <= 0;

    end else begin
        rtg_pixel_request <= (cx < scan_blank_x || scan_next_line) && scan_active_line;
        // Arm RTG one cycle before its first pixel request, during blanking.
        rtg_frame_request <= cx == scan_frame_x && last_line;
        // First horizontal-blank request: prepare the NEXT row while idle.
        rtg_line_prepare <= cx == scan_blank_x;

        osd_pixel_request <= osd_window;
        osd_frame_request <= osd_window && osd_x[7:0] == {~rtg_720p, 7'd0} && cy[6:0] == 0;
    end
end

always @(posedge clk_pixel, posedge reset) begin
    if (reset) begin
        frame_start_toggle <= 1'b0;
        vblank_start_toggle <= 1'b0;

    end else begin
        if (cx == 0 && cy == 0)
            frame_start_toggle <= ~frame_start_toggle;
        if (cx == 0 && cy == screen_height)
            vblank_start_toggle <= ~vblank_start_toggle;
    end
end

logic vsync_in_d;
logic hsync_in_d;

logic [7:0] offset_x_r;
logic [6:0] offset_y_r;

logic sync_done;

wire [2:0] video_mode = {pal_mode, long_frame || interlace, interlace};
logic [2:0] video_mode_d;

logic [1:0] screen_mode_d;

logic video_mode_changed;

wire [9:0] vsync_start_line = rtg_720p ? RTG_720P_SCREEN_HEIGHT + RTG_720P_VSYNC_PULSE_START - 10'd1 :
    rtg_en ? RTG_SCREEN_HEIGHT + RTG_VSYNC_PULSE_START - 10'd1 :
    screen_height == 10'd576 ? 10'd580 : 10'd484;
wire [9:0] vsync_end_line = rtg_720p ? RTG_720P_SCREEN_HEIGHT + RTG_720P_VSYNC_PULSE_START + RTG_720P_VSYNC_PULSE_SIZE - 10'd1 :
    rtg_en ? RTG_SCREEN_HEIGHT + RTG_VSYNC_PULSE_START + RTG_VSYNC_PULSE_SIZE - 10'd1 :
    screen_height == 10'd576 ? 10'd585 : 10'd489;
wire hsync_started = cx >= h_timing.hsync_start;

assign hsync = invert[0] ^ (hsync_started && cx < h_timing.hsync_end);
// VSync edges use the HSync start position on the preceding line.
assign vsync = invert[1] ^ (cy == vsync_start_line ? hsync_started :
    cy == vsync_end_line ? !hsync_started : cy > vsync_start_line && cy < vsync_end_line);

// The clock controller holds reset through native/RTG clock switching.
always_ff @(posedge clk_pixel) begin
    if (reset) begin
        h_timing <= rtg_en ? (rtg_mode_sync[1] ? RTG_720P : RTG_DEFAULT) : NATIVE_DEFAULT;
        screen_mode_d <= screen_mode;
    end else if (rtg_en) begin
        if (last_frame_pixel)
            h_timing <= rtg_mode_sync[1] ? RTG_720P : RTG_DEFAULT;
    end else if (offset_x_r == 0 && offset_y_r == 0 && !sync_done) begin
        case (screen_mode)
            2'b01: h_timing <= NATIVE_OVERSCAN;
            2'b10: h_timing <= NATIVE_WIDE;
            default: h_timing <= NATIVE_DEFAULT;
        endcase
        screen_mode_d <= screen_mode;
    end
end

always_ff @(posedge clk_pixel) begin
    // Native sync is active low and asynchronous to the RTG pixel clock.
    // The clock controller switches rtg_en under reset. Keep sampling in
    // native reset so release in an active pulse cannot invent a new edge.
    if (rtg_en) begin
        hsync_in_d <= 1'b1;
        vsync_in_d <= 1'b1;
    end else begin
        hsync_in_d <= hsync_in;
        if (!hsync_in && hsync_in_d)
            vsync_in_d <= vsync_in;
    end
end

// Wrap-around pixel position counters indicating the pixel to be generated by the user in THIS clock and sent out in the NEXT clock.
always_ff @(posedge clk_pixel) begin
    if (reset)
    begin
        cx <= 11'd0;
        cy <= 10'd0;

        sync_done <= 0;

        offset_x_r <= 0;
        offset_y_r <= 0;

        last_line_y <= rtg_en ? rtg_last_line_y : 10'd625;
        screen_height <= rtg_en ? rtg_screen_height : 10'd576;
        video_id_code <= rtg_en ? rtg_cea_mode : CEA_PAL;

        video_mode_d <= video_mode;
    end
    else
    begin
        cx <= last_pixel ? 11'd0 : cx + 1'b1;
        cy <= last_pixel ? last_line ? 10'd0 : cy + 1'b1 : cy;

        if (rtg_en)
        begin
            if (last_frame_pixel) begin
                last_line_y <= rtg_last_line_y;
                screen_height <= rtg_screen_height;
                video_id_code <= rtg_cea_mode;
            end
            offset_x_r <= 0;
            offset_y_r <= 0;
            sync_done <= 0;
        end
        else
        begin
            offset_x_r <= offset_x_r - 1;

            if (!hsync_in && hsync_in_d)
            begin
                offset_x_r <= offset_x;
                offset_y_r <= offset_y_r - 1;

                if (!vsync_in && vsync_in_d)
                begin
                    offset_y_r <= offset_y;
                    sync_done <= 0;
                end
            end

            if (offset_x_r == 0 && offset_y_r == 0 && !sync_done)
            begin
                cx <= 11'd0;
                cy <= 10'd0;

                sync_done <= 1;

                // timing here is based on video_analyzer.v from MiSTle project
                casez ({pal_mode, long_frame, interlace})
                    3'b110: begin
                        last_line_y <= 10'd625;
                        screen_height <= 10'd576;
                        video_id_code <= CEA_PAL;
                    end
                    3'b100: begin
                        last_line_y <= 10'd623;
                        screen_height <= 10'd576;
                        video_id_code <= CEA_PAL;
                    end
                    3'b1z1: begin
                        last_line_y <= 10'd624;
                        screen_height <= 10'd576;
                        video_id_code <= CEA_PAL_I;
                    end
                    3'b010: begin
                        last_line_y <= 10'd525;
                        screen_height <= 10'd480;
                        video_id_code <= CEA_NTSC;
                    end
                    3'b000: begin
                        last_line_y <= 10'd523;
                        screen_height <= 10'd480;
                        video_id_code <= CEA_NTSC;
                    end
                    3'b0z1: begin
                        last_line_y <= 10'd524;
                        screen_height <= 10'd480;
                        video_id_code <= CEA_NTSC_I;
                    end
                endcase

                video_mode_d <= {pal_mode, long_frame || interlace, interlace};
            end
        end
    end
end

always_ff @(posedge clk_pixel, posedge reset) begin
    if (reset)
    begin
        video_mode_changed <= 0;
    end
    else if (!rtg_en && offset_x_r == 0 && offset_y_r == 0 && !sync_done)
    begin
        video_mode_changed <= (video_mode != video_mode_d) || (screen_mode != screen_mode_d);
    end
end

// See Section 5.2
logic video_data_period = 0;
always_ff @(posedge clk_pixel, posedge reset)
begin
    if (reset)
        video_data_period <= 0;
    else
        video_data_period <= cx < screen_width && cy < screen_height;
end

logic [2:0] mode = 3'd1;
logic [23:0] video_data = 24'd0;
logic [5:0] control_data = 6'd0;
logic [11:0] data_island_data = 12'd0;

generate
    if (!DVI_OUTPUT)
    begin: true_hdmi_output
        logic video_guard = 1;
        logic video_preamble = 0;

        wire [10:0] video_guard_start = rtg_720p ? RTG_720P_FRAME_WIDTH - 11'd2 :
            rtg_en ? RTG_FRAME_WIDTH - 11'd2 : NATIVE_FRAME_WIDTH - 11'd2;
        wire [10:0] video_preamble_start = rtg_720p ? RTG_720P_FRAME_WIDTH - 11'd10 :
            rtg_en ? RTG_FRAME_WIDTH - 11'd10 : NATIVE_FRAME_WIDTH - 11'd10;
        wire [10:0] frame_width = rtg_720p ? RTG_720P_FRAME_WIDTH : rtg_en ? RTG_FRAME_WIDTH : NATIVE_FRAME_WIDTH;

        always_ff @(posedge clk_pixel, posedge reset)
        begin
            if (reset)
            begin
                video_guard <= 1;
                video_preamble <= 0;
            end
            else
            begin
                video_guard <= cx >= video_guard_start && cx < frame_width && (last_line || cy < last_active_y /* no VG at end of last line */);
                video_preamble <= cx >= video_preamble_start && cx < video_guard_start && (last_line || cy < last_active_y /* no VP at end of last line */);
            end
        end

        // See Section 5.2.3.1. Both packet bounds share their lower
        // five bits because each packet occupies exactly 32 pixels.
        wire data_island_period_instantaneous = h_timing.has_packets &&
            cx >= h_timing.island_start && cx < h_timing.island_end;
        wire packet_enable = data_island_period_instantaneous && cx[4:0] == h_timing.island_start[4:0];

        logic data_island_guard = 0;
        logic data_island_preamble = 0;
        logic data_island_period = 0;
        always_ff @(posedge clk_pixel, posedge reset)
        begin
            if (reset)
            begin
                data_island_guard <= 0;
                data_island_preamble <= 0;
                data_island_period <= 0;
            end
            else
            begin
                data_island_guard <= h_timing.has_packets && (
                    (cx >= h_timing.island_guard && cx < h_timing.island_start) ||
                    (cx >= h_timing.island_end && cx < h_timing.island_guard_end)
                );
                data_island_preamble <= h_timing.has_packets &&
                    cx >= h_timing.island_preamble && cx < h_timing.island_guard;
                data_island_period <= data_island_period_instantaneous;
            end
        end

        // See Section 5.2.3.4
        logic [23:0] header;
        logic [55:0] sub_0, sub_1, sub_2, sub_3;
        logic video_field_end;
        assign video_field_end = cx == h_timing.last_active && cy == last_active_y;
        logic [4:0] packet_pixel_counter;

        packet_picker #(
            .IT_CONTENT(IT_CONTENT),
            .AUDIO_RATE(AUDIO_RATE),
            .AUDIO_BIT_WIDTH(AUDIO_BIT_WIDTH),
            .VENDOR_NAME(VENDOR_NAME),
            .PRODUCT_DESCRIPTION(PRODUCT_DESCRIPTION),
            .SOURCE_DEVICE_INFORMATION(SOURCE_DEVICE_INFORMATION)
        ) packet_picker_inst (
            .clk_pixel(clk_pixel),
            .audio_sample_en(audio_sample_en),
            .reset(reset),
            .video_id_code(video_id_code),
            .video_field_end(video_field_end),
            .packet_enable(packet_enable),
            .packet_pixel_counter(packet_pixel_counter),
            .audio_sample_word_0(audio_sample_word_0),
            .audio_sample_word_1(audio_sample_word_1),
            .header(header),
            .sub_0(sub_0),
            .sub_1(sub_1),
            .sub_2(sub_2),
            .sub_3(sub_3)
        );

        logic [8:0] packet_data;
        packet_assembler packet_assembler_inst (
            .clk_pixel(clk_pixel),
            .reset(reset),
            .data_island_period(data_island_period),
            .header(header),
            .sub_0(sub_0),
            .sub_1(sub_1),
            .sub_2(sub_2),
            .sub_3(sub_3),
            .packet_data(packet_data),
            .counter(packet_pixel_counter)
        );

        always_ff @(posedge clk_pixel, posedge reset, posedge video_mode_changed)
        begin
            if (reset || video_mode_changed)
            begin
                mode <= 3'd2;
                video_data <= 24'd0;
                control_data <= 6'd0;
                data_island_data <= 12'd0;
            end
            else
            begin
                mode <= data_island_guard ? 3'd4 : data_island_period ? 3'd3 : video_guard ? 3'd2 : video_data_period ? 3'd1 : 3'd0;
                video_data <= rgb;
                control_data <= {{1'b0, data_island_preamble}, {1'b0, video_preamble || data_island_preamble}, {vsync, hsync}}; // ctrl3, ctrl2, ctrl1, ctrl0, vsync, hsync
                data_island_data[11:4] <= packet_data[8:1];
                data_island_data[3] <= cx != 0;
                data_island_data[2] <= packet_data[0];
                data_island_data[1:0] <= {vsync, hsync};
            end
        end

        localparam integer AUDIO_CLOCK_COUNTER_WIDTH = $clog2((RTG_VIDEO_RATE > VIDEO_RATE ? RTG_VIDEO_RATE : VIDEO_RATE) + AUDIO_RATE + 1);

        wire [AUDIO_CLOCK_COUNTER_WIDTH-1:0] selected_video_rate = rtg_en ? RTG_VIDEO_RATE : VIDEO_RATE;

        // Precompute wrap corrections modulo the counter width. Select the
        // increment before the adder to avoid a runtime video-rate subtraction.
        localparam [AUDIO_CLOCK_COUNTER_WIDTH-1:0] AUDIO_STEP = AUDIO_CLOCK_COUNTER_WIDTH'(AUDIO_RATE);
        localparam [AUDIO_CLOCK_COUNTER_WIDTH-1:0] NATIVE_AUDIO_WRAP_STEP = AUDIO_CLOCK_COUNTER_WIDTH'(AUDIO_RATE - VIDEO_RATE);
        localparam [AUDIO_CLOCK_COUNTER_WIDTH-1:0] RTG_AUDIO_WRAP_STEP = AUDIO_CLOCK_COUNTER_WIDTH'(AUDIO_RATE - RTG_VIDEO_RATE);

        wire [AUDIO_CLOCK_COUNTER_WIDTH-1:0] audio_clock_step = !audio_sample_en ? AUDIO_STEP :
            rtg_en ? RTG_AUDIO_WRAP_STEP : NATIVE_AUDIO_WRAP_STEP;

        reg [AUDIO_CLOCK_COUNTER_WIDTH-1:0] audio_clock_counter;

        assign audio_sample_en = audio_clock_counter >= selected_video_rate;

        always @(posedge clk_pixel, posedge reset) begin
            if (reset)
            begin
                audio_clock_counter <= 0;
            end
            else
            begin
                audio_clock_counter <= audio_clock_counter + audio_clock_step;
            end
        end
    end
    else // DVI_OUTPUT = 1
    begin
        always_ff @(posedge clk_pixel, posedge reset)
        begin
            if (reset)
            begin
                mode <= 3'd0;
                video_data <= 24'd0;
                control_data <= 6'd0;
            end
            else
            begin
                mode <= video_data_period ? 3'd1 : 3'd0;
                video_data <= rgb;
                control_data <= {4'b0000, {vsync, hsync}}; // ctrl3, ctrl2, ctrl1, ctrl0, vsync, hsync
            end
        end
    end
endgenerate

// All logic below relates to the production and output of the 10-bit TMDS code.
logic [9:0] tmds_internal [NUM_CHANNELS-1:0] /* verilator public_flat */ ;
genvar i;
generate
    // TMDS code production.
    for (i = 0; i < NUM_CHANNELS; i++)
    begin: tmds_gen
        tmds_channel #(
            .CN(i)
        ) tmds_channel (
            .clk_pixel(clk_pixel),
            .video_data(video_data[i*8+7:i*8]),
            .data_island_data(data_island_data[i*4+3:i*4]),
            .control_data(control_data[i*2+1:i*2]),
            .mode(mode),
            .tmds(tmds_internal[i])
        );
    end
endgenerate

serializer #(
    .NUM_CHANNELS(NUM_CHANNELS),
    .VIDEO_RATE(RTG_VIDEO_RATE / 1000000.0)
) serializer (
    .clk_pixel(clk_pixel),
    .clk_pixel_x5(clk_pixel_x5),
    .reset(reset),
    .tmds_internal(tmds_internal),
    .tmds(tmds),
    .tmds_clock(tmds_clock)
);

endmodule
// vim:ts=4 sw=4 tw=120 et
