# Copyright to Cognisea. All rights reserved.
# Author     : VIRTUS
# Description: Script for RTL simulation with ModelSim / QuestaSim
#
# Uso (a partir da pasta sim/):
#   python run.py                      -> regressão em console (todas as configs de CONFIGS)
#   python run.py --gui                -> abre a GUI com a primeira config
#   python run.py --block modulator    -> roda outro testbench (tb/<block>_tb.sv), config default
#   python run.py --block fft_r2sdf    -> FFT/IFFT R2SDF, uma config por pasta em tb/vectors/
#                                         (vetores gerados por model/gen_fft_vectors.py)

import os
import sys
import subprocess

# Block Name (testbench = tb/<block>_tb.sv, top = <block>_tb)
block = "lfsr_wb_top"
if "--block" in sys.argv:
    block = sys.argv[sys.argv.index("--block") + 1]

# Raiz do repositório = pasta acima de sim/ (evita compilar a cópia duplicada sim/rtl/)
ROOT     = os.path.abspath(os.path.join(os.path.dirname(os.path.abspath(__file__)), ".."))
src_dirs = [os.path.join(ROOT, d) for d in ["rtl", os.path.join("rtl", "tx"), os.path.join("rtl", "bus"), os.path.join("rtl", "dsp")]]
tb_dir   = os.path.join(ROOT, "tb")

# Configurações da regressão (generics -G repassados ao vsim)
CONFIGS = [
    {"MOD_TYPE": '"qam"', "M": 16, "N_SYM": 8, "PRBS_ORDER": 7},   # 32 bits/ciclo
    {"MOD_TYPE": '"qam"', "M": 64, "N_SYM": 8, "PRBS_ORDER": 7},   # 48 bits/ciclo (usa DATA_HI)
    {"MOD_TYPE": '"qam"', "M": 4,  "N_SYM": 4, "PRBS_ORDER": 9},   # 8 bits/ciclo
    {"MOD_TYPE": '"pam"', "M": 4,  "N_SYM": 1, "PRBS_ORDER": 7},   # 2 bits/ciclo
    {"MOD_TYPE": '"qam"', "M": 16, "N_SYM": 8, "PRBS_ORDER": 15, "N_RUNS": 1},
    # Energia média unitária (Q2.14)
    {"MOD_TYPE": '"qam"', "M": 16,  "N_SYM": 8, "PRBS_ORDER": 7, "NORM_ENERGY": 1, "FRAC_BITS": 14},
    {"MOD_TYPE": '"qam"', "M": 64,  "N_SYM": 8, "PRBS_ORDER": 9, "NORM_ENERGY": 1, "FRAC_BITS": 14},
    {"MOD_TYPE": '"qam"', "M": 256, "N_SYM": 4, "PRBS_ORDER": 9, "NORM_ENERGY": 1, "FRAC_BITS": 14},
    {"MOD_TYPE": '"pam"', "M": 8,   "N_SYM": 4, "PRBS_ORDER": 7, "NORM_ENERGY": 1, "FRAC_BITS": 14},
]


# FFT R2SDF: uma config por pasta de vetores (cfg.txt traz os parâmetros)
def fft_configs():
    vec_root = os.path.join(tb_dir, "vectors")
    cfgs = []
    if os.path.isdir(vec_root):
        for name in sorted(os.listdir(vec_root)):
            cfg_file = os.path.join(vec_root, name, "cfg.txt")
            if not os.path.exists(cfg_file):
                continue
            with open(cfg_file) as f:
                cfg = dict(kv.split("=") for kv in f.read().split())
            cfg["VEC_DIR"] = '"' + os.path.join(vec_root, name).replace(os.sep, "/") + '"'
            cfgs.append(cfg)
    if not cfgs:
        print("[ERROR] Nenhum vetor em tb/vectors/. Rode: python ../model/gen_fft_vectors.py")
        sys.exit(1)
    return cfgs


def run(cmd):
    print("[CMD] " + " ".join(cmd))
    return subprocess.run(cmd, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)


# Library creation and mapping in ModelSim
def setup_library(block):
    print(f"[INFO] Creating library {block}...")
    run(["vlib", block])
    run(["vmap", "work", block])


# Compilation of RTL files (múltiplas pastas)
def compile_rtl(src_dirs):
    for d in src_dirs:
        print(f"[INFO] Compiling RTL files in folder {d}...")
        if not os.path.exists(d):
            print(f"[ERROR] Folder {d} does not exist.")
            sys.exit(1)
        files = sorted(os.path.join(d, f) for f in os.listdir(d) if f.endswith(".sv"))
        r = run(["vlog", "-sv"] + files)
        print(r.stdout)
        if r.returncode != 0:
            print("[ERROR] RTL compilation failed.")
            sys.exit(1)


# Compilation of the testbench (tb)
def compile_testbench(tb_dir, block):
    print(f"[INFO] Compiling the testbench in folder {tb_dir}...")
    testbench_file = os.path.join(tb_dir, f"{block}_tb.sv")
    if not os.path.exists(testbench_file):
        print(f"[ERROR] File {testbench_file} does not exist.")
        sys.exit(1)
    r = run(["vlog", "-sv", testbench_file])
    print(r.stdout)
    if r.returncode != 0:
        print("[ERROR] Testbench compilation failed.")
        sys.exit(1)


def generics(cfg):
    return [f"-G{k}={v}" for k, v in cfg.items()]


# Running the simulation (console mode) - retorna True se passou
def run_simulation_console(block, cfg):
    print(f"[INFO] Running simulation in console mode: {cfg}")
    r = run(["vsim", "-c", "-do", "run -all; quit -f"] + generics(cfg) + [f"{block}_tb"])
    print(r.stdout)
    ok = ("TESTE PASSOU" in r.stdout) and ("Fatal" not in r.stdout) and ("Error:" not in r.stdout)
    return ok


# Running the simulation with graphical interface
def run_simulation_gui(block, cfg):
    print(f"[INFO] Running simulation with graphical interface: {cfg}")
    subprocess.run(["vsim", "-voptargs=+acc", "-do", "add wave -r /*; run -all"]
                   + generics(cfg) + [f"{block}_tb"])


# Main flow
def main():
    print("[INFO] Starting the simulation flow...")
    setup_library(block)
    compile_rtl(src_dirs)
    compile_testbench(tb_dir, block)

    if block == "lfsr_wb_top":
        configs = CONFIGS
    elif block == "fft_r2sdf":
        configs = fft_configs()
    else:
        configs = [{}]

    if "--gui" in sys.argv:
        run_simulation_gui(block, configs[0])
        return

    results = [(cfg, run_simulation_console(block, cfg)) for cfg in configs]

    print("=" * 70)
    for cfg, ok in results:
        print(f"[{'PASS' if ok else 'FAIL'}] {cfg}")
    print("=" * 70)
    if not all(ok for _, ok in results):
        sys.exit(1)
    print("[INFO] Flow completed successfully!")


if __name__ == "__main__":
    main()
