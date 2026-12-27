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
`ifndef SYNTHESIS
    initial if (QUEUE_DEPTH < 2 || ROB_SIZE < 2 || PHYS_REGS < 50 || MEMORY_WORDS < 1 ||
        MUL_LATENCY < 1 || FADD_LATENCY < 1 || FMUL_LATENCY < 1 || LSU_LATENCY < 1)
        $fatal(1, "Invalid policy C size/latency parameter");
`endif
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

    // Commit never bypasses an unfinished head. Stores and architectural maps
    // change here only. Faults stop before the faulty instruction's effects.
    integer commit_index [0:1], commit_count;
    reg [1:0] commit_mask;
    reg redirect, halt_commit, fault_commit, store_enable;
    reg [31:0] redirect_target, store_address, store_value;
    integer ci, candidate;
    assign commit_valid = commit_mask;
    always @* begin
        commit_mask = 0; commit_count = 0;
        commit_index[0] = -1; commit_index[1] = -1;
        redirect = 0; redirect_target = 0; halt_commit = 0; fault_commit = 0;
        store_enable = 0; store_address = 0; store_value = 0;
        candidate = 0;
        for (ci = 0; ci < 2; ci = ci + 1) begin
            candidate = (rob_head + ci) % ROB_SIZE;
            if (active && rob_count > ci && rob_valid[candidate] && rob_done[candidate] &&
                (ci == 0 || commit_mask[0]) && !redirect && !halt_commit && !fault_commit) begin
                if (rob_fault[candidate]) fault_commit = 1;
                else begin
                    commit_index[ci] = candidate; commit_mask[ci] = 1;
                    commit_count = commit_count + 1;
                    if (rob_store[candidate]) begin
                        store_enable = 1; store_address = rob_address[candidate];
                        store_value = rob_store_value[candidate];
                    end
                    if (rob_taken[candidate]) begin
                        redirect = 1; redirect_target = rob_target[candidate];
                    end
                    if (rob_halt[candidate]) halt_commit = 1;
                end
            end
        end
    end

    // Two oldest finished operations may publish physical results each cycle.
    integer completion_index [0:1];
    reg [1:0] completion_mask;
    reg [31:0] best_completion_sequence;
    integer cp, cs;
    assign completion_valid = completion_mask;
    always @* begin
        completion_mask = 0;
        completion_index[0] = -1; completion_index[1] = -1;
        best_completion_sequence = 32'hffffffff;
        for (cp = 0; cp < 2; cp = cp + 1) begin
            best_completion_sequence = 32'hffffffff;
            for (cs = 0; cs < ROB_SIZE; cs = cs + 1)
                if (active && !fault_commit && rob_valid[cs] && rob_issued[cs] && !rob_done[cs] &&
                    rob_remaining[cs] == 0 && !(cp == 1 && cs == completion_index[0]) &&
                    rob_sequence[cs] < best_completion_sequence) begin
                    completion_index[cp] = cs;
                    best_completion_sequence = rob_sequence[cs];
                end
            if (completion_index[cp] >= 0) completion_mask[cp] = 1;
        end
    end

    // Source readiness is the wakeup mechanism. Physical completion bypasses
    // same-edge consumers; there is no same-cycle issue-to-issue chaining.
    reg source_ready [0:ROB_SIZE-1];
    reg source_ready_a [0:ROB_SIZE-1], source_ready_b [0:ROB_SIZE-1];
    reg [3:0] unit_busy;
    reg control_pending;
    integer sr, sb, producer;
    always @* begin
        unit_busy = 0; control_pending = 0;
        producer = 0;
        for (sr = 0; sr < ROB_SIZE; sr = sr + 1) begin
            // Recompute readiness from physical tags and the two result broadcasts.
            source_ready_a[sr] = !rob_use_a[sr] || physical_ready[rob_source_a[sr]];
            source_ready_b[sr] = !rob_use_b[sr] || physical_ready[rob_source_b[sr]];
            for (sb = 0; sb < 2; sb = sb + 1) if (completion_mask[sb]) begin
                producer = completion_index[sb];
                if (rob_write[producer] && !rob_fault[producer]) begin
                    if (rob_new_phys[producer] == rob_source_a[sr]) begin
                        source_ready_a[sr] = 1;
                    end
                    if (rob_new_phys[producer] == rob_source_b[sr]) begin
                        source_ready_b[sr] = 1;
                    end
                end
            end
            source_ready[sr] = source_ready_a[sr] && source_ready_b[sr];
            if (rob_valid[sr]) begin
                if (rob_control[sr]) control_pending = 1;
                if (rob_issued[sr] && !rob_done[sr] && rob_remaining[sr] > 0)
                    unit_busy[rob_unit[sr]] = 1;
            end
        end
    end

    integer issue_index [0:1], assigned_unit [0:1];
    reg [1:0] issue_mask;
    reg [3:0] reserved_units;
    reg [31:0] best_issue_sequence;
    reg older_memory;
    integer ip, is, im, available_unit;
    assign issue_valid = issue_mask;
    always @* begin
        issue_mask = 0; reserved_units = unit_busy;
        issue_index[0] = -1; issue_index[1] = -1;
        assigned_unit[0] = -1; assigned_unit[1] = -1;
        best_issue_sequence = 32'hffffffff; older_memory = 0; available_unit = -1;
        for (ip = 0; ip < 2; ip = ip + 1) begin
            best_issue_sequence = 32'hffffffff;
            for (is = 0; is < ROB_SIZE; is = is + 1) begin
                available_unit = -1; older_memory = 0;
                if (rob_op[is] == `OP_FADD || rob_op[is] == `OP_FMUL) begin
                    if (!reserved_units[2]) available_unit = 2;
                end else if (rob_load[is] || rob_store[is]) begin
                    for (im = 0; im < ROB_SIZE; im = im + 1)
                        if (rob_valid[im] && (rob_load[im] || rob_store[im]) &&
                            rob_sequence[im] < rob_sequence[is]) older_memory = 1;
                    if (!reserved_units[3] && !older_memory) available_unit = 3;
                end else begin
                    if (!reserved_units[0]) available_unit = 0;
                    else if (!reserved_units[1]) available_unit = 1;
                end
                if (active && !fault_commit && rob_valid[is] && !rob_issued[is] && source_ready[is] &&
                    !(ip == 1 && is == issue_index[0]) && available_unit >= 0 &&
                    rob_sequence[is] < best_issue_sequence) begin
                    issue_index[ip] = is; assigned_unit[ip] = available_unit;
                    best_issue_sequence = rob_sequence[is];
                end
            end
            if (issue_index[ip] >= 0) begin
                issue_mask[ip] = 1; reserved_units[assigned_unit[ip]] = 1;
            end
        end
    end

    // Multiplex the two selected operations to two integer ALUs / one FP / LSU.
    reg [5:0] execute_op [0:3];
    reg [31:0] execute_a [0:3], execute_b [0:3], execute_immediate [0:3];
    integer eu, ep, eb, execute_index, execute_producer;
    always @* begin
        execute_index = 0; execute_producer = 0;
        for (eu = 0; eu < 4; eu = eu + 1) begin
            execute_op[eu] = `OP_NOP; execute_a[eu] = 0;
            execute_b[eu] = 0; execute_immediate[eu] = 0;
        end
        for (ep = 0; ep < 2; ep = ep + 1) if (issue_mask[ep]) begin
            execute_index = issue_index[ep];
            execute_op[assigned_unit[ep]] = rob_op[issue_index[ep]];
            // Only selected instructions read operand values: four reads total.
            execute_a[assigned_unit[ep]] = physical_value[rob_source_a[execute_index]];
            execute_b[assigned_unit[ep]] = physical_value[rob_source_b[execute_index]];
            execute_immediate[assigned_unit[ep]] = rob_immediate[issue_index[ep]];
            for (eb = 0; eb < 2; eb = eb + 1) if (completion_mask[eb]) begin
                execute_producer = completion_index[eb];
                if (rob_write[execute_producer] && !rob_fault[execute_producer]) begin
                    if (rob_new_phys[execute_producer] == rob_source_a[execute_index])
                        execute_a[assigned_unit[ep]] = rob_value[execute_producer];
                    if (rob_new_phys[execute_producer] == rob_source_b[execute_index])
                        execute_b[assigned_unit[ep]] = rob_value[execute_producer];
                end
            end
        end
    end
    wire [31:0] integer_result [0:1];
    integer_alu alu0 (.op(execute_op[0]), .a(execute_a[0]), .b(execute_b[0]),
        .immediate(execute_immediate[0]), .result(integer_result[0]));
    integer_alu alu1 (.op(execute_op[1]), .a(execute_a[1]), .b(execute_b[1]),
        .immediate(execute_immediate[1]), .result(integer_result[1]));
    wire [31:0] fp_result, load_value;
    wire fp_invalid;
    fp_alu fp (.multiply(execute_op[2] == `OP_FMUL), .a(execute_a[2]),
        .b(execute_b[2]), .result(fp_result), .invalid_input(fp_invalid));
    wire [31:0] load_address = execute_a[3] + execute_immediate[3];
    data_memory #(.WORDS(MEMORY_WORDS)) dmem (.clk(clk), .write_enable(active && store_enable),
        .address(store_enable ? store_address : load_address), .write_data(store_value), .read_data(load_value));

    // In-order two-wide rename with a same-group map bypass. WAW gets distinct
    // physical destinations; WAR keeps the older reader's original source tag.
    integer free_phys [0:1], rename_new [0:1], rename_old [0:1];
    integer rename_a [0:1], rename_b [0:1];
    reg [1:0] dispatch_mask;
    integer dispatch_count, fetch_count, kept_count, next_free;
    integer rp, rn;
    assign dispatch_valid = dispatch_mask;
    always @* begin
        free_phys[0] = -1; free_phys[1] = -1;
        for (rp = 1; rp < PHYS_REGS; rp = rp + 1) if (physical_free[rp]) begin
            if (free_phys[0] < 0) free_phys[0] = rp;
            else if (free_phys[1] < 0) free_phys[1] = rp;
        end
        dispatch_mask = 0; dispatch_count = 0; next_free = 0;
        for (rn = 0; rn < 2; rn = rn + 1) begin
            rename_a[rn] = (dec_use_a[rn] && dec_a[rn] < 48) ? rat[dec_a[rn]] : 0;
            rename_b[rn] = (dec_use_b[rn] && dec_b[rn] < 48) ? rat[dec_b[rn]] : 0;
            rename_old[rn] = (dec_dest[rn] < 48) ? rat[dec_dest[rn]] : 0;
            rename_new[rn] = 0;
            if (rn == 1 && dispatch_mask[0] && rename_write[0]) begin
                if (dec_use_a[1] && dec_a[1] == dec_dest[0]) rename_a[1] = rename_new[0];
                if (dec_use_b[1] && dec_b[1] == dec_dest[0]) rename_b[1] = rename_new[0];
                if (dec_dest[1] == dec_dest[0]) rename_old[1] = rename_new[0];
            end
            if (active && !redirect && !halt_commit && !fault_commit && !control_pending &&
                queue_count > rn && rob_count + rn < ROB_SIZE &&
                (rn == 0 || (dispatch_mask[0] && !dec_control[0])) &&
                (!rename_write[rn] || (next_free < 2 && free_phys[next_free] >= 0))) begin
                dispatch_mask[rn] = 1; dispatch_count = dispatch_count + 1;
                if (rename_write[rn]) begin
                    rename_new[rn] = free_phys[next_free]; next_free = next_free + 1;
                end
            end
        end
        kept_count = queue_count - dispatch_count;
        fetch_count = 0;
        if (active && !redirect && !halt_commit && !fault_commit) begin
            if (kept_count < QUEUE_DEPTH) fetch_count = 1;
            if (kept_count + 1 < QUEUE_DEPTH) fetch_count = 2;
        end
    end

    integer n, k, index, unit_number, latency;
    always @(posedge clk) begin
        if (reset) begin
            halted <= 0; faulted <= 0; cycles <= 0; completed <= 0; committed <= 0;
            fetch_pc <= 0; next_sequence <= 0; queue_count <= 0;
            rob_head <= 0; rob_tail <= 0; rob_count <= 0;
            for (n = 0; n < 48; n = n + 1) begin rat[n] <= n; committed_map[n] <= n; end
            for (n = 0; n < PHYS_REGS; n = n + 1) begin
                physical_value[n] <= 0; physical_ready[n] <= n < 48; physical_free[n] <= n >= 48;
            end
            for (n = 0; n < QUEUE_DEPTH; n = n + 1) begin queue_pc[n] <= 0; queue_instruction[n] <= 0; end
            for (n = 0; n < ROB_SIZE; n = n + 1) begin
                rob_valid[n] <= 0; rob_issued[n] <= 0; rob_done[n] <= 0;
                rob_write[n] <= 0; rob_load[n] <= 0; rob_store[n] <= 0;
                rob_use_a[n] <= 0; rob_use_b[n] <= 0; rob_control[n] <= 0; rob_halt[n] <= 0;
                rob_fault[n] <= 0; rob_taken[n] <= 0; rob_op[n] <= `OP_NOP; rob_destination[n] <= 0;
                rob_sequence[n] <= 0; rob_pc[n] <= 0; rob_instruction[n] <= 0; rob_immediate[n] <= 0;
                rob_value[n] <= 0; rob_address[n] <= 0; rob_store_value[n] <= 0; rob_target[n] <= 0;
                rob_source_a[n] <= 0; rob_source_b[n] <= 0; rob_new_phys[n] <= 0; rob_old_phys[n] <= 0;
                rob_remaining[n] <= 0; rob_unit[n] <= 0;
            end
        end else if (active) begin
            cycles <= cycles + 1;
            completed <= completed + {63'b0,completion_mask[0]} + {63'b0,completion_mask[1]};
            committed <= committed + commit_count;
            rob_count <= rob_count + dispatch_count - commit_count;
            rob_head <= (rob_head + commit_count) % ROB_SIZE;
            rob_tail <= (rob_tail + dispatch_count) % ROB_SIZE;
            next_sequence <= next_sequence + dispatch_count;
            if (fault_commit) faulted <= 1;
            if (halt_commit) halted <= 1;
            for (n = 0; n < ROB_SIZE; n = n + 1)
                if (rob_valid[n] && rob_issued[n] && !rob_done[n] && rob_remaining[n] > 0)
                    rob_remaining[n] <= rob_remaining[n] - 1;
            for (k = 0; k < 2; k = k + 1) begin
                if (completion_mask[k]) begin
                    index = completion_index[k]; rob_done[index] <= 1;
                    if (rob_write[index] && !rob_fault[index]) begin
                        physical_value[rob_new_phys[index]] <= rob_value[index];
                        physical_ready[rob_new_phys[index]] <= 1;
                    end
                end
                if (commit_mask[k]) begin
                    index = commit_index[k]; rob_valid[index] <= 0;
                    if (rob_write[index]) begin
                        committed_map[rob_destination[index]] <= rob_new_phys[index];
                        physical_free[rob_old_phys[index]] <= 1;
                    end
                end
                if (issue_mask[k]) begin
                    index = issue_index[k]; unit_number = assigned_unit[k];
                    rob_issued[index] <= 1; rob_unit[index] <= unit_number;
                    rob_address[index] <= execute_a[unit_number] + rob_immediate[index];
                    rob_store_value[index] <= execute_b[unit_number];
                    rob_target[index] <= rob_pc[index] + 4 + (rob_immediate[index] << 2);
                    rob_taken[index] <= rob_op[index] == `OP_J ||
                        (rob_op[index] == `OP_BEQ && execute_a[unit_number] == execute_b[unit_number]) ||
                        (rob_op[index] == `OP_BGEZ && !execute_a[unit_number][31]);
                    if (unit_number == 2) begin
                        rob_value[index] <= fp_result;
                        rob_fault[index] <= rob_fault[index] || fp_invalid;
                    end else if (unit_number == 3) begin
                        rob_value[index] <= rob_load[index] ? load_value : 0;
                        rob_fault[index] <= rob_fault[index] || load_address[1:0] != 0 || load_address[31:2] >= MEMORY_WORDS;
                    end else rob_value[index] <= integer_result[unit_number];
                    latency = 1;
                    if (rob_op[index] == `OP_MUL) latency = MUL_LATENCY;
                    if (rob_op[index] == `OP_FADD) latency = FADD_LATENCY;
                    if (rob_op[index] == `OP_FMUL) latency = FMUL_LATENCY;
                    if (unit_number == 3) latency = LSU_LATENCY;
                    rob_remaining[index] <= latency - 1;
                end
                if (dispatch_mask[k]) begin
                    index = (rob_tail + k) % ROB_SIZE;
                    rob_valid[index] <= 1; rob_issued[index] <= 0; rob_done[index] <= 0;
                    rob_sequence[index] <= next_sequence + k; rob_pc[index] <= queue_pc[k];
                    rob_instruction[index] <= queue_instruction[k]; rob_op[index] <= dec_op[k];
                    rob_destination[index] <= dec_dest[k]; rob_immediate[index] <= dec_immediate[k];
                    rob_use_a[index] <= dec_use_a[k]; rob_use_b[index] <= dec_use_b[k];
                    rob_source_a[index] <= rename_a[k]; rob_source_b[index] <= rename_b[k];
                    rob_new_phys[index] <= rename_new[k]; rob_old_phys[index] <= rename_old[k];
                    rob_write[index] <= rename_write[k];
                    rob_load[index] <= dec_load[k]; rob_store[index] <= dec_store[k];
                    rob_control[index] <= dec_control[k]; rob_halt[index] <= dec_op[k] == `OP_HALT;
                    rob_fault[index] <= dec_illegal[k]; rob_taken[index] <= 0;
                    if (rename_write[k]) begin
                        rat[dec_dest[k]] <= rename_new[k];
                        physical_free[rename_new[k]] <= 0; physical_ready[rename_new[k]] <= 0;
                    end
                end
            end
            if (redirect || halt_commit || fault_commit) begin
                queue_count <= 0;
                if (redirect) fetch_pc <= redirect_target;
            end else begin
                queue_count <= kept_count + fetch_count;
                fetch_pc <= fetch_pc + 4 * fetch_count;
                for (n = 0; n < QUEUE_DEPTH; n = n + 1) begin
                    if (n < kept_count) begin
                        queue_pc[n] <= queue_pc[n+dispatch_count];
                        queue_instruction[n] <= queue_instruction[n+dispatch_count];
                    end else if (n < kept_count + fetch_count) begin
                        queue_pc[n] <= fetch_pc + 4 * (n-kept_count);
                        queue_instruction[n] <= (n == kept_count) ? fetched0 : fetched1;
                    end
                end
            end
        end
    end
endmodule
