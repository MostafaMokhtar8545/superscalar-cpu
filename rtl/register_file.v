module register_file (
    input wire clk, reset,
    input wire [5:0] read_a, read_b,
    output wire [31:0] value_a, value_b,
    input wire write_enable,
    input wire [5:0] write_address,
    input wire [31:0] write_value
);
    reg [31:0] regs [0:47];
    integer i;
    // WB-to-ID bypass defines reads during a simultaneous write.
    assign value_a = (read_a == 0 || read_a > 47) ? 32'b0 :
        (write_enable && write_address == read_a) ? write_value : regs[read_a];
    assign value_b = (read_b == 0 || read_b > 47) ? 32'b0 :
        (write_enable && write_address == read_b) ? write_value : regs[read_b];
    always @(posedge clk) begin
        if (reset) begin
            for (i = 0; i < 48; i = i + 1) regs[i] <= 0;
        end else if (write_enable && write_address != 0 && write_address < 48)
            regs[write_address] <= write_value;
    end
endmodule
