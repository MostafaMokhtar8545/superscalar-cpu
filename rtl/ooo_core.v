`include "isa.vh"

// Policy C. In-order rename, oldest-ready issue, out-of-order physical completion,
// in-order architectural commit. Waiting instructions share the ROB storage.
module ooo_core #(
    parameter MEMORY_WORDS = 1024, QUEUE_DEPTH = 8, ROB_SIZE = 16, PHYS_REGS = 64,
    parameter MUL_LATENCY = 3, FADD_LATENCY = 3, FMUL_LATENCY = 5, LSU_LATENCY = 2
) (
    input wire clk, reset,
    output reg halted, faulted,
    output reg [63:0] cycles, completed, committed,
    output wire [1:0] dispatch_valid, issue_valid, completion_valid, commit_valid
);
    wire active = !reset && !halted && !faulted;
    reg [31:0] fetch_pc, next_sequence;
    reg [31:0] queue_pc [0:QUEUE_DEPTH-1], queue_instruction [0:QUEUE_DEPTH-1];
    integer queue_count, rob_head, rob_tail, rob_count;
    wire [31:0] fetched0, fetched1;
    dual_instruction_memory #(.WORDS(MEMORY_WORDS)) imem (
        .address(fetch_pc), .instruction0(fetched0), .instruction1(fetched1));

    // One shared physical bank; architectural tags 0..31 integer, 32..47 FP.
    // Initial architectural mappings own P0..P47; P0 is permanently zero.
    reg [31:0] physical_value [0:PHYS_REGS-1];
    reg physical_ready [0:PHYS_REGS-1], physical_free [0:PHYS_REGS-1];
    integer rat [0:47], committed_map [0:47];
    wire [5:0] dec_op [0:1], dec_a [0:1], dec_b [0:1], dec_dest [0:1];
    wire [1:0] dec_use_a, dec_use_b, dec_write, dec_load, dec_store, dec_illegal;
    wire [31:0] dec_immediate [0:1];
    wire [1:0] dec_control;
    wire [1:0] rename_write = dec_write & ~dec_illegal;
    genvar lane;
    generate for (lane = 0; lane < 2; lane = lane + 1) begin: decoders
        decoder decode (.instruction(queue_instruction[lane]), .op(dec_op[lane]),
            .src_a(dec_a[lane]), .src_b(dec_b[lane]), .destination(dec_dest[lane]),
            .use_a(dec_use_a[lane]), .use_b(dec_use_b[lane]), .reg_write(dec_write[lane]),
            .mem_read(dec_load[lane]), .mem_write(dec_store[lane]),
            .immediate(dec_immediate[lane]), .illegal(dec_illegal[lane]));
        assign dec_control[lane] = dec_illegal[lane] || dec_op[lane] == `OP_BEQ ||
            dec_op[lane] == `OP_BGEZ || dec_op[lane] == `OP_J || dec_op[lane] == `OP_HALT;
    end endgenerate

    reg rob_valid [0:ROB_SIZE-1], rob_issued [0:ROB_SIZE-1], rob_done [0:ROB_SIZE-1];
    reg rob_write [0:ROB_SIZE-1], rob_load [0:ROB_SIZE-1], rob_store [0:ROB_SIZE-1];
    reg rob_use_a [0:ROB_SIZE-1], rob_use_b [0:ROB_SIZE-1];
    reg rob_control [0:ROB_SIZE-1], rob_halt [0:ROB_SIZE-1], rob_fault [0:ROB_SIZE-1];
    reg rob_taken [0:ROB_SIZE-1];
    reg [5:0] rob_op [0:ROB_SIZE-1], rob_destination [0:ROB_SIZE-1];
    reg [31:0] rob_sequence [0:ROB_SIZE-1], rob_pc [0:ROB_SIZE-1], rob_instruction [0:ROB_SIZE-1];
    reg [31:0] rob_immediate [0:ROB_SIZE-1], rob_value [0:ROB_SIZE-1];
    reg [31:0] rob_address [0:ROB_SIZE-1], rob_store_value [0:ROB_SIZE-1], rob_target [0:ROB_SIZE-1];
    integer rob_source_a [0:ROB_SIZE-1], rob_source_b [0:ROB_SIZE-1];
    integer rob_new_phys [0:ROB_SIZE-1], rob_old_phys [0:ROB_SIZE-1];
    integer rob_remaining [0:ROB_SIZE-1], rob_unit [0:ROB_SIZE-1];
endmodule
