`timescale 1ns/1ps
// Simulation-only observations. Compiled only by the performance workflow.
module performance_monitor (
    input wire clk, reset, halted, faulted,
    input wire [63:0] core_cycles, core_committed,
    input wire [1:0] issue_count,
    input wire [3:0] occupied_units,
    input wire data_block, resource_block, capacity_block, control_block, draining,
    input wire conditional_redirect, jump_redirect
);
    string state_path, output_path;
    integer output_file, u;
    integer observed_cycles = 0, issued = 0, issue_cycles = 0, single_cycles = 0, dual_cycles = 0;
    integer idle_data = 0, idle_resource = 0, idle_capacity = 0, idle_control = 0;
    integer idle_conditional = 0, idle_jump = 0, idle_drain = 0, idle_frontend = 0;
    integer mispredictions = 0, jumps = 0;
    integer busy [0:3];
    reg recovering_conditional = 0, recovering_jump = 0;
    initial begin
        if (!$value$plusargs("STATE=%s", state_path)) $fatal(1, "Performance monitor needs +STATE");
        output_path = {state_path, ".performance.csv"};
        for (u = 0; u < 4; u = u + 1) busy[u] = 0;
    end
    always @(posedge clk) begin
        if (reset) begin
            observed_cycles = 0; issued = 0; issue_cycles = 0; single_cycles = 0; dual_cycles = 0;
            idle_data = 0; idle_resource = 0; idle_capacity = 0; idle_control = 0;
            idle_conditional = 0; idle_jump = 0; idle_drain = 0; idle_frontend = 0;
            mispredictions = 0; jumps = 0;
            recovering_conditional = 0; recovering_jump = 0;
            for (u = 0; u < 4; u = u + 1) busy[u] = 0;
        end else if (!halted && !faulted) begin
            observed_cycles = observed_cycles + 1;
            issued = issued + issue_count;
            for (u = 0; u < 4; u = u + 1)
                if (occupied_units[u]) busy[u] = busy[u] + 1;
            if (issue_count != 0) begin
                issue_cycles = issue_cycles + 1;
                if (issue_count == 1) single_cycles = single_cycles + 1;
                if (issue_count == 2) dual_cycles = dual_cycles + 1;
                recovering_conditional = 0; recovering_jump = 0;
            end else begin
                // Exclusive attribution of cycles with no execution issue.
                // Recovery ends at the first issue on the redirected path.
                if (recovering_conditional) idle_conditional = idle_conditional + 1;
                else if (recovering_jump) idle_jump = idle_jump + 1;
                else if (resource_block) idle_resource = idle_resource + 1;
                else if (data_block) idle_data = idle_data + 1;
                else if (capacity_block) idle_capacity = idle_capacity + 1;
                else if (draining) idle_drain = idle_drain + 1;
                else if (control_block) idle_control = idle_control + 1;
                else idle_frontend = idle_frontend + 1;
            end
            if (conditional_redirect) begin
                mispredictions = mispredictions + 1;
                recovering_conditional = 1; recovering_jump = 0;
            end else if (jump_redirect) begin
                jumps = jumps + 1;
                recovering_jump = 1; recovering_conditional = 0;
            end
        end
    end
    final begin
        output_file = $fopen(output_path, "w");
        if (output_file) begin
            $fdisplay(output_file, "metric,value");
            $fdisplay(output_file, "cycles,%0d", observed_cycles);
            $fdisplay(output_file, "core_cycles,%0d", core_cycles);
            $fdisplay(output_file, "committed,%0d", core_committed);
            $fdisplay(output_file, "issued,%0d", issued);
            $fdisplay(output_file, "issue_cycles,%0d", issue_cycles);
            $fdisplay(output_file, "single_issue_cycles,%0d", single_cycles);
            $fdisplay(output_file, "dual_issue_cycles,%0d", dual_cycles);
            $fdisplay(output_file, "idle_data_cycles,%0d", idle_data);
            $fdisplay(output_file, "idle_unit_resource_cycles,%0d", idle_resource);
            $fdisplay(output_file, "idle_capacity_cycles,%0d", idle_capacity);
            $fdisplay(output_file, "idle_conditional_recovery_cycles,%0d", idle_conditional);
            $fdisplay(output_file, "idle_jump_recovery_cycles,%0d", idle_jump);
            $fdisplay(output_file, "idle_control_cycles,%0d", idle_control);
            $fdisplay(output_file, "idle_drain_cycles,%0d", idle_drain);
            $fdisplay(output_file, "idle_frontend_cycles,%0d", idle_frontend);
            $fdisplay(output_file, "branch_mispredictions,%0d", mispredictions);
            $fdisplay(output_file, "jump_redirects,%0d", jumps);
            $fdisplay(output_file, "int0_busy_cycles,%0d", busy[0]);
            $fdisplay(output_file, "int1_busy_cycles,%0d", busy[1]);
            $fdisplay(output_file, "fp_busy_cycles,%0d", busy[2]);
            $fdisplay(output_file, "lsu_busy_cycles,%0d", busy[3]);
            $fclose(output_file);
        end
    end
endmodule
