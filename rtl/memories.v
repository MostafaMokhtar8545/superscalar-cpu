// Simulation memory models. Addresses are byte addresses; words are 32 bits.
module instruction_memory #(parameter WORDS = 1024) (
    input wire [31:0] address,
    output wire [31:0] instruction
);
    reg [31:0] words [0:WORDS-1];
    integer i;
    initial for (i = 0; i < WORDS; i = i + 1) words[i] = 0;
    assign instruction = (address[1:0] == 0 && address[31:2] < WORDS)
        ? words[address[31:2]] : 32'hfc000000; // Illegal opcode outside memory.
endmodule

module data_memory #(parameter WORDS = 1024) (
    input wire clk, write_enable,
    input wire [31:0] address, write_data,
    output wire [31:0] read_data
);
    reg [31:0] words [0:WORDS-1];
    integer i;
    initial for (i = 0; i < WORDS; i = i + 1) words[i] = 0;
    assign read_data = (address[1:0] == 0 && address[31:2] < WORDS)
        ? words[address[31:2]] : 32'b0;
    always @(posedge clk)
        if (write_enable && address[1:0] == 0 && address[31:2] < WORDS)
            words[address[31:2]] <= write_data;
endmodule
