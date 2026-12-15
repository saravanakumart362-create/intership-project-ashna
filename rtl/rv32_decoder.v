`timescale 1ns / 1ps
`default_nettype none
// -----------------------------------------------------------------------------
// rv32_decoder.v - RV32I instruction decoder (ID stage)
//
// Extracts register indices and the immediate, and generates the control
// signals that travel down the pipeline with the instruction.
//
// FENCE and SYSTEM (ECALL/EBREAK/CSR) instructions are executed as NOPs:
// this core implements the unprivileged RV32I base ISA only.
// -----------------------------------------------------------------------------
module rv32_decoder (
    input  wire [31:0] instr,
    output wire [4:0]  rs1,
    output wire [4:0]  rs2,
    output wire [4:0]  rd,
    output wire [2:0]  funct3,
    output reg  [31:0] imm,
    output reg  [3:0]  alu_op,
    output reg  [1:0]  src_a,      // 0: rs1, 1: pc, 2: zero
    output reg         src_b_imm,  // 1: immediate, 0: rs2
    output reg         reg_write,
    output reg         mem_read,
    output reg         mem_write,
    output reg         is_branch,
    output reg         is_jal,
    output reg         is_jalr,
    output reg         uses_rs1,
    output reg         uses_rs2,
    output reg         illegal
);
    // Major opcodes
    localparam [6:0] OP_LUI    = 7'b0110111,
                     OP_AUIPC  = 7'b0010111,
                     OP_JAL    = 7'b1101111,
                     OP_JALR   = 7'b1100111,
                     OP_BRANCH = 7'b1100011,
                     OP_LOAD   = 7'b0000011,
                     OP_STORE  = 7'b0100011,
                     OP_IMM    = 7'b0010011,
                     OP_REG    = 7'b0110011,
                     OP_FENCE  = 7'b0001111,
                     OP_SYSTEM = 7'b1110011;

    // ALU operation codes (identical to rv32_alu.v)
    localparam [3:0] ALU_ADD  = 4'd0,
                     ALU_SUB  = 4'd1,
                     ALU_SLL  = 4'd2,
                     ALU_SLT  = 4'd3,
                     ALU_SLTU = 4'd4,
                     ALU_XOR  = 4'd5,
                     ALU_SRL  = 4'd6,
                     ALU_SRA  = 4'd7,
                     ALU_OR   = 4'd8,
                     ALU_AND  = 4'd9;

    localparam [1:0] SRC_A_RS1  = 2'd0,
                     SRC_A_PC   = 2'd1,
                     SRC_A_ZERO = 2'd2;

    wire [6:0] opcode = instr[6:0];
    wire [6:0] funct7 = instr[31:25];

    assign rs1    = instr[19:15];
    assign rs2    = instr[24:20];
    assign rd     = instr[11:7];
    assign funct3 = instr[14:12];

    // Immediate formats
    wire [31:0] imm_i = {{20{instr[31]}}, instr[31:20]};
    wire [31:0] imm_s = {{20{instr[31]}}, instr[31:25], instr[11:7]};
    wire [31:0] imm_b = {{19{instr[31]}}, instr[31], instr[7], instr[30:25], instr[11:8], 1'b0};
    wire [31:0] imm_u = {instr[31:12], 12'd0};
    wire [31:0] imm_j = {{11{instr[31]}}, instr[31], instr[19:12], instr[20], instr[30:21], 1'b0};

    // ALU operation for OP and OP-IMM instructions
    reg [3:0] alu_from_funct;
    always @(*) begin
        case (funct3)
            3'b000:  alu_from_funct = (opcode == OP_REG && funct7[5]) ? ALU_SUB : ALU_ADD;
            3'b001:  alu_from_funct = ALU_SLL;
            3'b010:  alu_from_funct = ALU_SLT;
            3'b011:  alu_from_funct = ALU_SLTU;
            3'b100:  alu_from_funct = ALU_XOR;
            3'b101:  alu_from_funct = funct7[5] ? ALU_SRA : ALU_SRL;
            3'b110:  alu_from_funct = ALU_OR;
            default: alu_from_funct = ALU_AND;
        endcase
    end

    always @(*) begin
        // Defaults describe a NOP
        imm       = imm_i;
        alu_op    = ALU_ADD;
        src_a     = SRC_A_RS1;
        src_b_imm = 1'b1;
        reg_write = 1'b0;
        mem_read  = 1'b0;
        mem_write = 1'b0;
        is_branch = 1'b0;
        is_jal    = 1'b0;
        is_jalr   = 1'b0;
        uses_rs1  = 1'b0;
        uses_rs2  = 1'b0;
        illegal   = 1'b0;

        case (opcode)
            OP_LUI: begin                       // rd = imm
                imm       = imm_u;
                src_a     = SRC_A_ZERO;
                reg_write = 1'b1;
            end
            OP_AUIPC: begin                     // rd = pc + imm
                imm       = imm_u;
                src_a     = SRC_A_PC;
                reg_write = 1'b1;
            end
            OP_JAL: begin                       // rd = pc + 4, pc = pc + imm
                imm       = imm_j;
                is_jal    = 1'b1;
                reg_write = 1'b1;
            end
            OP_JALR: begin                      // rd = pc + 4, pc = (rs1 + imm) & ~1
                imm       = imm_i;
                is_jalr   = 1'b1;
                reg_write = 1'b1;
                uses_rs1  = 1'b1;
            end
            OP_BRANCH: begin                    // if (rs1 ? rs2) pc = pc + imm
                imm       = imm_b;
                is_branch = 1'b1;
                src_b_imm = 1'b0;
                uses_rs1  = 1'b1;
                uses_rs2  = 1'b1;
            end
            OP_LOAD: begin                      // rd = mem[rs1 + imm]
                imm       = imm_i;
                mem_read  = 1'b1;
                reg_write = 1'b1;
                uses_rs1  = 1'b1;
            end
            OP_STORE: begin                     // mem[rs1 + imm] = rs2
                imm       = imm_s;
                mem_write = 1'b1;
                uses_rs1  = 1'b1;
                uses_rs2  = 1'b1;
            end
            OP_IMM: begin                       // rd = rs1 op imm
                imm       = imm_i;
                alu_op    = alu_from_funct;
                reg_write = 1'b1;
                uses_rs1  = 1'b1;
            end
            OP_REG: begin                       // rd = rs1 op rs2
                alu_op    = alu_from_funct;
                src_b_imm = 1'b0;
                reg_write = 1'b1;
                uses_rs1  = 1'b1;
                uses_rs2  = 1'b1;
            end
            OP_FENCE, OP_SYSTEM: begin
                // executed as NOP
            end
            default: begin
                illegal = 1'b1;                 // also executed as NOP
            end
        endcase
    end
endmodule
`default_nettype wire
