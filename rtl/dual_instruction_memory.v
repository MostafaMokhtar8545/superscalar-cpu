// One instruction bank with two combinational read ports (behavioral model).
module dual_instruction_memory #(parameter WORDS = 1024) (
    input wire [31:0] address,
    output wire [31:0] instruction0, instruction1
);
    reg [31:0] words [0:WORDS-1];
    wire [31:0] address1 = address + 4;
    integer i;
    initial for (i = 0; i < WORDS; i = i + 1) words[i] = 0;
    assign instruction0 = (address[1:0] == 0 && address[31:2] < WORDS)
        ? words[address[31:2]] : 32'hfc000000;
    assign instruction1 = (address1[1:0] == 0 && address1[31:2] < WORDS)
        ? words[address1[31:2]] : 32'hfc000000;
endmodule
