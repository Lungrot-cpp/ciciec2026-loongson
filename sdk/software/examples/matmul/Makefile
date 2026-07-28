TARGET = matmul

# Default build is the full board/evaluation workload.
MATMUL_GROUP_NUM ?= 5000
MATMUL_SIM_GROUP_NUM ?= 20
MATMUL_VERBOSE_LOAD ?= 0
MATMUL_DEBUG_PRINT ?= 0
CFLAGS += -O3 -g -DMATMUL_GROUP_NUM=$(MATMUL_GROUP_NUM) -DMATMUL_VERBOSE_LOAD=$(MATMUL_VERBOSE_LOAD) -DMATMUL_DEBUG_PRINT=$(MATMUL_DEBUG_PRINT)

.PHONY: sim board sim10 sim20 sim50 sim100 sim200 board5000
sim: sim20

sim10:
	$(MAKE) clean
	$(MAKE) all MATMUL_GROUP_NUM=10

sim20:
	$(MAKE) clean
	$(MAKE) all MATMUL_GROUP_NUM=$(MATMUL_SIM_GROUP_NUM)

sim50:
	$(MAKE) clean
	$(MAKE) all MATMUL_GROUP_NUM=50

sim100:
	$(MAKE) clean
	$(MAKE) all MATMUL_GROUP_NUM=100

sim200:
	$(MAKE) clean
	$(MAKE) all MATMUL_GROUP_NUM=200

board board5000:
	$(MAKE) clean
	$(MAKE) all MATMUL_GROUP_NUM=5000

C_SRCS := $(wildcard ./*.c )

OBJDIR = obj
COMMON_DIR = ../../bsp
GCC_DIR=../../../toolchains/loongson-gnu-toolchain-8.3-x86_64-loongarch32r-linux-gnusf-v2.0
PICOLIBC_DIR=../../../toolchains/picolibc
include ../../bsp/common.mk
