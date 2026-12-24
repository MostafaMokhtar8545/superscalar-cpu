module hazard_unit (
    input wire decode_valid, execute_valid, execute_load,
    input wire [5:0] decode_a, decode_b, execute_destination,
    input wire decode_use_a, decode_use_b,
    output wire stall
);
    assign stall = decode_valid && execute_valid && execute_load &&
        execute_destination != 0 &&
        ((decode_use_a && decode_a == execute_destination) ||
         (decode_use_b && decode_b == execute_destination));
endmodule
