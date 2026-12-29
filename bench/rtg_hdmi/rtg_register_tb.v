`timescale 1ns/1ps
module rtg_register_tb;
    reg clk=0;always #5 clk=~clk;
    reg reset_n=0;
    reg [10:0] addr=0;reg [15:0] d=0;reg req=0,wr=0;
    wire ack, rtg_mode;wire [15:0] q;
    // Model the qualification supplied by TG68K, not by rtg_video itself.
    wire qualified_req=req && (addr[10] || addr[9:8]==2'b01);
    rtg_video dut (
        .clk_sys(clk),.clk_rtg(clk),.resetn_sys(reset_n),.cpu_resetn(reset_n),.resetn_rtg(reset_n),.rtg_active(1'b0),.rtg_mode(rtg_mode),.video_reset(1'b1),
        .frame_start_toggle(1'b0),.vblank_start_toggle(1'b0),.pixel_request(1'b0),.frame_request(1'b0),.line_prepare(1'b0),
        .reg_addr(addr),.reg_wr(wr),.reg_req(qualified_req),.reg_d(d),.reg_ack(ack),.reg_q(q),
        .fetch_addr(),.fetch_req(),.fetch_pri(),.fetch_d(16'd0),.fetch_ack(1'b0),.fetch_busy(1'b0),.fetch_fill(1'b0),
        .red(),.green(),.blue()
    );
    task access;
        input [10:0] a;input write;input [15:0] value;
        begin
            @(negedge clk);addr=a;wr=write;d=value;req=1;
            @(posedge clk);#1;
            if(!ack) $fatal(1,"RTG access did not ACK %h",a);
            repeat(4) begin
                @(posedge clk);#1;
                if(ack) $fatal(1,"RTG ACK must pulse once per request %h",a);
            end
            @(negedge clk);req=0;
            @(posedge clk);#1;if(ack) $fatal(1,"ACK did not release");
        end
    endtask
    task read_id;
        input [10:0] a;input [15:0] expected;
        begin access(a,0,0);if(q!==expected) $fatal(1,"bad ID read %h: %h",a,q);end
    endtask
    initial begin
        #12;reset_n=1;
        access(11'h110,0,0);
        if(q!==0 || dut.rtg_enable!==0 || rtg_mode!==0)
            $fatal(1,"reset must select native video and 1024x768 RTG framing");
        access(11'h112,0,0);
        if(q!==16'h4903 || dut.split_line!==11'h7ff) $fatal(1,"reset must disable screen splitting");
        access(11'h114,0,0);
        if(q!==16'h4903 || dut.prescale!==0) $fatal(1,"reset must select 1x repetition");
        access(11'h116,0,0);
        if(q!==16'h4903 || dut.stride!==0) $fatal(1,"reset must clear explicit stride");
        access(11'h122,1,16'h0001);
        read_id(11'h122,16'h4903);
        if(rtg_mode!==0 || dut.rtg_enable!==0) $fatal(1,"old raster address affected display control");
        // MMIO works while the selected pixel clock remains native/reset.
        access(11'h110,1,16'hfffc);
        if(rtg_mode!==0 || dut.rtg_enable!==0) $fatal(1,"reserved bits affected display control");
        access(11'h110,1,16'h0002);
        access(11'h110,0,0);
        if(q!==0 || rtg_mode!==1 || dut.rtg_enable!==0) $fatal(1,"720p selection while disabled");
        access(11'h110,1,16'hffff);
        access(11'h110,0,0);
        if(q!==1 || dut.rtg_enable!==1 || rtg_mode!==1) $fatal(1,"RTG enable and write-only raster bit");
        access(11'h110,1,16'h0001);
        if(rtg_mode!==0 || dut.rtg_enable!==1) $fatal(1,"1024x768 selection while enabled");
        access(11'h112,1,16'd384);
        access(11'h112,0,0);
        if(q!==16'h4903 || dut.split_line!==384) $fatal(1,"RTG split row write-only control");
        access(11'h114,1,16'hfff9);
        access(11'h114,0,0);
        if(q!==16'h4903 || dut.prescale!==9) $fatal(1,"RTG repetition write-only control");
        access(11'h116,1,16'hf080);
        access(11'h116,0,0);
        if(q!==16'h4903 || dut.stride!==128) $fatal(1,"RTG stride write-only control");
        access(11'h110,1,16'hfffe);
        if(dut.rtg_enable!==0 || rtg_mode!==1) $fatal(1,"display selection affected the raster");
        // $B80100 primary base, $B80104 format, $B80108 secondary base.
        access(11'h100,1,16'h0123);
        if(dut.rtg_base!==0) $fatal(1,"partially written base became visible");
        access(11'h102,1,16'h4560);
        if({dut.rtg_base,4'd0}!==26'h1234560) $fatal(1,"primary address decode");
        access(11'h104,1,16'h8000);access(11'h106,1,0);
        if(!dut.rtg_clut || dut.rtg_16bit) $fatal(1,"format decode");
        access(11'h108,1,16'h0234);access(11'h10a,1,16'h5670);
        if({dut.rtg_base2,4'd0}!==26'h2345670) $fatal(1,"secondary address decode");
        // Write-only controls must not alias the bases; reads return the IcePi ID.
        access(11'h118,1,2);access(11'h11a,1,62);
        access(11'h11c,1,16);access(11'h11e,1,720);
        access(11'h120,1,120);
        read_id(11'h118,16'h4903);read_id(11'h11a,16'h4903);
        read_id(11'h11c,16'h4903);read_id(11'h11e,16'h4903);read_id(11'h120,16'h4903);
        if(dut.h_start!==2 || dut.h_stop!==62 || dut.viewport_top!==16 ||
           dut.viewport_bottom!==720 || dut.source_bursts!==120)
            $fatal(1,"viewport/source length writes");
        // Centering 600 rows on 768 needs start 84, exclusive stop 684.
        access(11'h11c,1,84);access(11'h11e,1,684);
        if(dut.viewport_top!==84 || dut.viewport_bottom!==684)
            $fatal(1,"fine vertical bounds");
        if({dut.rtg_base,4'd0}!==26'h1234560 || dut.base_high!==10'h123)
            $fatal(1,"source fetch length aliased primary base");
        access(11'h114,1,11);read_id(11'h114,16'h4903);
        if(dut.prescale!==11) $fatal(1,"4x/3x repetition write"); // 4x horizontal, 3x vertical
        // Held writes must not be replayed, even if bus data changes after ACK.
        @(negedge clk);addr=11'h102;wr=1;d=16'h7890;req=1;
        @(posedge clk);#1;@(negedge clk);d=16'hffff;
        repeat(5) @(posedge clk);
        #1;if(dut.rtg_base[15:4]!==12'h789) $fatal(1,"held request repeated write");
        @(negedge clk);req=0;@(posedge clk);#1;
        // $B80400 starts the two-word palette entries.
        access(11'h414,1,16'h00ab);access(11'h416,1,16'hcdef);
        if(dut.clut[5]!==24'habcdef) $fatal(1,"palette address/colour decode");
        read_id(11'h10e,16'h4903);read_id(11'h1fe,16'h4903);
        read_id(11'h100,16'h4903);read_id(11'h102,16'h4903);
        read_id(11'h700,16'h4903);read_id(11'h702,16'h4903);
        // C2P ID and conversion registers remain in Akiko; $B802xx is not an RTG register window.
        @(negedge clk);addr=11'h000;wr=0;req=1;
        @(posedge clk);#1;if(ack) $fatal(1,"C2P ID incorrectly claimed by RTG");
        @(negedge clk);addr=11'h038;wr=1;d=16'hffff;
        @(posedge clk);#1;if(ack) $fatal(1,"C2P incorrectly claimed by RTG");
        @(negedge clk);addr=11'h200;
        @(posedge clk);#1;if(ack) $fatal(1,"audio incorrectly claimed by RTG");
        @(negedge clk);req=0;
        access(11'h110,1,3);
        @(negedge clk);reset_n=0;
        @(posedge clk);#1;
        if(dut.viewport_top!==0 || dut.viewport_bottom!==0 || dut.rtg_enable!==0 || rtg_mode!==0 || dut.split_line!==11'h7ff) $fatal(1,"reset must restore native defaults");
        $display("PASS: compact RTG display/raster/split/repeat/stride/viewport registers, ID, held transactions and C2P isolation");$finish;
    end
endmodule
