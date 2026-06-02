TARGET = user-sample

CFLAGS += -O3 -g
# SIM_FIX: keep the default local simulation aligned with sim/matmul_flow_tb.v; override to 5000 for full evaluation.
MATMUL_GROUP_NUM ?= 50
CFLAGS += -DMATMUL_GROUP_NUM=$(MATMUL_GROUP_NUM)

C_SRCS := $(wildcard ./*.c )

OBJDIR = obj
COMMON_DIR = ../../bsp
GCC_DIR=../../../toolchains/loongson-gnu-toolchain-8.3-x86_64-loongarch32r-linux-gnusf-v2.0
PICOLIBC_DIR=../../../toolchains/picolibc
include ../../bsp/common.mk
