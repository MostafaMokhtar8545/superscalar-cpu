    reg [3:0] perf_occupied;
    reg perf_conditional, perf_jump, perf_draining;
    integer perf_i, perf_p, perf_index;
    always @* begin
        perf_occupied = dut.unit_busy;
        perf_conditional = 0; perf_jump = 0; perf_draining = 0; perf_index = 0;
        for (perf_i = 0; perf_i < SLOTS; perf_i = perf_i + 1)
            if (dut.slot_valid[perf_i] && dut.slot_halt[perf_i]) perf_draining = 1;
        for (perf_p = 0; perf_p < 2; perf_p = perf_p + 1) begin
            if (issue_valid[perf_p]) perf_occupied[dut.assigned_unit[perf_p]] = 1;
            if (completion_valid[perf_p]) begin
                perf_index = dut.completion_index[perf_p];
                if (dut.slot_taken[perf_index]) begin
                    if (dut.slot_instruction[perf_index][31:26] == `OP_J) perf_jump = 1;
                    else perf_conditional = 1;
                end
            end
        end
    end
    performance_monitor performance (
        .clk(clk), .reset(reset), .halted(halted), .faulted(faulted),
        .core_cycles(cycles), .core_committed(completed),
        .issue_count({1'b0,issue_valid[0]} + {1'b0,issue_valid[1]}), .occupied_units(perf_occupied),
        .data_block(dut.queue_count > 0 && !dut.control_pending && (dut.raw_block[0] || dut.waw_block[0])),
        .resource_block(dut.queue_count > 0 && !dut.control_pending && dut.resource_block[0]),
        .capacity_block(dut.queue_count > 0 && dut.free_slot[0] < 0),
        .control_block(dut.control_pending), .draining(perf_draining),
        .conditional_redirect(perf_conditional), .jump_redirect(perf_jump)
    );
