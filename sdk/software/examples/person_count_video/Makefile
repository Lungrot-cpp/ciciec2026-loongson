TARGET = person_count_video

CFLAGS += -O3 -g

C_SRCS := ./main.c

OBJDIR = obj
COMMON_DIR = ../../bsp
GCC_DIR=../../../toolchains/loongson-gnu-toolchain-8.3-x86_64-loongarch32r-linux-gnusf-v2.0
PICOLIBC_DIR=../../../toolchains/picolibc
COPY_OUTPUT ?= 0
include ../../bsp/common.mk

.PHONY: person_count_video_soc_image

person_count_video_soc_image: $(TARGET)
	@echo "Person-count video SoC image is ready: obj/axi_ram.mif"
