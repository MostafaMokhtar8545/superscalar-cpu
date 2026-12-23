`include "isa.vh"
module integer_alu (
    input wire [5:0] op,
    input wire [31:0] a, b, immediate,
    output reg [31:0] result
);
    always @* begin
        case (op)
            `OP_ADD: result = a + b;
            `OP_SUB: result = a - b;
            `OP_AND: result = a & b;
            `OP_OR: result = a | b;
            `OP_SLL: result = a << b[4:0];
            `OP_SRL: result = a >> b[4:0];
            `OP_SRA: result = $signed(a) >>> b[4:0];
            `OP_MUL: result = a * b;
            `OP_ADDI, `OP_LOAD, `OP_STORE, `OP_FLOAD, `OP_FSTORE:
                result = a + immediate;
            default: result = 0;
        endcase
    end
endmodule
