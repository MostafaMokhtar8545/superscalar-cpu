`include "isa.vh"

// POLICY=0: A, ordered issue/architectural completion.
// POLICY=1: B, ordered issue/ready-result architectural completion.
// No register renaming, out-of-order issue or speculative stores in Milestone 2.
module superscalar_core #(
    parameter POLICY = 0,
    parameter MEMORY_WORDS = 1024,
    parameter QUEUE_DEPTH = 8,
    parameter SLOTS = 8,
    parameter MUL_LATENCY = 3,
    parameter FADD_LATENCY = 3,
    parameter FMUL_LATENCY = 5,
    parameter LSU_LATENCY = 2
) (
    input wire clk, reset,
    output reg halted, faulted,
    output reg [63:0] cycles, completed,
    output wire [1:0] issue_valid, completion_valid
);
    localparam UNIT_INT0 = 0, UNIT_INT1 = 1, UNIT_FP = 2, UNIT_LSU = 3;
    // Elaboration-time contract; this block is omitted by synthesis tools.
`ifndef SYNTHESIS
    initial begin
        if (POLICY != 0 && POLICY != 1) $fatal(1, "Milestone 2 supports POLICY=0 or 1 only");
        if (QUEUE_DEPTH < 2 || SLOTS < 2 || MEMORY_WORDS < 1 || MUL_LATENCY < 1 ||
            FADD_LATENCY < 1 || FMUL_LATENCY < 1 || LSU_LATENCY < 1)
            $fatal(1, "Invalid superscalar size/latency parameter");
    end
