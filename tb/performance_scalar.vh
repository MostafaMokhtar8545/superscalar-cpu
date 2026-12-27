    reg perf_previous_load_stall = 0;
    always @(posedge clk) begin
        if (reset) perf_previous_load_stall <= 0;
        else if (!halted && !faulted)
            perf_previous_load_stall <= dut.stall && !dut.branch_taken && !dut.execute_halt && !dut.execute_fault;
    end
    // Scalar issue is entry into EX; memory addresses also use the integer ALU.
    wire [3:0] perf_occupied = {
        dut.exmem_valid && (dut.exmem_load || dut.exmem_store),
        dut.idex_valid && dut.is_fp,
        1'b0,
        dut.idex_valid && !dut.is_fp
    };
    performance_monitor performance (
        .clk(clk), .reset(reset), .halted(halted), .faulted(faulted),
        .core_cycles(cycles), .core_committed(committed),
        .issue_count({1'b0, dut.idex_valid}), .occupied_units(perf_occupied),
        .data_block(perf_previous_load_stall), .resource_block(1'b0), .capacity_block(1'b0),
        .control_block(1'b0), .draining(dut.fetch_stopped),
        .conditional_redirect(dut.branch_taken && (dut.idex_op == `OP_BEQ || dut.idex_op == `OP_BGEZ)),
        .jump_redirect(dut.branch_taken && dut.idex_op == `OP_J)
    );
