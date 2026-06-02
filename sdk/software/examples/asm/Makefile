TARGET = user-sample

CFLAGS += -O3 -g
# Default local simulation is 50 groups. For full 5k-group evaluation, build with:
#   make MATMUL_GROUP_NUM=5000
# The simulation +GROUPS value must match this compile-time value.
MATMUL_GROUP_NUM ?= 50
CFLAGS += -DMATMUL_GROUP_NUM=$(MATMUL_GROUP_NUM)

C_SRCS := $(wildcard ./*.c )

OBJDIR = obj
COMMON_DIR = ../../bsp
GCC_DIR=../../../toolchains/loongson-gnu-toolchain-8.3-x86_64-loongarch32r-linux-gnusf-v2.0
PICOLIBC_DIR=../../../toolchains/picolibc
include ../../bsp/common.mk
