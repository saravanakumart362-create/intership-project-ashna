# RV32-CAN-SoC - build and simulation
#
#   make            build firmware and run all simulations
#   make sw         build the programs (needs riscv64-unknown-elf-gcc)
#   make sim-crc    unit test of the CAN CRC-15 accelerator
#   make sim-hazard pipeline hazard tests on the full SoC
#   make sim-demo   CAN CRC demo program on the full SoC
#   make waves      hazard test with waveform recording, opens GTKWave
#   make figure     redraw docs/img/pipeline_hazards_waveform.png
#   make riscv-tests  official RISC-V rv32ui tests (clones riscv-tests)
#   make synth-yosys  resource estimate with Yosys (an estimate, not a Vivado result)
#   make fpga-mem   copy the demo firmware into fpga/ for Vivado
#   make prebuilt   refresh sw/prebuilt/ (images for users without a RISC-V compiler)
#   make clean

CROSS   ?= riscv64-unknown-elf-
CC      := $(CROSS)gcc
OBJCOPY := $(CROSS)objcopy
OBJDUMP := $(CROSS)objdump

ARCH    := -march=rv32i -mabi=ilp32
CFLAGS  := $(ARCH) -O2 -ffreestanding -fno-builtin -Wall -Wextra -Isw/common
LDFLAGS := $(ARCH) -nostdlib -nostartfiles -T sw/common/link.ld -Wl,--gc-sections

BUILD   := build
RTL     := $(wildcard rtl/*.v)
IVERILOG := iverilog -g2005 -Wall

.PHONY: all sw prebuilt sim-crc sim-hazard sim-demo waves figure riscv-tests synth-yosys fpga-mem clean

all: sim-crc sim-hazard sim-demo

# ---------------------------------------------------------------- software
sw: $(BUILD)/can_crc_demo/imem.mem $(BUILD)/pipeline_hazards/imem.mem

$(BUILD)/can_crc_demo/prog.elf: sw/common/start.S sw/app/can_crc_demo.c sw/common/soc.h sw/common/link.ld
	@mkdir -p $(dir $@)
	$(CC) $(CFLAGS) $(LDFLAGS) sw/common/start.S sw/app/can_crc_demo.c -lgcc -o $@

$(BUILD)/pipeline_hazards/prog.elf: sw/tests/pipeline_hazards.S sw/common/link.ld
	@mkdir -p $(dir $@)
	$(CC) $(ARCH) $(LDFLAGS) $< -o $@

$(BUILD)/%/imem.mem: $(BUILD)/%/prog.elf
	$(OBJCOPY) -O binary -j .text $< $(BUILD)/$*/imem.bin
	$(OBJCOPY) -O binary -j .data $< $(BUILD)/$*/dmem.bin
	python3 scripts/bin2mem.py $(BUILD)/$*/imem.bin $(BUILD)/$*/imem.mem
	python3 scripts/bin2mem.py $(BUILD)/$*/dmem.bin $(BUILD)/$*/dmem.mem
	$(OBJDUMP) -d $< > $(BUILD)/$*/prog.dis

# -------------------------------------------------------------- simulation
$(BUILD)/tb_soc.vvp: $(RTL) sim/tb_soc.v
	@mkdir -p $(BUILD)
	$(IVERILOG) -o $@ $(RTL) sim/tb_soc.v

$(BUILD)/tb_can_crc15.vvp: rtl/can_crc15.v sim/tb_can_crc15.v
	@mkdir -p $(BUILD)
	$(IVERILOG) -o $@ rtl/can_crc15.v sim/tb_can_crc15.v

sim-crc: $(BUILD)/tb_can_crc15.vvp
	vvp -n $<

sim-hazard: $(BUILD)/tb_soc.vvp $(BUILD)/pipeline_hazards/imem.mem
	vvp -n $(BUILD)/tb_soc.vvp +imem=$(BUILD)/pipeline_hazards/imem.mem +dmem=$(BUILD)/pipeline_hazards/dmem.mem

sim-demo: $(BUILD)/tb_soc.vvp $(BUILD)/can_crc_demo/imem.mem
	vvp -n $(BUILD)/tb_soc.vvp +imem=$(BUILD)/can_crc_demo/imem.mem +dmem=$(BUILD)/can_crc_demo/dmem.mem

$(BUILD)/hazards.vcd: $(BUILD)/tb_soc.vvp $(BUILD)/pipeline_hazards/imem.mem
	cd $(BUILD) && vvp -n tb_soc.vvp +imem=pipeline_hazards/imem.mem +dmem=pipeline_hazards/dmem.mem +vcd
	mv $(BUILD)/tb_soc.vcd $@

waves: $(BUILD)/hazards.vcd
	gtkwave $< sim/waves.gtkw &

figure: $(BUILD)/hazards.vcd
	python3 scripts/plot_waves.py $< docs/img/pipeline_hazards_waveform.png

riscv-tests: $(BUILD)/tb_soc.vvp
	bash scripts/run_riscv_tests.sh

prebuilt: sw
	for p in can_crc_demo pipeline_hazards; do \
	  mkdir -p sw/prebuilt/$$p; \
	  cp $(BUILD)/$$p/imem.mem $(BUILD)/$$p/dmem.mem $(BUILD)/$$p/prog.dis sw/prebuilt/$$p/; \
	done

# ---------------------------------------------------------------- FPGA
fpga-mem: $(BUILD)/can_crc_demo/imem.mem
	cp $(BUILD)/can_crc_demo/imem.mem fpga/firmware_imem.mem
	cp $(BUILD)/can_crc_demo/dmem.mem fpga/firmware_dmem.mem

synth-yosys: fpga-mem
	yosys -q -p "read_verilog $(RTL); chparam -set IMEM_INIT \"fpga/firmware_imem.mem\" -set DMEM_INIT \"fpga/firmware_dmem.mem\" soc; synth_xilinx -flatten -top soc -family xc7; tee -o $(BUILD)/yosys_soc.txt stat" > /dev/null
	yosys -q -p "read_verilog rtl/rv32_core.v rtl/rv32_decoder.v rtl/rv32_alu.v rtl/rv32_regfile.v; synth_xilinx -flatten -top rv32_core -family xc7; tee -o $(BUILD)/yosys_core.txt stat" > /dev/null
	for b in 1 2 4 8; do \
	  yosys -q -p "read_verilog rtl/can_crc15.v; chparam -set BITS_PER_CYCLE $$b can_crc15; synth_xilinx -flatten -top can_crc15 -family xc7; tee -o $(BUILD)/yosys_crc_bpc$$b.txt stat" > /dev/null; \
	done
	python3 scripts/yosys_stat.py $(BUILD)/yosys_soc.txt $(BUILD)/yosys_core.txt $(BUILD)/yosys_crc_bpc*.txt

clean:
	rm -rf $(BUILD) tb_soc.vcd
