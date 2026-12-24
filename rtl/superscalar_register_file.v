// Four operand reads and two independent architectural write-back ports.
module superscalar_register_file (
    input wire clk, reset,
    input wire [5:0] read_address [0:3],
    output wire [31:0] read_value [0:3],
    input wire [1:0] write_enable,
    input wire [5:0] write_address [0:1],
    input wire [31:0] write_value [0:1]
);
    reg [31:0] regs [0:47];
    integer i;
    genvar p;
    generate for (p = 0; p < 4; p = p + 1) begin: reads
        assign read_value[p] = (read_address[p] == 0 || read_address[p] > 47) ? 0 :
            (write_enable[1] && write_address[1] == read_address[p]) ? write_value[1] :
            (write_enable[0] && write_address[0] == read_address[p]) ? write_value[0] :
            regs[read_address[p]];
    end endgenerate
    always @(posedge clk) begin
        if (reset) begin
            for (i = 0; i < 48; i = i + 1) regs[i] <= 0;
        end else begin
            for (i = 0; i < 2; i = i + 1)
                if (write_enable[i] && write_address[i] != 0 && write_address[i] < 48)
                    regs[write_address[i]] <= write_value[i];
        end
    end
endmodule
