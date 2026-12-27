`timescale 1ns/1ps
module tb_ooo;
    parameter ROB_SIZE = 16, PHYS_REGS = 64, QUEUE_DEPTH = 8;
    parameter MUL_LATENCY = 3, FADD_LATENCY = 3, FMUL_LATENCY = 5, LSU_LATENCY = 2;
    reg clk = 0, reset = 1;
    always #5 clk = ~clk;
    wire halted, faulted;
    wire [63:0] cycles, completed, committed;
    wire [1:0] dispatch_valid, issue_valid, completion_valid, commit_valid;
    ooo_core #(.ROB_SIZE(ROB_SIZE), .PHYS_REGS(PHYS_REGS), .QUEUE_DEPTH(QUEUE_DEPTH),
        .MUL_LATENCY(MUL_LATENCY), .FADD_LATENCY(FADD_LATENCY),
        .FMUL_LATENCY(FMUL_LATENCY), .LSU_LATENCY(LSU_LATENCY)) dut (
        .clk(clk), .reset(reset), .halted(halted), .faulted(faulted),
        .cycles(cycles), .completed(completed), .committed(committed),
        .dispatch_valid(dispatch_valid), .issue_valid(issue_valid),
        .completion_valid(completion_valid), .commit_valid(commit_valid));
    string program_path, data_path, trace_path, state_path, issue_path, completion_path, rename_path, cycle_path, wave_path;
    integer tf, sf, isf, cf, rf, cyf, limit = 20000;
    integer i, j, p, idx, u, live_count, live_writers, free_count;
    integer measured_cycles = 0, measured_completed = 0, measured_committed = 0;
    integer dual_issue = 0, rob_full = 0, pool_empty = 0, redirects = 0;
    integer rseq [0:1], iseq [0:1], cseq [0:1], kseq [0:1], running [0:3], utilization [0:3];
    integer sample_commit [0:1];
    reg sample_redirect;
    reg [63:0] stopped_cycles;
    wire [31:0] probe_issue0 = issue_valid[0] ? dut.rob_sequence[dut.issue_index[0]] : 32'hffffffff;
    wire [31:0] probe_issue1 = issue_valid[1] ? dut.rob_sequence[dut.issue_index[1]] : 32'hffffffff;
    wire [31:0] probe_complete0 = completion_valid[0] ? dut.rob_sequence[dut.completion_index[0]] : 32'hffffffff;
    wire [31:0] probe_commit0 = commit_valid[0] ? dut.rob_sequence[dut.commit_index[0]] : 32'hffffffff;
    initial begin
        if (!$value$plusargs("PROGRAM=%s",program_path) || !$value$plusargs("DATA=%s",data_path) ||
            !$value$plusargs("TRACE=%s",trace_path) || !$value$plusargs("STATE=%s",state_path) ||
            !$value$plusargs("ISSUES=%s",issue_path) || !$value$plusargs("COMPLETIONS=%s",completion_path) ||
            !$value$plusargs("RENAMES=%s",rename_path) || !$value$plusargs("CYCLES=%s",cycle_path))
            $fatal(1,"Missing policy C file arguments");
        if ($value$plusargs("LIMIT=%d",limit)) begin end
        tf=$fopen(trace_path,"w"); isf=$fopen(issue_path,"w"); cf=$fopen(completion_path,"w");
        rf=$fopen(rename_path,"w"); cyf=$fopen(cycle_path,"w");
        if (!tf || !isf || !cf || !rf || !cyf) $fatal(1,"Cannot open C traces");
        $fdisplay(tf,"sequence,cycle,pc,instruction,reg_write,destination,value,store,address,store_value,unit");
        $fdisplay(isf,"sequence,cycle,pc,instruction,unit");
        $fdisplay(cf,"sequence,cycle,value,fault,new_phys");
        $fdisplay(rf,"sequence,cycle,pc,instruction,write,destination,source_a,source_b,old_phys,new_phys");
        $fdisplay(cyf,"cycle,rob_count,free_phys,rename0,rename1,issue0,issue1,complete0,complete1,commit0,commit1,int0,int1,fp,lsu,redirect");
        for (i=0;i<4;i=i+1) utilization[i]=0;
        if ($value$plusargs("VCD=%s",wave_path)) begin $dumpfile(wave_path); $dumpvars(0,tb_ooo); end
        #1; $readmemh(program_path,dut.imem.words); $readmemh(data_path,dut.dmem.words);
        repeat (2) @(negedge clk); reset=0;
    end
    always @(posedge clk) if (!reset) begin
        measured_cycles=measured_cycles+1;
        free_count=0; live_count=0; live_writers=0;
        for(i=0;i<PHYS_REGS;i=i+1) if(dut.physical_free[i]) free_count=free_count+1;
        if(dut.rat[0]!=0 || dut.committed_map[0]!=0 || dut.physical_free[0] || dut.physical_value[0]!=0)
            $fatal(1,"Physical zero register corrupted");
        for(i=0;i<48;i=i+1) begin
            if(dut.rat[i]<0 || dut.rat[i]>=PHYS_REGS || dut.committed_map[i]<0 || dut.committed_map[i]>=PHYS_REGS)
                $fatal(1,"Map points outside physical bank");
            if(dut.physical_free[dut.rat[i]] || dut.physical_free[dut.committed_map[i]] ||
                !dut.physical_ready[dut.committed_map[i]]) $fatal(1,"Map points to free/uncommitted value");
            for(j=i+1;j<48;j=j+1)
                if(dut.rat[i]==dut.rat[j] || dut.committed_map[i]==dut.committed_map[j])
                    $fatal(1,"Architectural registers alias the same physical destination");
        end
        for(i=0;i<ROB_SIZE;i=i+1) if(dut.rob_valid[i]) begin
            live_count=live_count+1;
            if(dut.rob_write[i]) begin
                live_writers=live_writers+1;
                if(dut.physical_free[dut.rob_new_phys[i]]) $fatal(1,"Pending destination is free");
                for(j=i+1;j<ROB_SIZE;j=j+1)
                    if(dut.rob_valid[j] && dut.rob_write[j] && dut.rob_new_phys[i]==dut.rob_new_phys[j])
                        $fatal(1,"Two writers own the same physical destination");
            end
            if((dut.rob_use_a[i] && dut.physical_free[dut.rob_source_a[i]]) ||
                (dut.rob_use_b[i] && dut.physical_free[dut.rob_source_b[i]]))
                $fatal(1,"Physical source reclaimed too early");
        end
        if(live_count!=dut.rob_count || free_count!=PHYS_REGS-48-live_writers)
            $fatal(1,"ROB/free-pool accounting mismatch");
        if(dut.rob_count==ROB_SIZE) rob_full=rob_full+1;
        if(free_count==0) pool_empty=pool_empty+1;
        if(issue_valid==3) dual_issue=dual_issue+1;
        if(dut.redirect) redirects=redirects+1;
        for(u=0;u<4;u=u+1) running[u]=-1;
        for(i=0;i<ROB_SIZE;i=i+1)
            if(dut.rob_valid[i] && dut.rob_issued[i] && !dut.rob_done[i] && dut.rob_remaining[i]>0)
                running[dut.rob_unit[i]]=dut.rob_sequence[i];
        for(p=0;p<2;p=p+1) begin
            rseq[p]=-1; iseq[p]=-1; cseq[p]=-1; kseq[p]=-1; sample_commit[p]=-1;
            if(dispatch_valid[p]) begin
                rseq[p]=dut.next_sequence+p;
                $fdisplay(rf,"%0d,%0d,%08x,%08x,%0d,%0d,%0d,%0d,%0d,%0d",rseq[p],cycles+1,
                    dut.queue_pc[p],dut.queue_instruction[p],dut.rename_write[p],dut.dec_dest[p],
                    dut.rename_a[p],dut.rename_b[p],dut.rename_old[p],dut.rename_new[p]);
            end
            if(issue_valid[p]) begin
                idx=dut.issue_index[p]; iseq[p]=dut.rob_sequence[idx];
                if(!dut.source_ready[idx] || dut.unit_busy[dut.assigned_unit[p]]) $fatal(1,"Issued without operands/unit");
                running[dut.assigned_unit[p]]=iseq[p];
                $fdisplay(isf,"%0d,%0d,%08x,%08x,%0d",iseq[p],cycles+1,dut.rob_pc[idx],dut.rob_instruction[idx],dut.assigned_unit[p]);
            end
            if(completion_valid[p]) begin
                idx=dut.completion_index[p]; cseq[p]=dut.rob_sequence[idx];
                measured_completed=measured_completed+1;
                $fdisplay(cf,"%0d,%0d,%08x,%0d,%0d",cseq[p],cycles+1,dut.rob_value[idx],dut.rob_fault[idx],dut.rob_new_phys[idx]);
            end
            if(commit_valid[p]) begin
                idx=dut.commit_index[p]; sample_commit[p]=idx; kseq[p]=dut.rob_sequence[idx];
                if(kseq[p]!=measured_committed) $fatal(1,"Commit is not in program order");
                measured_committed=measured_committed+1;
                $fdisplay(tf,"%0d,%0d,%08x,%08x,%0d,%0d,%08x,%0d,%08x,%08x,%0d",kseq[p],cycles+1,
                    dut.rob_pc[idx],dut.rob_instruction[idx],dut.rob_write[idx],dut.rob_destination[idx],dut.rob_value[idx],
                    dut.rob_store[idx],dut.rob_address[idx],dut.rob_store_value[idx],dut.rob_unit[idx]);
            end
        end
        if(issue_valid==3 && dut.assigned_unit[0]==dut.assigned_unit[1]) $fatal(1,"Unit double booked");
        for(u=0;u<4;u=u+1) if(running[u]>=0) utilization[u]=utilization[u]+1;
        $fdisplay(cyf,"%0d,%0d,%0d,%0d,%0d,%0d,%0d,%0d,%0d,%0d,%0d,%0d,%0d,%0d,%0d,%0d",cycles+1,
            dut.rob_count,free_count,rseq[0],rseq[1],iseq[0],iseq[1],cseq[0],cseq[1],kseq[0],kseq[1],
            running[0],running[1],running[2],running[3],dut.redirect);
        sample_redirect=dut.redirect;
        #1;
        for(p=0;p<2;p=p+1) if(sample_commit[p]>=0) begin
            idx=sample_commit[p];
            if(dut.rob_write[idx] && !(p==0 && sample_commit[1]>=0 && dut.rob_write[sample_commit[1]] &&
                dut.rob_destination[idx]==dut.rob_destination[sample_commit[1]])) begin
                if(dut.committed_map[dut.rob_destination[idx]]!=dut.rob_new_phys[idx] ||
                    dut.physical_value[dut.rob_new_phys[idx]]!=dut.rob_value[idx]) $fatal(1,"Architectural map commit mismatch");
            end
            if(dut.rob_store[idx] && dut.dmem.words[dut.rob_address[idx]>>2]!=dut.rob_store_value[idx])
                $fatal(1,"Committed store not visible");
        end
        if(sample_redirect) begin
            if(dut.rob_count!=0) $fatal(1,"Control barrier admitted younger work");
            for(i=0;i<48;i=i+1) if(dut.rat[i]!=dut.committed_map[i]) $fatal(1,"Rename state not synchronized at branch");
        end
        if(cycles>limit) $fatal(1,"Simulation timeout");
        if(halted || faulted) begin
            if(cycles!=measured_cycles || completed!=measured_completed || committed!=measured_committed)
                $fatal(1,"Counter mismatch");
            $fclose(tf); $fclose(isf); $fclose(cf); $fclose(rf); $fclose(cyf);
            sf=$fopen(state_path,"w"); if(!sf) $fatal(1,"Cannot open final state");
            $fdisplay(sf,"METRICS %0d %0d %0d %0d %0d %0d %0d",cycles,completed,committed,dual_issue,rob_full,pool_empty,redirects);
            $fdisplay(sf,"UTIL %0d %0d %0d %0d",utilization[0],utilization[1],utilization[2],utilization[3]);
            for(i=0;i<48;i=i+1) $fdisplay(sf,"REG %0d %08x",i,dut.physical_value[dut.committed_map[i]]);
            for(i=0;i<1024;i=i+1) $fdisplay(sf,"MEM %0d %08x",i,dut.dmem.words[i]);
            $fclose(sf);
            if(faulted) $fatal(1,"Processor fault at in-order commit");
            if(dut.rob_count!=0) $fatal(1,"HALT did not drain ROB");
            free_count=0;
            for(i=0;i<PHYS_REGS;i=i+1) if(dut.physical_free[i]) free_count=free_count+1;
            if(free_count!=PHYS_REGS-48) $fatal(1,"Physical register leak at HALT");
            for(i=0;i<48;i=i+1) if(dut.rat[i]!=dut.committed_map[i]) $fatal(1,"Final rename/commit maps differ");
            stopped_cycles=cycles;
            repeat(3) begin
                @(negedge clk);
                if(!halted || issue_valid || completion_valid || commit_valid || dispatch_valid || cycles!=stopped_cycles)
                    $fatal(1,"HALT is not quiescent");
            end
            $display("PASS C cycles=%0d committed=%0d",cycles,committed); $finish;
        end
    end
`ifdef PERFORMANCE
`include "isa.vh"
`include "performance_ooo.vh"
`endif
endmodule
