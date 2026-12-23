`ifndef ECE447_ISA_VH
`define ECE447_ISA_VH
`define OP_NOP    6'd0
`define OP_ADD    6'd1
`define OP_SUB    6'd2
`define OP_AND    6'd3
`define OP_OR     6'd4
`define OP_SLL    6'd5
`define OP_SRL    6'd6
`define OP_SRA    6'd7
`define OP_ADDI   6'd8
`define OP_MUL    6'd9
`define OP_LOAD   6'd10
`define OP_STORE  6'd11
`define OP_BEQ    6'd12
`define OP_BGEZ   6'd13
`define OP_J      6'd14
`define OP_HALT   6'd15
`define OP_FADD   6'd16
`define OP_FMUL   6'd17
`define OP_FLOAD  6'd18
`define OP_FSTORE 6'd19
`endif
