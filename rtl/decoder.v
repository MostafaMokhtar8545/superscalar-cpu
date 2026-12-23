`include "isa.vh"

// Unified register tags: r0..r31 = 0..31; f0..f15 = 32..47.
module decoder (
    input wire [31:0] instruction,
    output reg [5:0] op, src_a, src_b, destination,
    output reg use_a, use_b, reg_write, mem_read, mem_write,
    output reg [31:0] immediate,
    output reg illegal
);
    wire [4:0] rd = instruction[25:21];
    wire [4:0] ra = instruction[20:16];
    wire [4:0] rb = instruction[15:11];
    always @* begin
        op = instruction[31:26];
        src_a = {1'b0, ra};
        src_b = {1'b0, rb};
        destination = {1'b0, rd};
        use_a = 0; use_b = 0; reg_write = 0;
        mem_read = 0; mem_write = 0; illegal = 0;
        immediate = {{16{instruction[15]}}, instruction[15:0]};
        case (op)
            `OP_NOP, `OP_HALT: begin end
            `OP_ADD, `OP_SUB, `OP_AND, `OP_OR,
            `OP_SLL, `OP_SRL, `OP_SRA, `OP_MUL: begin
                use_a = 1; use_b = 1; reg_write = 1;
            end
            `OP_ADDI: begin use_a = 1; reg_write = 1; end
            `OP_LOAD, `OP_FLOAD: begin
                use_a = 1; reg_write = 1; mem_read = 1;
                if (op == `OP_FLOAD) begin
                    destination = {1'b1, rd};
                    illegal = rd[4];
                end
            end
            `OP_STORE, `OP_FSTORE: begin
                use_a = 1; use_b = 1; mem_write = 1;
                src_b = {(op == `OP_FSTORE), rd};
                if (op == `OP_FSTORE) illegal = rd[4];
            end
            `OP_BEQ: begin
                use_a = 1; use_b = 1;
                src_a = {1'b0, rd}; src_b = {1'b0, ra};
            end
            `OP_BGEZ: begin use_a = 1; src_a = {1'b0, rd}; end
            `OP_J: immediate = {{6{instruction[25]}}, instruction[25:0]};
            `OP_FADD, `OP_FMUL: begin
                use_a = 1; use_b = 1; reg_write = 1;
                src_a = {1'b1, ra}; src_b = {1'b1, rb};
                destination = {1'b1, rd};
                illegal = rd[4] | ra[4] | rb[4];
            end
            default: illegal = 1;
        endcase
        // Writes to integer r0 have no architectural effect.
        if (destination == 0) reg_write = 0;
    end
endmodule
