`timescale 1ns / 1ps
`default_nettype none
// -----------------------------------------------------------------------------
// rv32_core.v - 5-stage pipelined RV32I processor core
//
//   IF  : instruction fetch (synchronous instruction memory)
//   ID  : decode, register file read, load-use hazard detection
//   EX  : ALU, operand forwarding, branch/jump resolution
//   MEM : data memory / memory-mapped I/O access
//   WB  : load data alignment and register write-back
//
// Hazard handling
//   * Data hazards : forwarding EX/MEM -> EX and MEM/WB -> EX, plus
//                    WB -> ID bypass inside the register file.
//   * Load-use     : one-cycle stall of IF/ID and a bubble into EX.
//   * Control      : branches and jumps are resolved in EX; the two
//                    younger wrong-path instructions (IF and ID) are
//                    flushed (2-cycle taken-branch penalty, predict
//                    not-taken).
//
// Memory interfaces are synchronous (one-cycle read latency), which matches
// FPGA block RAM: the instruction memory output register acts as the IF/ID
// pipeline register and load data arrives in the WB stage.
// -----------------------------------------------------------------------------
module rv32_core #(
    parameter [31:0] RESET_PC = 32'h0000_0000
) (
    input  wire        clk,
    input  wire        rst,

    // Instruction memory port (1-cycle synchronous read)
    output wire [31:0] imem_addr,
    output wire        imem_en,
    input  wire [31:0] imem_rdata,

    // Data memory / I/O port (1-cycle synchronous read)
    output wire        dmem_re,
    output wire        dmem_we,
    output wire [31:0] dmem_addr,
    output reg  [31:0] dmem_wdata,
    output reg  [3:0]  dmem_wstrb,
    input  wire [31:0] dmem_rdata,

    // One pulse per instruction that completes write-back
    output wire        retire
);
    localparam [1:0] SRC_A_RS1  = 2'd0,
                     SRC_A_PC   = 2'd1,
                     SRC_A_ZERO = 2'd2;

    // Signals produced in later stages but used earlier
    wire        stall_d;        // load-use hazard in ID
    wire        redirect_e;     // taken branch / jump in EX
    wire [31:0] target_e;       // its target address
    wire [31:0] wb_data;        // value written back in WB

    // =========================================================================
    // IF stage
    // =========================================================================
    reg  [31:0] pc_f;           // address being fetched this cycle
    reg  [31:0] pc_d;           // address of the instruction now in ID
    reg         valid_d;        // ID holds a real (not flushed) instruction

    assign imem_addr = pc_f;
    assign imem_en   = ~stall_d;     // hold the IF/ID instruction on a stall

    always @(posedge clk) begin
        if (rst) begin
            pc_f    <= RESET_PC;
            pc_d    <= RESET_PC;
            valid_d <= 1'b0;
        end else if (redirect_e) begin
            pc_f    <= target_e;     // fetch from the branch target next
            valid_d <= 1'b0;         // instruction arriving in ID is wrong-path
        end else if (!stall_d) begin
            pc_f    <= pc_f + 32'd4;
            pc_d    <= pc_f;
            valid_d <= 1'b1;
        end
    end

    // =========================================================================
    // ID stage
    // =========================================================================
    wire [31:0] instr_d = imem_rdata;

    wire [4:0]  rs1_d, rs2_d, rd_d;
    wire [2:0]  funct3_d;
    wire [31:0] imm_d;
    wire [3:0]  alu_op_d;
    wire [1:0]  src_a_d;
    wire        src_b_imm_d, reg_write_d, mem_read_d, mem_write_d;
    wire        is_branch_d, is_jal_d, is_jalr_d, uses_rs1_d, uses_rs2_d;
    wire        illegal_d;

    rv32_decoder u_decoder (
        .instr     (instr_d),
        .rs1       (rs1_d),
        .rs2       (rs2_d),
        .rd        (rd_d),
        .funct3    (funct3_d),
        .imm       (imm_d),
        .alu_op    (alu_op_d),
        .src_a     (src_a_d),
        .src_b_imm (src_b_imm_d),
        .reg_write (reg_write_d),
        .mem_read  (mem_read_d),
        .mem_write (mem_write_d),
        .is_branch (is_branch_d),
        .is_jal    (is_jal_d),
        .is_jalr   (is_jalr_d),
        .uses_rs1  (uses_rs1_d),
        .uses_rs2  (uses_rs2_d),
        .illegal   (illegal_d)
    );

    // Write-back signals (declared here, driven in the WB section)
    reg         reg_write_w;
    reg  [4:0]  rd_w;

    wire [31:0] rs1_val_d, rs2_val_d;

    rv32_regfile u_regfile (
        .clk (clk),
        .ra1 (rs1_d),
        .ra2 (rs2_d),
        .rd1 (rs1_val_d),
        .rd2 (rs2_val_d),
        .we  (reg_write_w),
        .wa  (rd_w),
        .wd  (wb_data)
    );

    // ID/EX pipeline register
    reg         valid_e;
    reg  [31:0] pc_e, rs1_val_e, rs2_val_e, imm_e;
    reg  [4:0]  rs1_e, rs2_e, rd_e;
    reg  [2:0]  funct3_e;
    reg  [3:0]  alu_op_e;
    reg  [1:0]  src_a_e;
    reg         src_b_imm_e, reg_write_e, mem_read_e, mem_write_e;
    reg         is_branch_e, is_jal_e, is_jalr_e;

    // Load-use hazard: the instruction in EX is a load whose result is
    // needed by the instruction in ID. The load data only exists in WB,
    // so ID waits one cycle and a bubble is sent into EX.
    assign stall_d = valid_d && mem_read_e && (rd_e != 5'd0) &&
                     ((uses_rs1_d && (rs1_d == rd_e)) ||
                      (uses_rs2_d && (rs2_d == rd_e)));

    always @(posedge clk) begin
        // Data fields are captured every cycle; they are ignored for bubbles.
        pc_e        <= pc_d;
        rs1_val_e   <= rs1_val_d;
        rs2_val_e   <= rs2_val_d;
        imm_e       <= imm_d;
        rs1_e       <= rs1_d;
        rs2_e       <= rs2_d;
        rd_e        <= rd_d;
        funct3_e    <= funct3_d;
        alu_op_e    <= alu_op_d;
        src_a_e     <= src_a_d;
        src_b_imm_e <= src_b_imm_d;

        if (rst || redirect_e || stall_d || !valid_d) begin
            // insert a bubble: no side effects
            valid_e     <= 1'b0;
            reg_write_e <= 1'b0;
            mem_read_e  <= 1'b0;
            mem_write_e <= 1'b0;
            is_branch_e <= 1'b0;
            is_jal_e    <= 1'b0;
            is_jalr_e   <= 1'b0;
        end else begin
            valid_e     <= 1'b1;
            reg_write_e <= reg_write_d;
            mem_read_e  <= mem_read_d;
            mem_write_e <= mem_write_d;
            is_branch_e <= is_branch_d;
            is_jal_e    <= is_jal_d;
            is_jalr_e   <= is_jalr_d;
        end
    end

    // =========================================================================
    // EX stage
    // =========================================================================
    reg         valid_m, reg_write_m, mem_read_m, mem_write_m;
    reg  [31:0] result_m, store_data_m;
    reg  [4:0]  rd_m;
    reg  [2:0]  funct3_m;

    // Operand forwarding (the youngest producer has priority)
    wire fwd_a_m = reg_write_m && (rd_m != 5'd0) && (rd_m == rs1_e);
    wire fwd_a_w = reg_write_w && (rd_w != 5'd0) && (rd_w == rs1_e);
    wire fwd_b_m = reg_write_m && (rd_m != 5'd0) && (rd_m == rs2_e);
    wire fwd_b_w = reg_write_w && (rd_w != 5'd0) && (rd_w == rs2_e);

    wire [31:0] rs1_val = fwd_a_m ? result_m : (fwd_a_w ? wb_data : rs1_val_e);
    wire [31:0] rs2_val = fwd_b_m ? result_m : (fwd_b_w ? wb_data : rs2_val_e);

    wire [31:0] alu_a = (src_a_e == SRC_A_PC)   ? pc_e  :
                        (src_a_e == SRC_A_ZERO) ? 32'd0 : rs1_val;
    wire [31:0] alu_b = src_b_imm_e ? imm_e : rs2_val;
    wire [31:0] alu_y;

    rv32_alu u_alu (
        .op (alu_op_e),
        .a  (alu_a),
        .b  (alu_b),
        .y  (alu_y)
    );

    // Branch condition
    reg branch_taken;
    always @(*) begin
        case (funct3_e)
            3'b000:  branch_taken = (rs1_val == rs2_val);                    // BEQ
            3'b001:  branch_taken = (rs1_val != rs2_val);                    // BNE
            3'b100:  branch_taken = ($signed(rs1_val) <  $signed(rs2_val));  // BLT
            3'b101:  branch_taken = ($signed(rs1_val) >= $signed(rs2_val));  // BGE
            3'b110:  branch_taken = (rs1_val <  rs2_val);                    // BLTU
            3'b111:  branch_taken = (rs1_val >= rs2_val);                    // BGEU
            default: branch_taken = 1'b0;
        endcase
    end

    wire [31:0] pc_plus4_e = pc_e + 32'd4;

    assign redirect_e = valid_e && (is_jal_e || is_jalr_e || (is_branch_e && branch_taken));
    assign target_e   = is_jalr_e ? {alu_y[31:1], 1'b0} : (pc_e + imm_e);

    // Jumps write the return address; everything else writes the ALU result
    wire [31:0] result_e = (is_jal_e || is_jalr_e) ? pc_plus4_e : alu_y;

    // EX/MEM pipeline register
    always @(posedge clk) begin
        result_m     <= result_e;
        store_data_m <= rs2_val;
        rd_m         <= rd_e;
        funct3_m     <= funct3_e;
        if (rst) begin
            valid_m     <= 1'b0;
            reg_write_m <= 1'b0;
            mem_read_m  <= 1'b0;
            mem_write_m <= 1'b0;
        end else begin
            valid_m     <= valid_e;
            reg_write_m <= reg_write_e;
            mem_read_m  <= mem_read_e;
            mem_write_m <= mem_write_e;
        end
    end

    // =========================================================================
    // MEM stage
    // =========================================================================
    assign dmem_addr = result_m;
    assign dmem_re   = mem_read_m;
    assign dmem_we   = mem_write_m;

    // Store data is replicated across the word; byte strobes select lanes
    always @(*) begin
        case (funct3_m[1:0])
            2'b00: begin                                     // SB
                dmem_wdata = {4{store_data_m[7:0]}};
                dmem_wstrb = 4'b0001 << result_m[1:0];
            end
            2'b01: begin                                     // SH
                dmem_wdata = {2{store_data_m[15:0]}};
                dmem_wstrb = result_m[1] ? 4'b1100 : 4'b0011;
            end
            default: begin                                   // SW
                dmem_wdata = store_data_m;
                dmem_wstrb = 4'b1111;
            end
        endcase
    end

    // MEM/WB pipeline register
    reg         valid_w, mem_read_w;
    reg  [31:0] result_w;
    reg  [2:0]  funct3_w;

    always @(posedge clk) begin
        result_w <= result_m;
        rd_w     <= rd_m;
        funct3_w <= funct3_m;
        if (rst) begin
            valid_w     <= 1'b0;
            reg_write_w <= 1'b0;
            mem_read_w  <= 1'b0;
        end else begin
            valid_w     <= valid_m;
            reg_write_w <= reg_write_m;
            mem_read_w  <= mem_read_m;
        end
    end

    // =========================================================================
    // WB stage
    // =========================================================================
    wire [31:0] load_shifted = dmem_rdata >> {result_w[1:0], 3'b000};
    reg  [31:0] load_data;

    always @(*) begin
        case (funct3_w)
            3'b000:  load_data = {{24{load_shifted[7]}},  load_shifted[7:0]};   // LB
            3'b001:  load_data = {{16{load_shifted[15]}}, load_shifted[15:0]};  // LH
            3'b100:  load_data = {24'd0, load_shifted[7:0]};                    // LBU
            3'b101:  load_data = {16'd0, load_shifted[15:0]};                   // LHU
            default: load_data = dmem_rdata;                                    // LW
        endcase
    end

    assign wb_data = mem_read_w ? load_data : result_w;
    assign retire  = valid_w;

endmodule
`default_nettype wire
