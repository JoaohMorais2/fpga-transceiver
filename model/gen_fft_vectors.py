"""
Gera os vetores de teste do RTL fft_r2sdf (tb/fft_r2sdf_tb.sv).

Para cada configuração em CONFIGS cria tb/vectors/<nome>/ com:
  tw.mem   twiddles {im, re} (conjugados se DIT) - ROM do RTL
  in.mem   entrada {im, re}, N_BLOCKS blocos de N amostras
  out.mem  saída esperada {im, re} (fxp_fft, bit a bit)
  cfg.txt  parâmetros para o run.py (-G)

Blocos: impulso, ruído de amplitude média e ruído de amplitude cheia (força
saturação). Na FFT (DIF) a entrada é natural e a saída bit-reversa; na IFFT
(DIT) é o contrário, como no encadeamento do filtro.

Uso:  python gen_fft_vectors.py            (a partir de model/)
"""
import os
import numpy as np
from fxp_fft import twiddles, fft_dif, ifft_dit


def write_mem(path, re, im, bits):
    """Uma palavra por linha: {im, re}, cada parte com `bits` bits (complemento de 2).
    Mesmo formato de fft_filter_ref.write_mem, sem depender do OptiCommPy."""
    m, w = (1 << bits) - 1, (2 * bits + 3) // 4
    with open(path, "w", encoding="utf-8") as f:
        for r, i in zip(re, im):
            f.write(f"{((int(i) & m) << bits) | (int(r) & m):0{w}x}\n")

ROOT = os.path.abspath(os.path.join(os.path.dirname(os.path.abspath(__file__)), ".."))
VEC_DIR = os.path.join(ROOT, "tb", "vectors")

# nome: (N, DATA_BITS, TW_BITS, DIT, SCALE_MASK)
CONFIGS = {
    "fft8_dif":      (8,    18, 12, 0, 0b111),
    "fft64_dif":     (64,   18, 12, 0, 0b111111),
    "fft64_dit":     (64,   18, 12, 1, 0b000000),
    "fft256_dif":    (256,  16, 14, 0, 0b00001111),
    "fft2048_dif":   (2048, 18, 12, 0, 0b00000111111),   # FFT_SCALE do filtro (model/out)
    "fft2048_dit":   (2048, 18, 12, 1, 0b00000001111),   # IFFT_SCALE do filtro
}
N_BLOCKS = 3


def make_input(n, data_bits, rng):
    full = (1 << (data_bits - 1)) - 1
    imp_r = np.zeros(n, dtype=np.int64)
    imp_i = np.zeros(n, dtype=np.int64)
    imp_r[1] = full // 2                                # impulso deslocado
    med = full >> int(np.log2(n) // 2 + 1)
    r1, i1 = rng.integers(-med, med + 1, n), rng.integers(-med, med + 1, n)
    r2, i2 = rng.integers(-full - 1, full + 1, n), rng.integers(-full - 1, full + 1, n)
    return np.stack([imp_r, r1, r2]), np.stack([imp_i, i1, i2])


def main():
    rng = np.random.default_rng(2026)
    for name, (n, db, tb, dit, mask) in CONFIGS.items():
        d = os.path.join(VEC_DIR, name)
        os.makedirs(d, exist_ok=True)
        L = int(np.log2(n))
        scale = [bool((mask >> s) & 1) for s in range(L)]
        xr, xi = make_input(n, db, rng)
        f = ifft_dit if dit else fft_dif
        yr, yi, sat = f(xr, xi, db, tb, scale)
        wr, wi = twiddles(n, tb, inverse=bool(dit))
        write_mem(os.path.join(d, "tw.mem"), wr, wi, tb)
        write_mem(os.path.join(d, "in.mem"), xr.reshape(-1), xi.reshape(-1), db)
        write_mem(os.path.join(d, "out.mem"), yr.reshape(-1), yi.reshape(-1), db)
        with open(os.path.join(d, "cfg.txt"), "w", encoding="utf-8") as fh:
            fh.write(f"N={n} DATA_BITS={db} TW_BITS={tb} DIT={dit} SCALE_MASK={mask} N_BLOCKS={N_BLOCKS}\n")
        n_sat = getattr(sat, "count", sat)
        print(f"{name:12s} N={n:5d} {'DIT' if dit else 'DIF'} dados={db} tw={tb} "
              f"escala={mask:0{L}b} saturações={n_sat}")


if __name__ == "__main__":
    main()
