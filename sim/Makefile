# ----------------------------------------------------------------------
# Copyright (c) 2026 VIRTUS-UFCG. All rights reserved
# VIRTUS-UFCG Confidential Proprietary
# ----------------------------------------------------------------------

.PHONY: build_ng_sim build_gw_sim build_ng_sim_debug build_gw_sim_debug build_ng_vcu118 build_gw_vcu118

build_ng_sim:
	ulimit -s unlimited
	python3 lfsr_soc.py --with-lfsr \
	--integrated-rom-size      0x10000 \
	--integrated-main-ram-size 0x10000	\
	--no-compile-gateware

build_gw_sim:
	ulimit -s unlimited
	python3 lfsr_soc.py --with-lfsr \
	--integrated-rom-size      0x10000 \
	--integrated-main-ram-size 0x10000	\
	--ram-init=demo/demo.bin

build_ng_sim_debug:
	ulimit -s unlimited
	python3 lfsr_soc.py --with-lfsr  --trace --gtkwave-savefile \
	--integrated-rom-size      0x10000 \
	--integrated-main-ram-size 0x10000	\
	--no-compile-gateware

build_gw_sim_debug:
	ulimit -s unlimited
	python3 lfsr_soc.py --with-lfsr --trace --gtkwave-savefile  \
	--integrated-rom-size      0x10000 \
	--integrated-main-ram-size 0x10000	\
	--rom-init=demo/demo.bin

build_ng_vcu118:
	python3 prototype_soc_vcu118.py --with-lfsr   \
	--integrated-rom-size      0x10000 \
	--integrated-main-ram-size 0x10000	\
	--no-compile-gateware \
	--build

build_gw_vcu118:
	python3 prototype_soc_vcu118.py --with-lfsr   \
	--integrated-rom-size      0x10000 \
	--integrated-main-ram-size 0x10000	\
	--integrated-rom-init=demo/demo.bin \
	--build
