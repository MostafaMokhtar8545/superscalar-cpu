// Unified project entry point. The earlier A/B implementations stay unchanged.
module processor_core #(
    parameter POLICY = 0, MEMORY_WORDS = 1024, QUEUE_DEPTH = 8, SLOTS = 8,
    parameter ROB_SIZE = 16, PHYS_REGS = 64,
    parameter MUL_LATENCY = 3, FADD_LATENCY = 3, FMUL_LATENCY = 5, LSU_LATENCY = 2
) (
    input wire clk, reset,
    output wire halted, faulted,
    output wire [63:0] cycles, completed, committed,
    output wire [1:0] dispatch_valid, issue_valid, completion_valid, commit_valid
);
    generate if (POLICY == 2) begin: policy_c
        ooo_core #(.MEMORY_WORDS(MEMORY_WORDS), .QUEUE_DEPTH(QUEUE_DEPTH),
            .ROB_SIZE(ROB_SIZE), .PHYS_REGS(PHYS_REGS), .MUL_LATENCY(MUL_LATENCY),
            .FADD_LATENCY(FADD_LATENCY), .FMUL_LATENCY(FMUL_LATENCY), .LSU_LATENCY(LSU_LATENCY)) core (
            .clk(clk), .reset(reset), .halted(halted), .faulted(faulted), .cycles(cycles),
            .completed(completed), .committed(committed), .dispatch_valid(dispatch_valid),
            .issue_valid(issue_valid), .completion_valid(completion_valid), .commit_valid(commit_valid));
    end else begin: policy_ab
`ifndef SYNTHESIS
        initial if (POLICY != 0 && POLICY != 1) $fatal(1, "POLICY must be 0 (A), 1 (B), or 2 (C)");
`endif
        superscalar_core #(.POLICY(POLICY), .MEMORY_WORDS(MEMORY_WORDS), .QUEUE_DEPTH(QUEUE_DEPTH),
            .SLOTS(SLOTS), .MUL_LATENCY(MUL_LATENCY), .FADD_LATENCY(FADD_LATENCY),
            .FMUL_LATENCY(FMUL_LATENCY), .LSU_LATENCY(LSU_LATENCY)) core (
            .clk(clk), .reset(reset), .halted(halted), .faulted(faulted),
            .cycles(cycles), .completed(completed), .issue_valid(issue_valid), .completion_valid(completion_valid));
        assign committed = completed;
        assign commit_valid = completion_valid;
        assign dispatch_valid = issue_valid;
    end endgenerate
endmodule
