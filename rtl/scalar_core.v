`include "isa.vh"

// Single-issue IF/ID/EX/MEM/WB reference implementation for Milestone 1.
module scalar_core #(parameter MEMORY_WORDS = 1024) (
    input wire clk, reset,
    output reg halted, faulted,
    output wire retire_valid,
    output wire [31:0] retire_pc, retire_instruction,
    output wire retire_reg_write,
    output wire [5:0] retire_destination,
    output wire [31:0] retire_value,
    output wire retire_mem_write,
    output wire [31:0] retire_address, retire_store_value,
    output reg [63:0] cycles, committed, data_stalls, branch_flushes
);
    reg [31:0] pc;
    reg fetch_stopped;
    wire [31:0] fetched_instruction;
    instruction_memory #(.WORDS(MEMORY_WORDS)) imem (
        .address(pc), .instruction(fetched_instruction));

    reg ifid_valid;
    reg [31:0] ifid_pc, ifid_instruction;
    wire [5:0] dec_op, dec_a, dec_b, dec_dest;
    wire dec_use_a, dec_use_b, dec_write, dec_load, dec_store, dec_illegal;
    wire [31:0] dec_immediate, register_a, register_b;
    decoder decode (
        .instruction(ifid_instruction), .op(dec_op), .src_a(dec_a), .src_b(dec_b),
        .destination(dec_dest), .use_a(dec_use_a), .use_b(dec_use_b),
        .reg_write(dec_write), .mem_read(dec_load), .mem_write(dec_store),
        .immediate(dec_immediate), .illegal(dec_illegal));

    reg idex_valid, idex_write, idex_load, idex_store, idex_illegal;
    reg [5:0] idex_op, idex_a, idex_b, idex_dest;
    reg [31:0] idex_pc, idex_instruction, idex_value_a, idex_value_b, idex_immediate;
    reg exmem_valid, exmem_write, exmem_load, exmem_store, exmem_halt;
    reg [5:0] exmem_dest;
    reg [31:0] exmem_pc, exmem_instruction, exmem_result, exmem_store_value;
    reg memwb_valid, memwb_write, memwb_store, memwb_halt;
    reg [5:0] memwb_dest;
    reg [31:0] memwb_pc, memwb_instruction, memwb_value, memwb_address, memwb_store_value;

    wire active = !halted && !faulted;
    register_file rf (
        .clk(clk), .reset(reset), .read_a(dec_a), .read_b(dec_b),
        .value_a(register_a), .value_b(register_b),
        .write_enable(active && memwb_valid && memwb_write),
        .write_address(memwb_dest), .write_value(memwb_value));

    wire stall;
    hazard_unit hazards (
        .decode_valid(ifid_valid), .execute_valid(idex_valid),
        .execute_load(idex_load && idex_write),
        .decode_a(dec_a), .decode_b(dec_b), .execute_destination(idex_dest),
        .decode_use_a(dec_use_a), .decode_use_b(dec_use_b), .stall(stall));

    wire [31:0] execute_a, execute_b, integer_result, fp_result;
    forwarding_unit forward_a (
        .source(idex_a), .original_value(idex_value_a),
        .memory_valid(exmem_valid), .memory_write(exmem_write), .memory_load(exmem_load),
        .memory_destination(exmem_dest), .memory_value(exmem_result),
        .wb_valid(memwb_valid), .wb_write(memwb_write),
        .wb_destination(memwb_dest), .wb_value(memwb_value), .value(execute_a));
    forwarding_unit forward_b (
        .source(idex_b), .original_value(idex_value_b),
        .memory_valid(exmem_valid), .memory_write(exmem_write), .memory_load(exmem_load),
        .memory_destination(exmem_dest), .memory_value(exmem_result),
        .wb_valid(memwb_valid), .wb_write(memwb_write),
        .wb_destination(memwb_dest), .wb_value(memwb_value), .value(execute_b));
    integer_alu int_alu (.op(idex_op), .a(execute_a), .b(execute_b),
        .immediate(idex_immediate), .result(integer_result));
    wire fp_invalid;
    wire is_fp = idex_op == `OP_FADD || idex_op == `OP_FMUL;
    fp_alu floating_alu (.multiply(idex_op == `OP_FMUL), .a(execute_a),
        .b(execute_b), .result(fp_result), .invalid_input(fp_invalid));
    wire [31:0] execute_result = is_fp ? fp_result : integer_result;
    wire branch_taken = idex_valid && (
        (idex_op == `OP_BEQ && execute_a == execute_b) ||
        (idex_op == `OP_BGEZ && !execute_a[31]) || idex_op == `OP_J);
    wire execute_halt = idex_valid && idex_op == `OP_HALT;
    wire [31:0] branch_target = idex_pc + 32'd4 + (idex_immediate << 2);
    wire invalid_address = (idex_load || idex_store) &&
        (execute_result[1:0] != 0 || execute_result[31:2] >= MEMORY_WORDS);
    wire execute_fault = idex_valid &&
        (idex_illegal || invalid_address || (is_fp && fp_invalid));

    wire [31:0] memory_value;
    data_memory #(.WORDS(MEMORY_WORDS)) dmem (
        .clk(clk), .write_enable(!reset && active && exmem_valid && exmem_store),
        .address(exmem_result), .write_data(exmem_store_value), .read_data(memory_value));

    assign retire_valid = active && !reset && memwb_valid;
    assign retire_pc = memwb_pc;
    assign retire_instruction = memwb_instruction;
    assign retire_reg_write = memwb_write;
    assign retire_destination = memwb_dest;
    assign retire_value = memwb_value;
    assign retire_mem_write = memwb_store;
    assign retire_address = memwb_address;
    assign retire_store_value = memwb_store_value;

    always @(posedge clk) begin
        if (reset) begin
            pc <= 0; fetch_stopped <= 0; halted <= 0; faulted <= 0;
            ifid_valid <= 0; idex_valid <= 0; exmem_valid <= 0; memwb_valid <= 0;
            ifid_pc <= 0; ifid_instruction <= 0;
            idex_pc <= 0; idex_instruction <= 0; idex_op <= `OP_NOP;
            idex_a <= 0; idex_b <= 0; idex_dest <= 0;
            idex_value_a <= 0; idex_value_b <= 0; idex_immediate <= 0;
            idex_write <= 0; idex_load <= 0; idex_store <= 0; idex_illegal <= 0;
            exmem_pc <= 0; exmem_instruction <= 0; exmem_result <= 0;
            exmem_store_value <= 0; exmem_dest <= 0;
            exmem_write <= 0; exmem_load <= 0; exmem_store <= 0; exmem_halt <= 0;
            memwb_pc <= 0; memwb_instruction <= 0; memwb_value <= 0;
            memwb_address <= 0; memwb_store_value <= 0; memwb_dest <= 0;
            memwb_write <= 0; memwb_store <= 0; memwb_halt <= 0;
            cycles <= 0; committed <= 0; data_stalls <= 0; branch_flushes <= 0;
        end else if (active) begin
            cycles <= cycles + 1;
            if (memwb_valid) begin
                committed <= committed + 1;
                if (memwb_halt) halted <= 1;
            end
            if (execute_fault) faulted <= 1;

            // MEM -> WB and EX -> MEM always advance, including during an ID stall.
            memwb_valid <= exmem_valid;
            memwb_pc <= exmem_pc; memwb_instruction <= exmem_instruction;
            memwb_write <= exmem_write; memwb_dest <= exmem_dest;
            memwb_value <= exmem_load ? memory_value : exmem_result;
            memwb_store <= exmem_store; memwb_address <= exmem_result;
            memwb_store_value <= exmem_store_value; memwb_halt <= exmem_halt;
            exmem_valid <= idex_valid && !execute_fault;
            exmem_pc <= idex_pc; exmem_instruction <= idex_instruction;
            exmem_write <= idex_write; exmem_dest <= idex_dest;
            exmem_result <= execute_result; exmem_store_value <= execute_b;
            exmem_load <= idex_load; exmem_store <= idex_store;
            exmem_halt <= execute_halt;

            // Redirect/HALT wins over stall: both younger instructions are discarded.
            if (branch_taken || execute_halt || execute_fault) begin
                ifid_valid <= 0; idex_valid <= 0;
                if (branch_taken) begin
                    pc <= branch_target;
                    branch_flushes <= branch_flushes + 1;
                end
                if (execute_halt || execute_fault) fetch_stopped <= 1;
            end else if (stall) begin
                idex_valid <= 0;
                data_stalls <= data_stalls + 1;
            end else begin
                idex_valid <= ifid_valid;
                idex_pc <= ifid_pc; idex_instruction <= ifid_instruction;
                idex_op <= dec_op; idex_a <= dec_a; idex_b <= dec_b;
                idex_dest <= dec_dest; idex_value_a <= register_a; idex_value_b <= register_b;
                idex_immediate <= dec_immediate;
                idex_write <= dec_write; idex_load <= dec_load; idex_store <= dec_store;
                idex_illegal <= dec_illegal;
                ifid_valid <= !fetch_stopped;
                if (!fetch_stopped) begin
                    ifid_pc <= pc; ifid_instruction <= fetched_instruction;
                    pc <= pc + 4;
                end
            end
        end
    end
endmodule
