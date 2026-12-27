`timescale 1ns/1ps
// Small integration check: all three POLICY values select executable cores.
module tb_policy_select;
    parameter POLICY = 0;
    reg clk = 0, reset = 1;
    always #5 clk = ~clk;
    wire halted, faulted;
    wire [63:0] cycles, completed, committed;
    wire [1:0] dispatch_valid, issue_valid, completion_valid, commit_valid;
    wire [31:0] r1, r2;
    processor_core #(.POLICY(POLICY)) dut (
        .clk(clk), .reset(reset), .halted(halted), .faulted(faulted), .cycles(cycles),
        .completed(completed), .committed(committed), .dispatch_valid(dispatch_valid),
        .issue_valid(issue_valid), .completion_valid(completion_valid), .commit_valid(commit_valid));
    generate if (POLICY == 2) begin: c
        initial begin
            #1;
            dut.policy_c.core.imem.words[0] = 32'h20200007;
            dut.policy_c.core.imem.words[1] = 32'h20400009;
            dut.policy_c.core.imem.words[2] = 32'h3c000000;
        end
        assign r1 = dut.policy_c.core.physical_value[dut.policy_c.core.committed_map[1]];
        assign r2 = dut.policy_c.core.physical_value[dut.policy_c.core.committed_map[2]];
    end else begin: ab
        initial begin
            #1;
            dut.policy_ab.core.imem.words[0] = 32'h20200007;
            dut.policy_ab.core.imem.words[1] = 32'h20400009;
            dut.policy_ab.core.imem.words[2] = 32'h3c000000;
        end
        assign r1 = dut.policy_ab.core.rf.regs[1];
        assign r2 = dut.policy_ab.core.rf.regs[2];
    end endgenerate
    initial begin repeat (2) @(negedge clk); reset = 0; end
    always @(posedge clk) if (!reset) begin
        #1;
        if (faulted || cycles > 100) $fatal(1, "Policy selector failed");
        if (halted) begin
            if (r1 != 7 || r2 != 9 || committed != 3) $fatal(1, "Policy selector state mismatch");
            $display("PASS policy selector %0d", POLICY); $finish;
        end
    end
endmodule
