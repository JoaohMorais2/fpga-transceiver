"""
Réplica bit a bit do transmissor atual em FPGA (lfsr_prbs + modulator).

Serve para que o modelo de referência do filtro parta exatamente dos mesmos
símbolos que o hardware entrega na saída do modulador.

Convenções (idênticas ao RTL):
  - LFSR Fibonacci com realimentação XNOR, deslocamento à direita:
        fb = ~(s[0] ^ s[t1] ^ s[t2] ...);  s = {fb, s[N-1:1]}
    taps lidos diretamente de rtl/tx/lfsr_prbs.sv.
  - Semente = 1 << (N-1); a semente é restaurada quando o contador de bits
    ultrapassa o período 2^N - 1 (mesmo comportamento do lfsr_prbs).
  - Lote de PB = N_SYM * log2(M) bits; o bit i do lote é o i-ésimo bit gerado.
  - Símbolo s do lote usa os bits [s*BPS +: BPS]; no QAM, a metade alta
    endereça o eixo I e a metade baixa o eixo Q (LUT 1D com código Gray).
  - Ordem temporal dos símbolos: lote 0 (s = 0, 1, ..., N_SYM-1), lote 1, ...
  - NORM_ENERGY: nível = round(A * 2^FRAC / sqrt(Es)) com raiz inteira
    arredondada (mesma conta do modulator.sv).
"""
import os
import re
import numpy as np

_RTL_LFSR = os.path.join(os.path.dirname(__file__), "..", "rtl", "tx", "lfsr_prbs.sv")


def lfsr_taps(order, rtl_path=_RTL_LFSR):
    """Taps secundários da realimentação XNOR para a ordem pedida (lidos do RTL)."""
    src = open(rtl_path, encoding="utf-8", errors="ignore").read()
    m = re.search(r"^\s*%d:\s*fb = ~\((.*?)\);" % order, src, re.M)
    if not m:
        raise ValueError(f"PRBS{order} não encontrado em {rtl_path}")
    t = [int(x) for x in re.findall(r"temp_state\[(\d+)\]", m.group(1))]
    assert t[0] == 0
    return t[1:]


def lfsr_batches(order, pb, n_batches):
    """Gera n_batches lotes de pb bits, como o lfsr_prbs. Retorna (bits[n,pb], finish[n])."""
    taps = lfsr_taps(order)
    period = (1 << order) - 1
    seed = 1 << (order - 1)
    state, counter = seed, 0
    bits = np.zeros((n_batches, pb), dtype=np.int64)
    fin = np.zeros(n_batches, dtype=bool)
    for b in range(n_batches):
        s = state
        for i in range(pb):
            fb = s & 1
            for t in taps:
                fb ^= (s >> t) & 1
            fb ^= 1                                   # XNOR
            bits[b, i] = fb
            s = (s >> 1) | (fb << (order - 1))
        if counter + pb >= period:
            state, counter, fin[b] = seed, 0, True   # restaura a SEED no fim do período
        else:
            state, counter = s, counter + pb
    return bits, fin


def isqrt_round(n, d):
    """round(sqrt(n/d)) só com inteiros (mesmo algoritmo do modulator.sv)."""
    lo, hi = 0, 1
    while hi * hi * d <= n:
        hi *= 2
    while hi - lo > 1:
        mid = (lo + hi) // 2
        if mid * mid * d <= n:
            lo = mid
        else:
            hi = mid
    if (2 * lo + 1) ** 2 * d <= 4 * n:
        lo += 1
    return lo


def gray2bin(g):
    b = 0
    while g:
        b ^= g
        g >>= 1
    return b


def level_lut(M, is_qam=True, frac=0, norm=False):
    """LUT 1D indexada pelo rótulo Gray (como lut_1d do modulator.sv)."""
    bps = int(np.log2(M))
    k = bps // 2 if is_qam else bps
    L = 1 << k
    es_num = 2 * (M - 1) if is_qam else M * M - 1      # Es = es_num / 3
    lut = np.zeros(L, dtype=np.int64)
    for g in range(L):
        a = 2 * gray2bin(g) - (L - 1)
        if norm:
            mag = isqrt_round(3 * a * a * (1 << (2 * frac)), es_num)
            lut[g] = -mag if a < 0 else mag
        else:
            lut[g] = a * (1 << frac)
    return lut


def modulate(bits, M, n_sym, is_qam=True, frac=0, norm=False):
    """Mapeia lotes de bits em símbolos inteiros (I, Q), como o modulator.sv."""
    bps = int(np.log2(M))
    k = bps // 2 if is_qam else bps
    lut = level_lut(M, is_qam, frac, norm)
    weights = 1 << np.arange(bps)
    sym_bits = bits.reshape(-1, n_sym, bps)            # [lote, s, bit]
    idx = (sym_bits * weights).sum(axis=2).reshape(-1)  # índice do símbolo, em ordem temporal
    if is_qam:
        I = lut[idx >> k]
        Q = lut[idx & ((1 << k) - 1)]
    else:
        I = lut[idx]
        Q = np.zeros_like(I)
    return I, Q


def tx_symbols(order=15, M=16, n_sym=8, is_qam=True, norm=True, sym_width=16,
               n_symbols=None):
    """Símbolos inteiros da saída do modulador + fator de escala (2^-FRAC)."""
    frac = sym_width - 2 if norm else 0
    bps = int(np.log2(M))
    pb = n_sym * bps
    if n_symbols is None:
        n_batches = -(-((1 << order) - 1) // pb)       # um período completo
    else:
        n_batches = -(-n_symbols // n_sym)
    bits, _ = lfsr_batches(order, pb, n_batches)
    I, Q = modulate(bits, M, n_sym, is_qam, frac, norm)
    if n_symbols is not None:
        I, Q = I[:n_symbols], Q[:n_symbols]
    return I, Q, frac


if __name__ == "__main__":
    # Autoteste contra os valores observados na placa (PRBS7, 16-QAM, N_SYM=8)
    bits, fin = lfsr_batches(7, 32, 4)
    word0 = int(sum(int(b) << i for i, b in enumerate(bits[0])))
    I, Q = modulate(bits, 16, 8)
    print(f"Lote 0 = 0x{word0:08x} (placa: 0xd875e7df)")
    print("Símbolos:", list(zip(I[:4].tolist(), Q[:4].tolist())), "(placa: (1,1) (1,-1) (-1,1) (1,3))")
    print("Finish:", fin.tolist())
    print("LUT 16-QAM normalizada Q2.14:", level_lut(16, True, 14, True).tolist())
