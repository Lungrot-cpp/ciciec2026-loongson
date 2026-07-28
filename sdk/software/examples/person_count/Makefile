TARGET = person_count

CFLAGS += -O3 -g

C_SRCS := ./main.c

OBJDIR = obj
COMMON_DIR = ../../bsp
GCC_DIR=../../../toolchains/loongson-gnu-toolchain-8.3-x86_64-loongarch32r-linux-gnusf-v2.0
PICOLIBC_DIR=../../../toolchains/picolibc
COPY_OUTPUT ?= 0
include ../../bsp/common.mk

VIVADO ?= vivado
HOST_CURDIR ?= $(CURDIR)

.PHONY: sim_core person_count_core_sim person_count_soc_image person_count_soc_sim soc_sim
sim_core: person_count_core_sim

person_count_core_sim:
	$(VIVADO) -mode batch -source run_person_count_core.tcl

person_count_soc_image: $(TARGET)
	@echo "Person-count SoC software image is ready: obj/axi_ram.mif"
	@echo "Next, run run_person_count_soc_example.tcl in a Vivado environment."

soc_sim: person_count_soc_sim

person_count_soc_sim: $(TARGET)
	@if command -v $(VIVADO) >/dev/null 2>&1; then \
		$(VIVADO) -mode batch -source run_person_count_soc_example.tcl; \
	else \
		host_curdir="$(HOST_CURDIR)"; \
		if command -v wslpath >/dev/null 2>&1; then \
			host_curdir=$$(wslpath -w "$(CURDIR)" | sed 's#\\#/#g'); \
		fi; \
		echo "Vivado was not found in this shell PATH."; \
		echo "Person-count SoC software image is ready: obj/axi_ram.mif"; \
		echo "Run the simulation from Windows Vivado Tcl Console:"; \
		echo "  cd $$host_curdir"; \
		echo "  source run_person_count_soc_example.tcl"; \
	fi
