// Pair dependencies are detected even when operand capture makes WAR safe.
module dual_issue_checks (
    input wire write0, write1, use_a0, use_b0, use_a1, use_b1,
    input wire [5:0] dest0, dest1, a0, b0, a1, b1,
    output wire raw, war, waw
);
    assign raw = write0 && dest0 != 0 &&
        ((use_a1 && a1 == dest0) || (use_b1 && b1 == dest0));
    assign war = write1 && dest1 != 0 &&
        ((use_a0 && a0 == dest1) || (use_b0 && b0 == dest1));
    assign waw = write0 && write1 && dest0 != 0 && dest0 == dest1;
endmodule
