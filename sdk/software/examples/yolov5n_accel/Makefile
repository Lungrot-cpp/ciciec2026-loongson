APP ?= first_conv

ifeq ($(APP),multilayer)
TARGET = yolov5n_multilayer
C_SRCS := ./main_multilayer.c
else ifeq ($(APP),soc_smoke)
TARGET = yolov5n_soc_smoke
C_SRCS := ./main_soc_smoke.c
else
TARGET = yolov5n_accel
C_SRCS := ./main.c
endif

CFLAGS += -O3 -g

OBJDIR = obj
COMMON_DIR = ../../bsp
GCC_DIR=../../../toolchains/loongson-gnu-toolchain-8.3-x86_64-loongarch32r-linux-gnusf-v2.0
PICOLIBC_DIR=../../../toolchains/picolibc
COPY_OUTPUT ?= 0
include ../../bsp/common.mk

VIVADO ?= vivado
PYTHON ?= python
HOST_CURDIR ?= $(CURDIR)

.PHONY: conv_sim conv_dma_sim export_yolov5n prepare_first_conv first_conv_sim conv2d_soc_image conv2d_soc_sim soc_sim multilayer_soc_image multilayer_soc_sim soc_smoke_image soc_smoke_sim pipeline_sim

conv_sim:
	$(VIVADO) -mode batch -source run_conv2d_int8_example.tcl

conv_dma_sim:
	$(VIVADO) -mode batch -source run_conv2d_dma_example.tcl

export_yolov5n:
	$(PYTHON) export_yolov5n.py --checkpoint models/yolov5n.pt --out-dir obj/yolov5n_export

prepare_first_conv:
	$(PYTHON) prepare_yolov5n_first_conv.py --checkpoint models/yolov5n.pt --out-dir obj/yolov5n_first_conv
	$(PYTHON) make_first_conv_header.py

first_conv_sim:
	$(VIVADO) -mode batch -source run_yolov5n_first_conv_example.tcl

pipeline_sim:
	$(VIVADO) -mode batch -source run_conv2d_pipeline_example.tcl

conv2d_soc_image: $(TARGET)
	@echo "YOLOv5n conv2d SoC software image is ready: obj/axi_ram.mif"
	@echo "Next, run run_conv2d_soc_example.tcl in a Vivado environment."

soc_sim: conv2d_soc_sim

conv2d_soc_sim: $(TARGET)
	@if command -v $(VIVADO) >/dev/null 2>&1; then \
		$(VIVADO) -mode batch -source run_conv2d_soc_example.tcl; \
	else \
		host_curdir="$(HOST_CURDIR)"; \
		if command -v wslpath >/dev/null 2>&1; then \
			host_curdir=$$(wslpath -w "$(CURDIR)" | sed 's#\\#/#g'); \
		fi; \
		echo "Vivado was not found in this shell PATH."; \
		echo "YOLOv5n conv2d SoC software image is ready: obj/axi_ram.mif"; \
		echo "Run the simulation from Windows Vivado Tcl Console:"; \
		echo "  cd $$host_curdir"; \
		echo "  source run_conv2d_soc_example.tcl"; \
	fi

multilayer_soc_image:
	$(MAKE) APP=multilayer conv2d_soc_image

multilayer_soc_sim:
	$(MAKE) APP=multilayer conv2d_soc_sim

soc_smoke_image:
	$(MAKE) APP=soc_smoke conv2d_soc_image

soc_smoke_sim:
	$(MAKE) APP=soc_smoke conv2d_soc_sim
