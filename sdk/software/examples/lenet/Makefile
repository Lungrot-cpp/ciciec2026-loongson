TARGET = lenet

CFLAGS += -O3 -g

C_SRCS := ./main.c


OBJDIR = obj
COMMON_DIR = ../../bsp
GCC_DIR=../../../toolchains/loongson-gnu-toolchain-8.3-x86_64-loongarch32r-linux-gnusf-v2.0
PICOLIBC_DIR=../../../toolchains/picolibc
COPY_OUTPUT ?= 0
include ../../bsp/common.mk

VIVADO ?= vivado
IMAGE_INDEX ?= 0
IMAGE_FILE ?=
IMAGE_TARGET ?=
IMAGE_INVERT ?= 0
LENET_TCLARGS := $(IMAGE_INDEX)
ifneq ($(strip $(IMAGE_FILE)),)
LENET_TCLARGS := --image-file $(IMAGE_FILE)
ifneq ($(strip $(IMAGE_TARGET)),)
LENET_TCLARGS += --target $(IMAGE_TARGET)
endif
ifneq ($(strip $(IMAGE_INVERT)),0)
LENET_TCLARGS += --invert
endif
endif
HOST_CURDIR ?= $(CURDIR)
.PHONY: sim_core lenet_fixed_sim lenet_soc_image lenet_soc_sim soc_sim lenet_ip_synth lenet_ip_package
sim_core: lenet_fixed_sim

lenet_fixed_sim:
	$(VIVADO) -mode batch -source run_lenet_fixed_example.tcl -tclargs $(LENET_TCLARGS)


soc_sim: lenet_soc_sim

lenet_soc_image: $(TARGET)
	@echo "LeNet SoC software image is ready: obj/axi_ram.mif"
	@echo "Next, run run_lenet_soc_example.tcl in a Vivado environment."

lenet_soc_sim: $(TARGET)
	@if command -v $(VIVADO) >/dev/null 2>&1; then \
		$(VIVADO) -mode batch -source run_lenet_soc_example.tcl; \
	else \
		host_curdir="$(HOST_CURDIR)"; \
		if command -v wslpath >/dev/null 2>&1; then \
			host_curdir=$$(wslpath -w "$(CURDIR)" | sed 's#\\#/#g'); \
		fi; \
		echo "Vivado was not found in this shell PATH."; \
		echo "LeNet SoC software image is ready: obj/axi_ram.mif"; \
		echo "Run the simulation from Windows Vivado Tcl Console:"; \
		echo "  cd $$host_curdir"; \
		echo "  source run_lenet_soc_example.tcl"; \
	fi
lenet_ip_synth:
	$(VIVADO) -mode batch -source ../../../../fpga/synth_lenet_ip.tcl

lenet_ip_package:
	$(VIVADO) -mode batch -source ../../../../fpga/package_lenet_ip.tcl
