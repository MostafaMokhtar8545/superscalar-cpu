`timescale 1ns/1ps
module tb_superscalar;
    parameter POLICY = 0;
    parameter MUL_LATENCY = 3, FADD_LATENCY = 3, FMUL_LATENCY = 5, LSU_LATENCY = 2;
    parameter QUEUE_DEPTH = 8, SLOTS = 8;
    reg clk = 0, reset = 1;
    always #5 clk = ~clk;
    wire halted, faulted;
    wire [63:0] cycles, completed;
    wire [1:0] issue_valid, completion_valid;
    superscalar_core #(.POLICY(POLICY), .QUEUE_DEPTH(QUEUE_DEPTH), .SLOTS(SLOTS), .MUL_LATENCY(MUL_LATENCY),
        .FADD_LATENCY(FADD_LATENCY), .FMUL_LATENCY(FMUL_LATENCY), .LSU_LATENCY(LSU_LATENCY)) dut (
        .clk(clk), .reset(reset), .halted(halted), .faulted(faulted),
        .cycles(cycles), .completed(completed), .issue_valid(issue_valid), .completion_valid(completion_valid));

    string program_path, data_path, trace_path, state_path, cycle_path, issue_path, wave_path;
    integer trace_file, state_file, cycle_file, issue_file, limit = 20000;
    integer measured_cycles = 0, measured_completed = 0, dual_cycles = 0;
    integer raw_cycles = 0, waw_cycles = 0, resource_cycles = 0, barrier_cycles = 0;
    integer pair_raw_cycles = 0, pair_war_cycles = 0, pair_waw_cycles = 0, redirects = 0;
    integer utilization [0:3], running [0:3];
    integer i, p, idx, c0, c1, u, a0, a1;
    reg [63:0] stopped_cycles, stopped_completed;
    // Packed probes make issue/completion identities visible in VCD viewers.
    wire [31:0] issue_sequence0 = issue_valid[0] ? dut.next_sequence : 32'hffffffff;
    wire [31:0] issue_sequence1 = issue_valid[1] ? dut.next_sequence + 1 : 32'hffffffff;
    wire [31:0] complete_sequence0 = completion_valid[0] ? dut.slot_sequence[dut.completion_index[0]] : 32'hffffffff;
    wire [31:0] complete_sequence1 = completion_valid[1] ? dut.slot_sequence[dut.completion_index[1]] : 32'hffffffff;
    initial begin
        if (!$value$plusargs("PROGRAM=%s", program_path)) $fatal(1, "Missing +PROGRAM");
        if (!$value$plusargs("DATA=%s", data_path)) $fatal(1, "Missing +DATA");
        if (!$value$plusargs("TRACE=%s", trace_path)) $fatal(1, "Missing +TRACE");
        if (!$value$plusargs("STATE=%s", state_path)) $fatal(1, "Missing +STATE");
        if (!$value$plusargs("CYCLES=%s", cycle_path)) $fatal(1, "Missing +CYCLES");
        if (!$value$plusargs("ISSUES=%s", issue_path)) $fatal(1, "Missing +ISSUES");
        if ($value$plusargs("LIMIT=%d", limit)) begin end
        trace_file = $fopen(trace_path, "w"); cycle_file = $fopen(cycle_path, "w");
        issue_file = $fopen(issue_path, "w");
        if (!trace_file || !cycle_file || !issue_file) $fatal(1, "Cannot open trace files");
        $fdisplay(trace_file, "sequence,cycle,pc,instruction,reg_write,destination,value,store,address,store_value,unit");
        $fdisplay(issue_file, "sequence,cycle,pc,instruction,unit");
        $fdisplay(cycle_file, "cycle,fetch_pc,queued,issue0,issue1,int0,int1,fp,lsu,complete0,complete1,raw,waw,resource,control,pair_raw,pair_war,pair_waw,redirect");
        for (i = 0; i < 4; i = i + 1) utilization[i] = 0;
        if ($value$plusargs("VCD=%s", wave_path)) begin
            $dumpfile(wave_path);
            $dumpvars(0, tb_superscalar);
        end
        #1;
        $readmemh(program_path, dut.imem.words);
        $readmemh(data_path, dut.dmem.words);
        repeat (2) @(negedge clk);
        reset = 0;
    end

    always @(posedge clk) if (!reset) begin
        measured_cycles = measured_cycles + 1;
        if (issue_valid[1] && !issue_valid[0]) $fatal(1, "Younger issue bypassed head");
        if (issue_valid == 3 && (dut.pair_raw || dut.pair_waw || dut.is_control[0]))
            $fatal(1, "Unsafe issue pair");
        if (issue_valid == 3 && dut.assigned_unit[0] == dut.assigned_unit[1])
            $fatal(1, "Two instructions assigned to the same unit");
        if (issue_valid == 3) dual_cycles = dual_cycles + 1;
        if (dut.queue_count > 0 && !dut.control_pending) begin
            if (dut.raw_block[0] || (issue_valid[0] && dut.queue_count > 1 && (dut.raw_block[1] || dut.pair_raw)))
                raw_cycles = raw_cycles + 1;
            if (dut.waw_block[0] || (issue_valid[0] && dut.queue_count > 1 && (dut.waw_block[1] || dut.pair_waw)))
                waw_cycles = waw_cycles + 1;
            if (dut.resource_block[0] || (issue_valid[0] && dut.queue_count > 1 && dut.resource_block[1]))
                resource_cycles = resource_cycles + 1;
        end
        if (dut.control_pending) barrier_cycles = barrier_cycles + 1;
        if (dut.queue_count > 1 && !dut.control_pending) begin
            if (dut.pair_raw) pair_raw_cycles = pair_raw_cycles + 1;
            if (dut.pair_war) pair_war_cycles = pair_war_cycles + 1;
            if (dut.pair_waw) pair_waw_cycles = pair_waw_cycles + 1;
        end
        if (dut.redirect) redirects = redirects + 1;
        for (u = 0; u < 4; u = u + 1) running[u] = -1;
        for (i = 0; i < dut.SLOTS; i = i + 1)
            if (dut.slot_valid[i] && dut.slot_remaining[i] > 0)
                running[dut.slot_unit[i]] = dut.slot_sequence[i];
        a0 = -1; a1 = -1;
        for (p = 0; p < 2; p = p + 1) if (issue_valid[p]) begin
            if (dut.unit_busy[dut.assigned_unit[p]]) $fatal(1, "Issued into a busy unit");
            running[dut.assigned_unit[p]] = dut.next_sequence + p;
            if (p == 0) a0 = dut.next_sequence;
            else a1 = dut.next_sequence + 1;
            $fdisplay(issue_file, "%0d,%0d,%08x,%08x,%0d", dut.next_sequence+p,
                cycles+1, dut.queue_pc[p], dut.queue_instruction[p], dut.assigned_unit[p]);
        end
        for (u = 0; u < 4; u = u + 1)
            if (running[u] >= 0) utilization[u] = utilization[u] + 1;
        c0 = -1; c1 = -1;
        for (p = 0; p < 2; p = p + 1) if (completion_valid[p]) begin
            idx = dut.completion_index[p];
            if (p == 0) c0 = dut.slot_sequence[idx];
            else c1 = dut.slot_sequence[idx];
            measured_completed = measured_completed + 1;
            $fdisplay(trace_file, "%0d,%0d,%08x,%08x,%0d,%0d,%08x,%0d,%08x,%08x,%0d",
                dut.slot_sequence[idx], cycles+1, dut.slot_pc[idx], dut.slot_instruction[idx],
                dut.slot_write[idx], dut.slot_destination[idx], dut.slot_value[idx],
                dut.slot_store[idx], dut.slot_address[idx], dut.slot_store_value[idx], dut.slot_unit[idx]);
        end
        $fdisplay(cycle_file, "%0d,%08x,%0d,%0d,%0d,%0d,%0d,%0d,%0d,%0d,%0d,%0d,%0d,%0d,%0d,%0d,%0d,%0d,%0d",
            cycles+1, dut.fetch_pc, dut.queue_count, a0, a1, running[0], running[1], running[2], running[3],
            c0, c1, dut.queue_count > 0 && !dut.control_pending && dut.raw_block[0],
            dut.queue_count > 0 && !dut.control_pending && dut.waw_block[0],
            dut.queue_count > 0 && !dut.control_pending && dut.resource_block[0], dut.control_pending,
            dut.pair_raw, dut.pair_war, dut.pair_waw, dut.redirect);
        #1;
        if (faulted) $fatal(1, "Processor fault at cycle %0d", cycles);
        if (cycles > limit) $fatal(1, "Simulation timeout");
        if (halted) begin
            if (cycles != measured_cycles || completed != measured_completed)
                $fatal(1, "Counter mismatch");
            $fclose(trace_file); $fclose(issue_file); $fclose(cycle_file);
            state_file = $fopen(state_path, "w");
            if (!state_file) $fatal(1, "Cannot open state");
            $fdisplay(state_file, "METRICS %0d %0d %0d %0d %0d %0d %0d %0d %0d %0d %0d",
                cycles, completed, dual_cycles, raw_cycles, waw_cycles, resource_cycles,
                barrier_cycles, pair_raw_cycles, pair_war_cycles, pair_waw_cycles, redirects);
            $fdisplay(state_file, "UTIL %0d %0d %0d %0d", utilization[0], utilization[1], utilization[2], utilization[3]);
            for (i = 0; i < 48; i = i + 1) $fdisplay(state_file, "REG %0d %08x", i, dut.rf.regs[i]);
            for (i = 0; i < 1024; i = i + 1) $fdisplay(state_file, "MEM %0d %08x", i, dut.dmem.words[i]);
            $fclose(state_file);
            stopped_cycles = cycles; stopped_completed = completed;
            repeat (3) begin
                @(negedge clk);
                if (!halted || issue_valid || completion_valid || cycles != stopped_cycles || completed != stopped_completed)
                    $fatal(1, "HALT is not quiescent");
            end
            $display("PASS policy=%0d cycles=%0d completed=%0d dual=%0d", POLICY, cycles, completed, dual_cycles);
            $finish;
        end
    end
`ifdef PERFORMANCE
`include "isa.vh"
`include "performance_superscalar.vh"
`endif
endmodule
