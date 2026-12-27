`timescale 1ns/1ps
module tb_scalar;
    reg clk = 0;
    reg reset = 1;
    always #5 clk = ~clk;
    wire halted, faulted, retire_valid, retire_reg_write, retire_mem_write;
    wire [31:0] retire_pc, retire_instruction, retire_value, retire_address, retire_store_value;
    wire [5:0] retire_destination;
    wire [63:0] cycles, committed, data_stalls, branch_flushes;
    scalar_core dut (
        .clk(clk), .reset(reset), .halted(halted), .faulted(faulted),
        .retire_valid(retire_valid), .retire_pc(retire_pc),
        .retire_instruction(retire_instruction), .retire_reg_write(retire_reg_write),
        .retire_destination(retire_destination), .retire_value(retire_value),
        .retire_mem_write(retire_mem_write), .retire_address(retire_address),
        .retire_store_value(retire_store_value), .cycles(cycles), .committed(committed),
        .data_stalls(data_stalls), .branch_flushes(branch_flushes));

    string program_path, data_path, trace_path, state_path, wave_path, pipeline_path;
    integer trace_file, state_file, pipeline_file = 0, limit = 20000, i;
    integer measured_cycles = 0, measured_committed = 0;
    integer measured_stalls = 0, measured_redirects = 0;
    initial begin
        if (!$value$plusargs("PROGRAM=%s", program_path)) $fatal(1, "Missing +PROGRAM");
        if (!$value$plusargs("DATA=%s", data_path)) $fatal(1, "Missing +DATA");
        if (!$value$plusargs("TRACE=%s", trace_path)) $fatal(1, "Missing +TRACE");
        if (!$value$plusargs("STATE=%s", state_path)) $fatal(1, "Missing +STATE");
        if ($value$plusargs("LIMIT=%d", limit)) begin end
        trace_file = $fopen(trace_path, "w");
        if (!trace_file) $fatal(1, "Cannot open trace file");
        if ($value$plusargs("PIPELINE=%s", pipeline_path)) begin
            pipeline_file = $fopen(pipeline_path, "w");
            if (!pipeline_file) $fatal(1, "Cannot open pipeline trace");
            $fdisplay(pipeline_file, "cycle,if_valid,if_pc,id_valid,id_pc,ex_valid,ex_pc,mem_valid,mem_pc,wb_valid,wb_pc,stall,redirect,halt_ex");
        end
        if ($value$plusargs("VCD=%s", wave_path)) begin
            $dumpfile(wave_path);
            $dumpvars(0, tb_scalar);
        end
        #1;
        $readmemh(program_path, dut.imem.words);
        $readmemh(data_path, dut.dmem.words);
        repeat (2) @(negedge clk);
        reset = 0;
    end

    // Sample before NBA updates: these are the instruction and values retiring now.
    always @(posedge clk) if (!reset) begin
        if (!halted && !faulted) measured_cycles = measured_cycles + 1;
        if (retire_valid) measured_committed = measured_committed + 1;
        if (dut.stall && !dut.branch_taken && !dut.execute_halt && !dut.execute_fault)
            measured_stalls = measured_stalls + 1;
        if (dut.branch_taken) measured_redirects = measured_redirects + 1;
        if (!halted && pipeline_file)
            $fdisplay(pipeline_file, "%0d,%0d,%08x,%0d,%08x,%0d,%08x,%0d,%08x,%0d,%08x,%0d,%0d,%0d",
                cycles + 1, !dut.fetch_stopped, dut.pc, dut.ifid_valid, dut.ifid_pc,
                dut.idex_valid, dut.idex_pc, dut.exmem_valid, dut.exmem_pc,
                dut.memwb_valid, dut.memwb_pc, dut.stall, dut.branch_taken, dut.execute_halt);
        if (retire_valid)
            $fdisplay(trace_file, "%08x %08x %0d %0d %08x %0d %08x %08x",
                retire_pc, retire_instruction, retire_reg_write, retire_destination,
                retire_value, retire_mem_write, retire_address, retire_store_value);
        #1;
        if (faulted) $fatal(1, "Processor fault at cycle %0d", cycles);
        if (cycles > limit) $fatal(1, "Simulation timeout");
        if (halted) begin
            if (cycles != measured_cycles || committed != measured_committed ||
                data_stalls != measured_stalls || branch_flushes != measured_redirects)
                $fatal(1, "Core counters differ from testbench measurements");
            $fclose(trace_file);
            if (pipeline_file) $fclose(pipeline_file);
            state_file = $fopen(state_path, "w");
            if (!state_file) $fatal(1, "Cannot open state file");
            $fdisplay(state_file, "METRICS %0d %0d %0d %0d",
                cycles, committed, data_stalls, branch_flushes);
            for (i = 0; i < 48; i = i + 1)
                $fdisplay(state_file, "REG %0d %08x", i, dut.rf.regs[i]);
            for (i = 0; i < 1024; i = i + 1)
                $fdisplay(state_file, "MEM %0d %08x", i, dut.dmem.words[i]);
            $fclose(state_file);
            $display("HALTED cycles=%0d committed=%0d stalls=%0d redirects=%0d",
                cycles, committed, data_stalls, branch_flushes);
            // HALT is sticky: no extra instructions retire while clocking continues.
            repeat (3) begin
                @(negedge clk);
                if (!halted || retire_valid) $fatal(1, "HALT did not remain quiescent");
            end
            $finish;
        end
    end
`ifdef PERFORMANCE
`include "isa.vh"
`include "performance_scalar.vh"
`endif
endmodule