`endif
    reg [31:0] fetch_pc, next_sequence;
    reg [31:0] queue_pc [0:QUEUE_DEPTH-1], queue_instruction [0:QUEUE_DEPTH-1];
    integer queue_count;
    wire [31:0] fetched0, fetched1;
    dual_instruction_memory #(.WORDS(MEMORY_WORDS)) imem (
        .address(fetch_pc), .instruction0(fetched0), .instruction1(fetched1));

    wire [5:0] op [0:1], src_a [0:1], src_b [0:1], destination [0:1];
    wire [1:0] use_a, use_b, reg_write, mem_read, mem_write, illegal;
    wire [31:0] immediate [0:1];
    genvar lane;
    generate for (lane = 0; lane < 2; lane = lane + 1) begin: decoders
        decoder decode (.instruction(queue_instruction[lane]), .op(op[lane]),
            .src_a(src_a[lane]), .src_b(src_b[lane]), .destination(destination[lane]),
            .use_a(use_a[lane]), .use_b(use_b[lane]), .reg_write(reg_write[lane]),
            .mem_read(mem_read[lane]), .mem_write(mem_write[lane]),
            .immediate(immediate[lane]), .illegal(illegal[lane]));
    end endgenerate

    // Issued instructions hold captured operands' result and a completion timer.
    // Ready results may wait here in A. This is not a rename/retirement ROB:
    // B directly updates architectural registers when a ready entry completes.
    reg slot_valid [0:SLOTS-1];
    reg [31:0] slot_sequence [0:SLOTS-1], slot_pc [0:SLOTS-1];
    reg [31:0] slot_instruction [0:SLOTS-1], slot_value [0:SLOTS-1];
    reg [31:0] slot_address [0:SLOTS-1], slot_store_value [0:SLOTS-1];
    reg [31:0] slot_target [0:SLOTS-1];
    reg [5:0] slot_destination [0:SLOTS-1];
    reg slot_write [0:SLOTS-1], slot_memory [0:SLOTS-1], slot_store [0:SLOTS-1];
    reg slot_control [0:SLOTS-1], slot_taken [0:SLOTS-1];
    reg slot_halt [0:SLOTS-1], slot_fault [0:SLOTS-1];
    integer slot_remaining [0:SLOTS-1], slot_unit [0:SLOTS-1];

    integer completion_index [0:1];
    reg [1:0] completion_mask;
    reg [1:0] writeback_enable;
    reg [5:0] writeback_destination [0:1];
    reg [31:0] writeback_value [0:1];
    reg redirect, halt_complete, fault_complete;
    reg [31:0] redirect_target;
    reg memory_write_enable;
    reg [31:0] memory_write_address, memory_write_value;
    reg [31:0] best_sequence;
    reg older_control_block;
    integer c, s, older;
    wire active = !reset && !halted && !faulted;
    assign completion_valid = completion_mask;
    // Up to two completion ports. A must wait for the oldest outstanding entry;
    // B chooses the oldest *ready* entries. Control always waits for older work.
    always @* begin
        completion_index[0] = -1; completion_index[1] = -1;
        completion_mask = 0; writeback_enable = 0;
        redirect = 0; redirect_target = 0; halt_complete = 0; fault_complete = 0;
        memory_write_enable = 0; memory_write_address = 0; memory_write_value = 0;
        best_sequence = 32'hffffffff; older_control_block = 0;
        for (c = 0; c < 2; c = c + 1) begin
            writeback_destination[c] = 0; writeback_value[c] = 0;
            best_sequence = 32'hffffffff;
            for (s = 0; s < SLOTS; s = s + 1) begin
                older_control_block = 0;
                if (slot_control[s] || slot_fault[s]) begin
                    for (older = 0; older < SLOTS; older = older + 1)
                        if (slot_valid[older] && slot_sequence[older] < slot_sequence[s] &&
                            !(c == 1 && older == completion_index[0])) older_control_block = 1;
                end
                if (slot_valid[s] && !(c == 1 && s == completion_index[0]) &&
                    slot_sequence[s] < best_sequence &&
                    (POLICY == 0 || (slot_remaining[s] == 0 && !older_control_block))) begin
                    completion_index[c] = s;
                    best_sequence = slot_sequence[s];
                end
            end
            if (completion_index[c] >= 0) begin
                if (slot_remaining[completion_index[c]] != 0 || !active ||
                    (c == 1 && completion_index[0] < 0)) completion_index[c] = -1;
            end
            if (completion_index[c] >= 0) begin
                completion_mask[c] = 1;
                writeback_enable[c] = slot_write[completion_index[c]] && !slot_fault[completion_index[c]];
                writeback_destination[c] = slot_destination[completion_index[c]];
                writeback_value[c] = slot_value[completion_index[c]];
                if (slot_store[completion_index[c]] && !slot_fault[completion_index[c]]) begin
                    memory_write_enable = 1;
                    memory_write_address = slot_address[completion_index[c]];
                    memory_write_value = slot_store_value[completion_index[c]];
                end
                if (slot_taken[completion_index[c]]) begin
                    redirect = 1; redirect_target = slot_target[completion_index[c]];
                end
                if (slot_halt[completion_index[c]]) halt_complete = 1;
                if (slot_fault[completion_index[c]]) fault_complete = 1;
            end
        end
    end

    wire [5:0] read_address [0:3];
    wire [31:0] read_value [0:3];
    assign read_address[0] = src_a[0]; assign read_address[1] = src_b[0];
    assign read_address[2] = src_a[1]; assign read_address[3] = src_b[1];
    superscalar_register_file rf (.clk(clk), .reset(reset),
        .read_address(read_address), .read_value(read_value),
        .write_enable(writeback_enable), .write_address(writeback_destination), .write_value(writeback_value));

    reg [31:0] operand_a [0:1], operand_b [0:1];
    reg [1:0] raw_block, waw_block;
    reg [3:0] unit_busy;
    reg control_pending, memory_pending;
    integer free_slot [0:1];
    integer i, p;
    // There is at most one outstanding producer per register (WAW interlock).
    // Reads use ready-result forwarding, including results waiting in policy A.
    always @* begin
        unit_busy = 0; control_pending = 0; memory_pending = 0;
        free_slot[0] = -1; free_slot[1] = -1;
        raw_block = 0; waw_block = 0;
        for (p = 0; p < 2; p = p + 1) begin
            operand_a[p] = read_value[2*p]; operand_b[p] = read_value[2*p+1];
        end
        for (i = 0; i < SLOTS; i = i + 1) begin
            if (!slot_valid[i]) begin
                if (free_slot[0] < 0) free_slot[0] = i;
                else if (free_slot[1] < 0) free_slot[1] = i;
            end else begin
                if (slot_remaining[i] > 0) unit_busy[slot_unit[i]] = 1;
                if (slot_control[i] || slot_fault[i]) control_pending = 1;
                if (slot_memory[i]) memory_pending = 1;
                for (p = 0; p < 2; p = p + 1) begin
                    if (slot_write[i] && slot_destination[i] != 0) begin
                        if (reg_write[p] && destination[p] == slot_destination[i]) waw_block[p] = 1;
                        if (use_a[p] && src_a[p] == slot_destination[i]) begin
                            if (slot_remaining[i] == 0) operand_a[p] = slot_value[i];
                            else raw_block[p] = 1;
                        end
                        if (use_b[p] && src_b[p] == slot_destination[i]) begin
                            if (slot_remaining[i] == 0) operand_b[p] = slot_value[i];
                            else raw_block[p] = 1;
                        end
                    end
                end
            end
        end
    end
    wire pair_raw, pair_war, pair_waw;
    dual_issue_checks pair_checks (.write0(reg_write[0]), .write1(reg_write[1]),
        .use_a0(use_a[0]), .use_b0(use_b[0]), .use_a1(use_a[1]), .use_b1(use_b[1]),
        .dest0(destination[0]), .dest1(destination[1]),
        .a0(src_a[0]), .b0(src_b[0]), .a1(src_a[1]), .b1(src_b[1]),
        .raw(pair_raw), .war(pair_war), .waw(pair_waw));

    wire [1:0] is_fp, is_memory, is_control;
    generate for (lane = 0; lane < 2; lane = lane + 1) begin: kinds
        assign is_fp[lane] = op[lane] == `OP_FADD || op[lane] == `OP_FMUL;
        assign is_memory[lane] = mem_read[lane] || mem_write[lane];
        assign is_control[lane] = op[lane] == `OP_BEQ || op[lane] == `OP_BGEZ ||
            op[lane] == `OP_J || op[lane] == `OP_HALT || illegal[lane];
    end endgenerate
    integer assigned_unit [0:1];
    reg [1:0] issue_mask, resource_block;
    reg [3:0] reserved_units;
    integer issue_count, fetch_count, kept_count;
    integer dispatch_lane;
    assign issue_valid = issue_mask;
    always @* begin
        issue_mask = 0; issue_count = 0; resource_block = 0;
        reserved_units = unit_busy;
        assigned_unit[0] = -1; assigned_unit[1] = -1;
        for (dispatch_lane = 0; dispatch_lane < 2; dispatch_lane = dispatch_lane + 1) begin
            if (is_fp[dispatch_lane]) begin
                if (!reserved_units[UNIT_FP]) assigned_unit[dispatch_lane] = UNIT_FP;
            end else if (is_memory[dispatch_lane]) begin
                if (!reserved_units[UNIT_LSU] && !memory_pending &&
                    !(dispatch_lane == 1 && issue_mask[0] && is_memory[0]))
                    assigned_unit[dispatch_lane] = UNIT_LSU;
            end else begin
                if (!reserved_units[UNIT_INT0]) assigned_unit[dispatch_lane] = UNIT_INT0;
                else if (!reserved_units[UNIT_INT1]) assigned_unit[dispatch_lane] = UNIT_INT1;
            end
            resource_block[dispatch_lane] = assigned_unit[dispatch_lane] < 0;
            if (active && queue_count > dispatch_lane && !control_pending && !redirect &&
                !halt_complete && !fault_complete && free_slot[dispatch_lane] >= 0 &&
                !raw_block[dispatch_lane] && !waw_block[dispatch_lane] && !resource_block[dispatch_lane] &&
                (dispatch_lane == 0 || (issue_mask[0] && !is_control[0] &&
                 !pair_raw && !pair_waw && !dispatch_fault[0]))) begin
                issue_mask[dispatch_lane] = 1;
                issue_count = issue_count + 1;
                reserved_units[assigned_unit[dispatch_lane]] = 1;
            end
        end
        kept_count = queue_count - issue_count;
        fetch_count = 0;
        if (active && !redirect && !halt_complete && !fault_complete) begin
            if (kept_count < QUEUE_DEPTH) fetch_count = 1;
            if (kept_count + 1 < QUEUE_DEPTH) fetch_count = 2;
        end
    end

    // Two actual integer ALUs; each can serve either issue lane. One FP ALU and
    // one LSU are selected by instruction class, never duplicated per lane.
    wire [31:0] integer_result [0:1];
    wire alu0_lane = assigned_unit[0] != UNIT_INT0;
    wire alu1_lane = assigned_unit[0] != UNIT_INT1;
    integer_alu alu0 (.op(op[alu0_lane]), .a(operand_a[alu0_lane]), .b(operand_b[alu0_lane]),
        .immediate(immediate[alu0_lane]), .result(integer_result[0]));
    integer_alu alu1 (.op(op[alu1_lane]), .a(operand_a[alu1_lane]), .b(operand_b[alu1_lane]),
        .immediate(immediate[alu1_lane]), .result(integer_result[1]));
    wire fp_lane = !is_fp[0];
    wire [31:0] fp_result;
    wire fp_invalid;
    fp_alu fp (.multiply(op[fp_lane] == `OP_FMUL), .a(operand_a[fp_lane]),
        .b(operand_b[fp_lane]), .result(fp_result), .invalid_input(fp_invalid));
    wire memory_lane = !is_memory[0];
    wire [31:0] load_address = operand_a[memory_lane] + immediate[memory_lane];
    wire [31:0] load_value;
    // Read address is multiplexed with the completing store only for the model's
    // single port. Issue serialization forbids a concurrent load and store.
    data_memory #(.WORDS(MEMORY_WORDS)) dmem (.clk(clk),
        .write_enable(active && memory_write_enable),
        .address(memory_write_enable ? memory_write_address : load_address),
        .write_data(memory_write_value), .read_data(load_value));
    wire [1:0] dispatch_fault;
    wire [31:0] dispatch_address [0:1];
    generate for (lane = 0; lane < 2; lane = lane + 1) begin: issue_faults
        assign dispatch_address[lane] = operand_a[lane] + immediate[lane];
        assign dispatch_fault[lane] = illegal[lane] || (is_fp[lane] && fp_invalid) ||
            (is_memory[lane] && (dispatch_address[lane][1:0] != 0 ||
             dispatch_address[lane][31:2] >= MEMORY_WORDS));
    end endgenerate

    integer n, k, index, latency;
    always @(posedge clk) begin
        if (reset) begin
            fetch_pc <= 0; next_sequence <= 0; queue_count <= 0;
            halted <= 0; faulted <= 0; cycles <= 0; completed <= 0;
            for (n = 0; n < QUEUE_DEPTH; n = n + 1) begin
                queue_pc[n] <= 0; queue_instruction[n] <= 0;
            end
            for (n = 0; n < SLOTS; n = n + 1) begin
                slot_valid[n] <= 0; slot_sequence[n] <= 0; slot_pc[n] <= 0;
                slot_instruction[n] <= 0; slot_value[n] <= 0; slot_address[n] <= 0;
                slot_store_value[n] <= 0; slot_target[n] <= 0; slot_destination[n] <= 0;
                slot_write[n] <= 0; slot_memory[n] <= 0; slot_store[n] <= 0;
                slot_control[n] <= 0; slot_taken[n] <= 0; slot_halt[n] <= 0;
                slot_fault[n] <= 0; slot_remaining[n] <= 0; slot_unit[n] <= 0;
            end
        end else if (active) begin
            cycles <= cycles + 1;
            completed <= completed + {63'b0,completion_mask[0]} + {63'b0,completion_mask[1]};
            for (n = 0; n < SLOTS; n = n + 1)
                if (slot_valid[n] && slot_remaining[n] > 0) slot_remaining[n] <= slot_remaining[n] - 1;
            for (k = 0; k < 2; k = k + 1)
                if (completion_mask[k]) slot_valid[completion_index[k]] <= 0;
            if (halt_complete) halted <= 1;
            if (fault_complete) faulted <= 1;
            if (redirect || halt_complete || fault_complete) begin
                queue_count <= 0;
                if (redirect) fetch_pc <= redirect_target;
            end else begin
                queue_count <= kept_count + fetch_count;
                fetch_pc <= fetch_pc + 4 * fetch_count;
                for (n = 0; n < QUEUE_DEPTH; n = n + 1) begin
                    if (n < kept_count) begin
                        queue_pc[n] <= queue_pc[n+issue_count];
                        queue_instruction[n] <= queue_instruction[n+issue_count];
                    end else if (n < kept_count + fetch_count) begin
                        queue_pc[n] <= fetch_pc + 4 * (n-kept_count);
                        queue_instruction[n] <= (n == kept_count) ? fetched0 : fetched1;
                    end
                end
            end
            for (k = 0; k < 2; k = k + 1) if (issue_mask[k]) begin
                index = free_slot[k];
                slot_valid[index] <= 1;
                slot_sequence[index] <= next_sequence + k;
                slot_pc[index] <= queue_pc[k]; slot_instruction[index] <= queue_instruction[k];
                slot_destination[index] <= destination[k]; slot_write[index] <= reg_write[k];
                slot_memory[index] <= is_memory[k]; slot_store[index] <= mem_write[k];
                slot_address[index] <= dispatch_address[k]; slot_store_value[index] <= operand_b[k];
                slot_control[index] <= is_control[k]; slot_halt[index] <= op[k] == `OP_HALT;
                slot_fault[index] <= dispatch_fault[k];
                slot_taken[index] <= op[k] == `OP_J ||
                    (op[k] == `OP_BEQ && operand_a[k] == operand_b[k]) ||
                    (op[k] == `OP_BGEZ && !operand_a[k][31]);
                slot_target[index] <= queue_pc[k] + 4 + (immediate[k] << 2);
                slot_unit[index] <= assigned_unit[k];
                if (is_fp[k]) slot_value[index] <= fp_result;
                else if (mem_read[k]) slot_value[index] <= load_value;
                else if (mem_write[k]) slot_value[index] <= 0;
                else slot_value[index] <= integer_result[assigned_unit[k]];
                latency = 1;
                if (op[k] == `OP_MUL) latency = MUL_LATENCY;
                if (op[k] == `OP_FADD) latency = FADD_LATENCY;
                if (op[k] == `OP_FMUL) latency = FMUL_LATENCY;
                if (is_memory[k]) latency = LSU_LATENCY;
                slot_remaining[index] <= latency - 1;
            end
            next_sequence <= next_sequence + issue_count;
        end
    end
endmodule
