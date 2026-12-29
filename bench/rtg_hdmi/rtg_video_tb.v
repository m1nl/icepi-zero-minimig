`timescale 1ns/1ps
module rtg_video_tb;
    parameter W=1024,HT=1344;
    localparam H=32,VT=48;
    reg sys=0,vid=0;
    always #4.375 sys=~sys;
    always #7.575757 vid=~vid;
    reg cpu_reset_n=1;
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
        .clk_sys(sys),.clk_rtg(vid),.resetn_sys(reset_n),.cpu_resetn(cpu_reset_n),.resetn_rtg(reset_n),.rtg_active(ena),.video_reset(video_reset),
        .frame_start_toggle(sof_toggle),.vblank_start_toggle(vb_toggle),.pixel_request(scan_pixel),.frame_request(scan_frame),.line_prepare(scan_line),
        .reg_addr(reg_addr),.reg_wr(reg_wr),.reg_req(reg_req),.reg_d(reg_d),.reg_ack(),.reg_q(),
        .fetch_addr(addr),.fetch_req(req),.fetch_pri(pri),.fetch_d(data),.fetch_ack(ack),.fetch_busy(busy),.fetch_fill(fill),
        .red(r),.green(g),.blue(b)
    );
    reg output_valid;
    always @(posedge vid)
        output_valid <= dut.valid_2 && ena && !video_reset &&
                        !dut.reset_top_r && !dut.reset_bottom_r;
    assign pixel=output_valid && dut.rtg_active && !dut.video_reset;
    assign de=output_valid && dut.rtg_active && !dut.video_reset;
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
    integer phase=0, wordno=0, stalls=0;
    // Include the ACK-to-data gap and the last fill, when phase returns to zero.
    always @(posedge sys) busy <= req || phase != 0 || fill;
    reg [25:0] burst_addr;
    reg burst_owner;
    integer return_phase=3;
    reg delayed_top=0, delayed_bottom=0;
    reg starve=0;
    always @(negedge sys) begin
        ack=0; fill=0;
        if(phase==0) begin
            if(req && !starve && stalls%3!=0) begin
                burst_addr=addr;ack=1;phase=1;
                burst_owner=dut.owner;
                // Force a gap longer than the old 32-cycle timeout across both handoffs.
                return_phase=3;
                if(dut.state==dut.PREFILL_BOTTOM && dut.prefill_left==1) begin
                    return_phase=43;
                    delayed_bottom=1;
                end
                if(dut.state==dut.RUN_TOP && dut.has_bottom &&
                   dut.row_left_top==1 && dut.rows_remaining_top==1) begin
                    return_phase=43;
                    delayed_top=1;
                end
            end
            stalls=stalls+1;
        end else if(phase<return_phase) phase=phase+1;
        else begin
            if(dut.owner!==burst_owner) $fatal(1,"FIFO owner changed before final fill");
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
    integer checks=0, expected_checks=0;
    reg checking=0;
    reg [25:0] expected_addr;
    reg [15:0] expected_word;
    reg [7:0] expected_idx;
    reg [23:0] expected_rgb;
    // RGB sampled before the edge must correspond to this HDMI coordinate.
    always @(posedge vid) if(checking && !video_reset) begin
        if(cx<W && cy<H) begin
            expected_addr=(cy<split ? 26'h10000 : 26'h20000)+
                ((cy<split ? cy : cy-split)*W+cx)/(mode==2?2:1)*2;
            expected_word=memory(expected_addr);
            expected_idx=cx[0]?expected_word[7:0]:expected_word[15:8];
            expected_rgb=mode==2?palette(expected_idx):colour(expected_word,mode);
            if(!de || {r,g,b}!==expected_rgb)
                $fatal(1,"pixel %0d,%0d mode %0d split %0d: got %h de=%b expected %h state=%d used=%d/%d fault=%b",cx,cy,mode,split,{r,g,b},de,expected_rgb,dut.state,dut.used_top,dut.used_bottom,dut.frame_fault);
            checks=checks+1;
        end else if(de) $fatal(1,"FIFO consumption/output during blank at %0d,%0d",cx,cy);
    end
    task check_frame;
        input integer m; input integer sp;
        begin
            checking=0; mode=m;split=sp;
            write_reg(4,m==2?16'h8000:0);write_reg(6,m==1?0:1);
            write_reg(24,0);write_reg(26,W/16);
            write_reg(28,0);write_reg(30,H);
            write_reg(32,W*(m==2?1:2)/16);
            write_reg(11'h116,W*(m==2?1:2)/16);
            write_reg(18,sp==H?11'h7ff:sp);
            // Let changed settings be prepared at the next blank; then wait for its origin.
            wait(vb);@(negedge vid);wait(sof);@(negedge vid);
            // Above wait can land on a frame before the context change; verify snapshot.
            if(dut.config_sys_split!=sp || dut.config_sys_indexed!=(m==2)) $fatal(1,"configuration not latched");
            wait(vb);@(negedge vid);wait(sof);
            checking=1;checks=0;
            @(negedge vid);wait(vb);@(negedge vid);checking=0;
            if(checks!=W*H) $fatal(1,"wrong frame length: %0d",checks);
        end
    endtask
    integer i;
    initial begin
        #50;reset_n=1;
        write_reg(0,1);write_reg(2,0);write_reg(8,2);write_reg(10,0);
        for(i=0;i<256;i=i+1) begin
            write_reg(11'h400+i*4,i);write_reg(11'h402+i*4,{i[7:0]^8'h55,~i[7:0]});
        end
        @(negedge vid);ena=1;video_reset=0;
        check_frame(0,H);check_frame(1,1);check_frame(2,6);check_frame(0,H-1);
        check_frame(2,H);
        check_frame(0,H);
        // Starve a running frame: fault must stick until next frame preparation.
        wait(sof);@(negedge vid);starve=1;
        wait(dut.frame_fault);repeat(10) @(negedge vid);
        if(de || {r,g,b}!=0) $fatal(1,"underflow not black");
        starve=0;check_frame(0,H);
        // Disable with a transaction in progress; no new reads or fetches.
        wait(fill);@(negedge vid);ena=0;video_reset=1;
        repeat(50) @(negedge sys);
        if(req || pri || dut.pop_top || dut.pop_bottom) $fatal(1,"disabled RTG still active");
        @(negedge vid);ena=1;video_reset=0;check_frame(0,H);
        // CPU-only reset during a returning burst must flush prepared data.
        write_reg(11'h110,1);
        wait(fill);@(negedge sys);cpu_reset_n=0;
        repeat(6) @(negedge sys);
        if(dut.state!==dut.OFF || dut.fifo_reset!==1 || dut.frame_ready!==0 ||
           dut.rtg_enable!==0 || req!==0 || pri!==0 || dut.used_top!==0 || dut.used_bottom!==0 ||
           dut.pop_top!==0 || dut.pop_bottom!==0 || {r,g,b}!==24'd0)
            $fatal(1,"CPU reset failed to stop an active transfer/scanout");
        @(negedge vid);ena=0;video_reset=1;
        repeat(50) @(negedge sys);
        cpu_reset_n=1;
        write_reg(11'h110,1);
        @(negedge vid);ena=1;video_reset=0;
        check_frame(2,6);check_frame(0,H);
        if(!delayed_top || !delayed_bottom) $fatal(1,"missing delayed FIFO handoff");
        $display("PASS: RTG formats, pixel alignment, split rows, delayed FIFO handoffs, frame restart, starvation, disable and CPU reset during transfer");$finish;
    end
    initial begin #200000000;$fatal(1,"timeout");end
endmodule
