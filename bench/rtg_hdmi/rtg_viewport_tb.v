`timescale 1ns/1ps
module rtg_viewport_tb;
    parameter W=1024,HT=1344;
    parameter LOW_PRIORITY_STALL=0;
    // Driver geometries are independent of the RTL's source-width formula.
    localparam TRIPLE_SOURCE_WIDTH = (W/48)*16;
    parameter SVGA=0;
    localparam H = SVGA ? (W==1280 ? 720 : 768) : 608;
    localparam VT = SVGA ? (W==1280 ? 750 : 806) : 624;
    localparam SOURCE_W = SVGA ? 800 : 320;
    localparam SOURCE_H = SVGA ? 600 : 192;
    reg sys=0,vid=0;
    always #4.375 sys=~sys;
    always #7.575757 vid=~vid;
    reg reset_n=0,ena=0,video_reset=1;
    reg [10:0] cx=0; reg [9:0] cy=0;
    wire [10:0] px = cx >= HT-3 ? cx-(HT-3) : cx+3;
    wire [9:0] py = cx >= HT-3 ? (cy==VT-1 ? 0 : cy+1) : cy;
    wire sof = cx==0 && cy==0 && !video_reset;
    wire vb = cx==0 && cy==H && !video_reset;
    always @(posedge vid) begin
        if (video_reset) begin cx<=0;cy<=0;end
        else if(cx==HT-1) begin cx<=0;cy<=cy==VT-1?0:cy+1;end
        else cx<=cx+1;
    end
    reg sof_toggle=0,vb_toggle=0;
    always @(posedge vid or posedge video_reset) begin
        if(video_reset) begin sof_toggle<=0;vb_toggle<=0;end
        else begin
            if(sof) sof_toggle<=~sof_toggle;
            if(vb) vb_toggle<=~vb_toggle;
        end
    end
    wire [10:0] px4 = cx >= HT-4 ? cx-(HT-4) : cx+4;
    wire [9:0] py4 = cx >= HT-4 ? (cy==VT-1 ? 0 : cy+1) : cy;
    reg scan_pixel=0,scan_frame=0,scan_line=0;
    always @(posedge vid) begin
        if(video_reset || !ena) begin scan_pixel<=0;scan_frame<=0;scan_line<=0;end
        else begin
            scan_pixel <= px4<W && py4<H;
            // Arm the frame one cycle before the first pixel request.
            scan_frame <= cx==HT-5 && cy==VT-1;
            scan_line <= px4==W;
        end
    end
    reg [10:0] reg_addr=0; reg reg_wr=0,reg_req=0; reg [15:0] reg_d=0;
    wire [25:0] addr; wire req,pri;
    reg [15:0] data=0; reg ack=0,fill=0,busy=0;
    wire [7:0] r,g,b; wire pixel,de;
    rtg_video #(.PREPARE_DELAY(32)) dut (
        .clk_sys(sys),.clk_rtg(vid),.resetn_sys(reset_n),.cpu_resetn(reset_n),.resetn_rtg(reset_n),.rtg_active(ena),.rtg_enable(),.video_reset(video_reset),
        .frame_start_toggle(sof_toggle),.vblank_start_toggle(vb_toggle),.pixel_request(scan_pixel),.frame_request(scan_frame),.line_prepare(scan_line),
        .reg_addr(reg_addr),.reg_wr(reg_wr),.reg_req(reg_req),.reg_d(reg_d),.reg_ack(),.reg_q(),
        .fetch_addr(addr),.fetch_req(req),.fetch_pri(pri),.fetch_d(data),.fetch_ack(ack),.fetch_busy(busy),.fetch_fill(fill),
        .red(r),.green(g),.blue(b)
    );
    reg output_valid;
    always @(posedge vid)
        output_valid <= dut.valid_2 && ena && !video_reset &&
                        !dut.reset_top_r && !dut.reset_bottom_r;
    assign de=output_valid && ena && !video_reset;
    function [15:0] memory;
        input [25:0] a;
        begin memory = ((a>>1)*16'h1237) ^ 16'h9b65; end
    endfunction
    function [23:0] colour;
        input [15:0] d; input integer mode;
        begin
            if(mode==1) colour={d[14:10],d[14:12],d[9:5],d[9:7],d[4:0],d[4:2]};
            else colour={d[15:11],d[15:13],d[10:5],d[10:9],d[4:0],d[4:2]};
        end
    endfunction
    function [23:0] palette;
        input [7:0] idx;
        begin palette={idx,idx^8'h55,~idx};end
    endfunction
    // Delayed eight-word responder. ACK advances address before data returns.
    integer phase=0, wordno=0, stalls=0, low_wait=0;
    // Include the ACK-to-data gap and the last fill, when phase returns to zero.
    always @(posedge sys) busy <= req || phase != 0 || fill;
    reg [25:0] burst_addr;
    reg starve=0;
    always @(negedge sys) begin
        ack=0; fill=0;
        if(phase==0) begin
            if(req && !starve) begin
                if(stalls%3!=0 && (pri || low_wait>=LOW_PRIORITY_STALL)) begin
                    burst_addr=addr;ack=1;phase=1;low_wait=0;
                end else low_wait=low_wait+1;
            end else low_wait=0;
            stalls=stalls+1;
        end else if(phase<3) phase=phase+1;
        else begin
            fill=1;data=memory(burst_addr+wordno*2);
            if(wordno==7) begin phase=0;wordno=0;end
            else wordno=wordno+1;
        end
    end
    task write_reg;
        input [10:0] a; input [15:0] d;
        begin @(negedge sys);reg_addr=a[10]?a:(a|11'h100);reg_d=d;reg_wr=1;reg_req=1;@(negedge sys);reg_wr=0;reg_req=0;end
    endtask
    integer mode=0, split=H;
    integer horizontal=1, vertical=1, row_bytes=W*2;
    integer source_x, source_y, border, source_w;
    integer viewport_top=16, viewport_bottom=32, pops=0;
    integer checks=0, expected_checks=0;
    reg checking=0;
    reg [25:0] expected_addr;
    reg [15:0] expected_word;
    reg [7:0] expected_idx;
    reg [23:0] expected_rgb;
    always @(negedge sys)
        if (SVGA && checking && req && addr >= 26'h10000 + SOURCE_H*row_bytes)
            $fatal(1,"fetch past final SVGA row at %h",addr);
    // RGB sampled before the edge must correspond to this HDMI coordinate.
    always @(posedge vid) if(checking && !video_reset) begin
        if(cx<W && cy<H) begin
            source_w=SOURCE_W;
            border=((W-source_w*horizontal)/32)*16;
            source_x=(cx-border)/horizontal;
            source_y=(cy<split ? cy-viewport_top : cy-split)/vertical;
            if(cx<border || cx>=border+source_w*horizontal || cy<viewport_top || cy>=viewport_bottom) begin
                if(de || {r,g,b}!==0) $fatal(1,"border not black %0d,%0d",cx,cy);
            end else begin
                expected_addr=(cy<split ? 26'h10000 : 26'h20000)+
                    source_y*row_bytes+(source_x/(mode==2?2:1))*2;
                expected_word=memory(expected_addr);
                expected_idx=source_x[0]?expected_word[7:0]:expected_word[15:8];
                expected_rgb=mode==2?palette(expected_idx):colour(expected_word,mode);
                if(!de || {r,g,b}!==expected_rgb)
                    $fatal(1,"pixel %0d,%0d mode %0d scale %0dx%0d split %0d: got %h expected %h addr %h state %d used %d/%d fault %b",cx,cy,mode,horizontal,vertical,split,{r,g,b},expected_rgb,expected_addr,dut.state,dut.used_top,dut.used_bottom,dut.frame_fault);
            end
            checks=checks+1;
        end else if(de) $fatal(1,"FIFO consumption/output during blank at %0d,%0d",cx,cy);
    end
    task check_frame;
        input integer m; input integer sp; input integer hx; input integer vy; input integer padding;
        begin
            checking=0; mode=m;split=sp;
            horizontal=hx;vertical=vy;
            source_w=SOURCE_W;
            viewport_bottom=viewport_top+SOURCE_H*vy;
            row_bytes=source_w*(m==2?1:2)+padding;
            write_reg(11'h114,(hx-1)|((vy-1)<<2));
            write_reg(11'h116,row_bytes/16);
            write_reg(4,m==2?16'h8000:0);write_reg(6,m==1?0:1);
            border=((W-source_w*horizontal)/32)*16;
            write_reg(24,border/16);write_reg(26,(border+source_w*hx)/16);
            write_reg(28,viewport_top);
            write_reg(30,viewport_bottom);
            write_reg(32,source_w*(m==2?1:2)/16);
            write_reg(18,sp==H?11'h7ff:sp);
            // Let changed settings be prepared at the next blank; then wait for its origin.
            wait(vb);@(negedge vid);wait(sof);@(negedge vid);
            // Above wait can land on a frame before the context change; verify snapshot.
            if(dut.config_sys_split!=(sp==H?viewport_bottom:sp) || dut.config_sys_indexed!=(m==2)) $fatal(1,"configuration not latched");
            wait(vb);@(negedge vid);wait(sof);
            checking=1;checks=0;pops=0;
            @(negedge vid);wait(vb);@(negedge vid);checking=0;
            if(pops!=SOURCE_W*(viewport_bottom-viewport_top)/(m==2?2:1))
                $fatal(1,"FIFO consumption outside viewport or wrong repeat: %0d",pops);
            if(checks!=W*H) $fatal(1,"wrong frame length: %0d",checks);
        end
    endtask
    always @(posedge vid) if(checking && (dut.pop_top || dut.pop_bottom)) pops=pops+1;
    integer i,hx,vy,fmt;
    initial begin
        #50;reset_n=1;
        write_reg(0,1);write_reg(2,0);write_reg(8,2);write_reg(10,0);
        for(i=0;i<256;i=i+1) begin
            write_reg(11'h400+i*4,i);write_reg(11'h402+i*4,{i[7:0]^8'h55,~i[7:0]});
        end
        @(negedge vid);ena=1;video_reset=0;
        if (SVGA) begin
            viewport_top=(H-600)/2;
            for(fmt=0;fmt<3;fmt=fmt+1)
                check_frame(fmt,H,1,1,0);
            $display("PASS: centered 800x600 on %0dx%0d, all formats, exact FIFO consumption",W,H);
            $finish;
        end
        hx=3; // Maximal repetition for the minimum 320-wide source at 1024.
        for(vy=1;vy<=3;vy=vy+1)
            for(fmt=0;fmt<3;fmt=fmt+1) begin
                if(vy==3 || fmt==2) begin
                    check_frame(fmt,H,hx,vy,0);
                    check_frame(fmt,viewport_top+1,hx,vy,16);
                    check_frame(fmt,viewport_top+SOURCE_H*vy-1,hx,vy,0);
                end
            end
        check_frame(0,H,3,1,0);
        // Writes during active scanout must not move this frame's window.
        wait(sof);
        checking=1;checks=0;
        write_reg(24,3);write_reg(26,63);
        write_reg(28,0);write_reg(30,192);
        @(negedge vid);wait(vb);@(negedge vid);checking=0;
        // Restore a different geometry for the next preparation and verify it.
        check_frame(2,H,3,3,16);
        $display("PASS: minimum 320x192 viewports, black borders, formats, one-line splits, frame snapshots and exact FIFO consumption");$finish;
    end
    initial begin #3000000000;$fatal(1,"timeout");end
endmodule
