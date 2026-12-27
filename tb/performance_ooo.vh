    reg [3:0] perf_occupied;
    reg perf_data, perf_resource, perf_conditional, perf_jump, perf_draining;
    reg perf_older_memory, perf_blocked_unit;
    integer perf_i, perf_j, perf_p, perf_index, perf_free;
    always @* begin
        perf_occupied = dut.unit_busy;
        perf_data = 0; perf_resource = 0; perf_conditional = 0; perf_jump = 0;
        perf_draining = 0; perf_free = 0; perf_index = 0;
        perf_older_memory = 0; perf_blocked_unit = 0;
        for (perf_i = 0; perf_i < PHYS_REGS; perf_i = perf_i + 1)
            if (dut.physical_free[perf_i]) perf_free = perf_free + 1;
        for (perf_i = 0; perf_i < ROB_SIZE; perf_i = perf_i + 1) if (dut.rob_valid[perf_i]) begin
            if (dut.rob_halt[perf_i]) perf_draining = 1;
            if (!dut.rob_issued[perf_i]) begin
                if (!dut.source_ready[perf_i]) perf_data = 1;
                else begin
                    perf_older_memory = 0; perf_blocked_unit = 0;
                    if (dut.rob_op[perf_i] == `OP_FADD || dut.rob_op[perf_i] == `OP_FMUL)
                        perf_blocked_unit = dut.unit_busy[2];
                    else if (dut.rob_load[perf_i] || dut.rob_store[perf_i]) begin
                        for (perf_j = 0; perf_j < ROB_SIZE; perf_j = perf_j + 1)
                            if (dut.rob_valid[perf_j] && (dut.rob_load[perf_j] || dut.rob_store[perf_j]) &&
                                dut.rob_sequence[perf_j] < dut.rob_sequence[perf_i]) perf_older_memory = 1;
                        perf_blocked_unit = dut.unit_busy[3] || perf_older_memory;
                    end else perf_blocked_unit = dut.unit_busy[0] && dut.unit_busy[1];
                    if (perf_blocked_unit) perf_resource = 1;
                end
            end
        end
        for (perf_p = 0; perf_p < 2; perf_p = perf_p + 1) begin
            if (issue_valid[perf_p]) perf_occupied[dut.assigned_unit[perf_p]] = 1;
            if (commit_valid[perf_p]) begin
                perf_index = dut.commit_index[perf_p];
                if (dut.rob_taken[perf_index]) begin
                    if (dut.rob_op[perf_index] == `OP_J) perf_jump = 1;
                    else perf_conditional = 1;
                end
            end
        end
    end
    performance_monitor performance (
        .clk(clk), .reset(reset), .halted(halted), .faulted(faulted),
        .core_cycles(cycles), .core_committed(committed),
        .issue_count({1'b0,issue_valid[0]} + {1'b0,issue_valid[1]}), .occupied_units(perf_occupied),
        .data_block(perf_data), .resource_block(perf_resource),
        .capacity_block(dut.queue_count > 0 && (dut.rob_count == ROB_SIZE || perf_free == 0)),
        .control_block(dut.control_pending), .draining(perf_draining),
        .conditional_redirect(perf_conditional), .jump_redirect(perf_jump)
    );
