# LeNet IP constraints
#
# The first-stage LeNet IP is internal to soc_top and does not add board pins.
# It is clocked by the SoC system clock through the AXI slave wrapper.
# Board-level clock, reset, UART, memory, LEDs, switches, and video pins remain
# constrained by fpga/constraints/soc.xdc.
#
# For out-of-context synthesis, fpga/synth_lenet_ip.tcl creates a virtual clock
# on the lenet_axi_slave aclk port. Keep this file with the full-SoC constraint
# set to document that no extra LeNet-specific physical pin constraints are
# required at this stage.
