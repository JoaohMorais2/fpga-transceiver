# Copyright to Cognisea. All rights reserved.
# Author     : VIRTUS
# Description: Script for RTL simulation with ModelSim

import os

# Block Name
block = "modulator"

# Folders for the files (Atualizado para a nova estrutura)
src_dirs = ["rtl", "rtl/tx", "rtl/bus"]
tb_dir   = os.path.join("..", "tb")

# Library creation and mapping in ModelSim
def setup_library(block):
    print(f"[INFO] Creating library {block}...")
    os.system(f"vlib {block}")
    os.system(f"vmap work {block}")

# Compilation of RTL files (Adaptado para compilar múltiplas pastas)
def compile_rtl(src_dirs):
    for d in src_dirs:
        print(f"[INFO] Compiling RTL files in folder {d}...")
        if os.path.exists(d):
            os.system(f"vlog {d}/*.sv")
        else:
            print(f"[ERROR] Folder {d} does not exist.")
            exit(1)

# Removal of old files
def cleanup(block):
    for ext in ["vvp", "vcd"]:
        file = f"{block}_tb.{ext}"
        if os.path.exists(file):
            print(f"[INFO] Removing old file: {file}")
            os.remove(file)

# Compilation of the testbench (tb)
def compile_testbench(tb_dir, block):
    print(f"[INFO] Compiling the testbench in folder {tb_dir}...")
    testbench_file = os.path.join(tb_dir, f"{block}_tb.sv")
    if os.path.exists(testbench_file):
        os.system(f"vlog -sv {testbench_file}")
    else:
        print(f"[ERROR] File {testbench_file} does not exist.")
        exit(1)

# Running the simulation (console mode)
def run_simulation_console(block):
    print(f"[INFO] Running simulation in console mode...")
    os.system(f"vsim -c -do \"run -all\" {block}_tb")

# Running the simulation with graphical interface
def run_simulation_gui(block):
    print(f"[INFO] Running simulation with graphical interface...")
    os.system(f"vsim {block}_tb")
    os.system(f"add wave -r {block}_tb/*")

# Main flow
def main():
    print("[INFO] Starting the simulation flow...")
    setup_library(block)
    compile_rtl(src_dirs)
    cleanup(block)
    compile_testbench(tb_dir, block)
    run_simulation_console(block)
    run_simulation_gui(block)
    print("[INFO] Flow completed successfully!")

if __name__ == "__main__":
    main()