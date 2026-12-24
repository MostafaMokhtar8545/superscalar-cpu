module forwarding_unit (
    input wire [5:0] source,
    input wire [31:0] original_value,
    input wire memory_valid, memory_write, memory_load,
    input wire [5:0] memory_destination,
    input wire [31:0] memory_value,
    input wire wb_valid, wb_write,
    input wire [5:0] wb_destination,
    input wire [31:0] wb_value,
    output wire [31:0] value
);
    // Newest producer wins. A MEM-stage load has no EX-forwardable result.
    assign value = (source == 0) ? 32'b0 :
        (memory_valid && memory_write && !memory_load &&
         memory_destination == source) ? memory_value :
        (wb_valid && wb_write && wb_destination == source) ? wb_value : original_value;
endmodule
