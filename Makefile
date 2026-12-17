# =============================================================================
# systolic-accel — top-level Makefile.  Run everything from the repo root.
#
#   make lint                     Verilator lint of the accelerator RTL
#   make unit [BLOCK=pe]          cocotb unit tests (tb/unit/test_*.py)
#   make formal [JOB=pe]          SymbiYosys proofs (formal/*.sby)
#   make uvm  [TEST=..] [SEED=..] [CDC=1] [WAVES=1]   one UVM test
#   make regress [CDC=1]          every UVM test x several seeds
#   make sw                       build sw/build/firmware.hex
#   make soc  [WAVES=1]           full SoC sim: RISC-V runs sw/main.c
#   make waves                    open the last UVM waveform
#   make ci                       what CI runs
#   make clean
# =============================================================================

SHELL     := /bin/bash
BUILD     := build
PYTHON    ?= .venv/bin/python
UVM_HOME  ?= third_party/uvm-core/src
VERILATOR ?= verilator

VFLAGS := -Wno-fatal -Wno-lint -Wno-style
LINT_FLAGS ?= -Wall -Wno-fatal          # Phase 6: drop -Wno-fatal so lint can fail CI

# ---------------------------------------------------------------- lint
lint:
	$(VERILATOR) --lint-only $(LINT_FLAGS) -f rtl/accel.f --top-module accel_top
	$(VERILATOR) --lint-only $(LINT_FLAGS) -f rtl/accel.f --top-module accel_subsys

# ---------------------------------------------------------------- unit (cocotb)
unit:
	$(PYTHON) -m pytest -v tb/unit/$(if $(BLOCK),test_$(BLOCK).py)

# ---------------------------------------------------------------- formal
SBY_JOBS := $(if $(JOB),formal/$(JOB).sby,$(wildcard formal/*.sby))
formal:
	@set -e; for j in $(SBY_JOBS); do \
	  echo "=== $$j"; (cd formal && sby -f $$(basename $$j)); \
	done

# ---------------------------------------------------------------- UVM
TEST ?= accel_smoke_test
SEED ?= 1
CDC  ?= 0
UVM_DIR  := $(BUILD)/uvm$(if $(filter 1,$(CDC)),_cdc)
UVM_BIN  := $(UVM_DIR)/obj/Vtb_top
UVM_SRCS := $(UVM_HOME)/uvm_pkg.sv -f rtl/accel.f \
            tb/uvm/bus_tb_if.sv tb/uvm/accel_tb_pkg.sv tb/uvm/tb_top.sv
UVM_DEPS := $(wildcard rtl/*.sv rtl/cdc/*.sv tb/uvm/*.sv tb/uvm/*/*.sv) rtl/accel.f

$(UVM_BIN): $(UVM_DEPS)
	@test -d $(UVM_HOME) || { echo "UVM not found at $(UVM_HOME). See docs/ROADMAP.md Step 0.3"; exit 1; }
	$(VERILATOR) --binary --timing -j 0 $(VFLAGS) --trace-fst \
	  +define+UVM_NO_DPI $(if $(filter 1,$(CDC)),+define+CDC_DUT) \
	  +incdir+$(UVM_HOME) +incdir+tb/uvm \
	  $(UVM_SRCS) --top-module tb_top --Mdir $(UVM_DIR)/obj

uvm-build: $(UVM_BIN)

uvm: $(UVM_BIN)
	cd $(UVM_DIR) && ./obj/Vtb_top +UVM_TESTNAME=$(TEST) +verilator+seed+$(SEED) \
	  $(if $(WAVES),+WAVES) $(PLUSARGS) 2>&1 | tee $(TEST)_$(SEED).log

TESTS ?= accel_smoke_test accel_random_test accel_corner_test
SEEDS ?= 1 2 3 4 5
regress: $(UVM_BIN)
	scripts/regress.sh $(UVM_DIR) "$(TESTS)" "$(SEEDS)"

waves:
	gtkwave $(UVM_DIR)/waves.fst &

# ---------------------------------------------------------------- SoC
sw:
	$(MAKE) -C sw

SOC_BIN := $(BUILD)/soc/obj/Vtb_soc
soc: sw
	@test -f third_party/picorv32/picorv32.v || { echo "PicoRV32 missing. See docs/ROADMAP.md Step 5.1"; exit 1; }
	$(VERILATOR) --binary --timing -j 0 $(VFLAGS) --trace-fst \
	  -f rtl/soc.f tb/soc/tb_soc.sv --top-module tb_soc --Mdir $(BUILD)/soc/obj
	$(SOC_BIN) $(if $(WAVES),+WAVES)

# ---------------------------------------------------------------- misc
ci: lint unit formal regress

clean:
	rm -rf $(BUILD) formal/*/ sw/build

.PHONY: lint unit formal uvm uvm-build regress waves sw soc ci clean
