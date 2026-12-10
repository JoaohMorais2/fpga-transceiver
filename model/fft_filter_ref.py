#!/usr/bin/env python3
"""
Modelo de referência do formatador de pulso RRC por convolução rápida
(overlap-save com FFT/IFFT), para orientar a implementação em FPGA.

Usa o OptiCommPy como referência de ponto flutuante:
  - optic.dsp.core.rrcFilterTaps     -> coeficientes do RRC (eixo de tempo exato)
  - optic.dsp.core.pulseShape        -> alternativa (--pulse pulseshape), ver nota no relatório
  - optic.dsp.core.upsample          -> inserção de SpS-1 zeros
  - optic.dsp.core.firFilter         -> convolução direta (golden)
  - optic.dsp.core.blockwiseFFTConv  -> overlap-save com FFT (golden do algoritmo)

e compara com um overlap-save em ponto fixo (fxp_fft.py), que é o que o RTL fará.

Decisões que o script entrega:
  1. Custo (multiplicações/amostra) de FIR direto, polifásico e overlap-save
     para cada tamanho de FFT, e a NFFT recomendada.
  2. Escalonamento por estágio (quais estágios dividem por 2) sem overflow.
  3. Larguras de bits (dados internos, twiddles, H[k]) para atingir a SNR-alvo.
  4. ROMs (.mem) de twiddles e de H[k], parâmetros (.svh) e vetores de teste.
  5. Verificação do sinal: EVM após o filtro casado (RRC no receptor).

Uso:
  pip install OptiCommPy
  python3 fft_filter_ref.py --mod-m 16 --sps 4 --ntaps 257 --rolloff 0.1
"""
import argparse
import os
import sys
import numpy as np

try:
    from optic.dsp.core import pulseShape, upsample, firFilter, blockwiseFFTConv, rrcFilterTaps
    from optic.utils import parameters
except ImportError:
    sys.exit("OptiCommPy não encontrado. Instale com: pip install OptiCommPy")

from hw_tx import tx_symbols
from fxp_fft import fft_dif, ifft_dit, bitrev_indices, twiddles, Sat, rshift_round


# ----------------------------------------------------------------------------
# Referências em ponto flutuante (OptiCommPy)
# ----------------------------------------------------------------------------
def rrc_pulse(sps, ntaps, rolloff, source="exact"):
    """
    Coeficientes do RRC com soma = SpS (ganho unitário por símbolo após o upsampling,
    mesma convenção dos exemplos do OptiCommPy).

    source="exact": rrcFilterTaps no eixo t = (n - (K-1)/2) / SpS (simétrico, passo 1/SpS).
    source="pulseshape": pulseShape do OptiCommPy. Ele monta o eixo com
        linspace(-K // 2, K // 2, K); em Python -K // 2 arredonda para baixo
        (ex.: -257 // 2 = -129), o que desloca o pulso e altera o passo.
    """
    if source == "pulseshape":
        p = parameters()
        p.pulseType = "rrc"
        p.SpS = sps
        p.nFilterTaps = ntaps
        p.rollOff = rolloff
        return pulseShape(p) * sps
    t = (np.arange(ntaps) - (ntaps - 1) / 2) / sps
    h = rrcFilterTaps(t, rolloff, 1)
    return h / np.sum(h) * sps


# ----------------------------------------------------------------------------
# Overlap-save em ponto fixo (modelo do hardware)
# ----------------------------------------------------------------------------
def quantize_H(h, nfft, h_bits):
    """H[k] = FFT do pulso com zeros, quantizado com expoente e_h (potência de 2)."""
    H = np.fft.fft(np.pad(h, (0, nfft - len(h))))
    full = (1 << (h_bits - 1)) - 1
    e_h = int(np.floor(np.log2(full / np.max(np.abs(H)))))
    Hq = np.round(H * 2.0**e_h)
    return Hq.real.astype(np.int64), Hq.imag.astype(np.int64), e_h


def ols_fxp(xr, xi, h, nfft, data_bits, tw_bits, h_bits, scale_f, scale_i):
    """
    Overlap-save em ponto fixo, com o mesmo alinhamento do blockwiseFFTConv.
    Se sum(scale_f) + sum(scale_i) = log2(nfft) - g, a saída sai com g bits
    fracionários a mais que a entrada (valor real = y / 2^(FRAC + g)).
    """
    L = len(xr)
    K = len(h)
    D = (K - 1) // 2
    hop = nfft - K + 1
    n_blocks = int(np.ceil((L + K - 1) / hop))
    pad_end = n_blocks * hop + (K - 1) - L + D
    xr_p = np.pad(xr, (K - 1, pad_end))
    xi_p = np.pad(xi, (K - 1, pad_end))
    idx = np.arange(n_blocks)[:, None] * hop + np.arange(nfft)[None, :]
    br, bi = xr_p[idx], xi_p[idx]

    sat_f = Sat(data_bits)
    Xr, Xi, _ = fft_dif(br, bi, data_bits, tw_bits, scale_f, sat_f)   # ordem bit-reversa

    Hr, Hi, e_h = quantize_H(h, nfft, h_bits)
    rev = bitrev_indices(nfft)
    Hr, Hi = Hr[rev], Hi[rev]                                         # ROM em ordem bit-reversa
    sat_m = Sat(data_bits)
    Pr = sat_m(rshift_round(Xr * Hr - Xi * Hi, e_h))
    Pi = sat_m(rshift_round(Xr * Hi + Xi * Hr, e_h))

    sat_i = Sat(data_bits)
    Yr, Yi, _ = ifft_dit(Pr, Pi, data_bits, tw_bits, scale_i, sat_i)  # ordem natural

    yr = Yr[:, K - 1:].reshape(-1)[D:D + L]
    yi = Yi[:, K - 1:].reshape(-1)[D:D + L]
    stats = dict(ovf_fft=sat_f.count, ovf_mul=sat_m.count, ovf_ifft=sat_i.count, e_h=e_h,
                 n_blocks=n_blocks, hop=hop)
    return yr, yi, stats


def snr_db(ref, test):
    err = np.sum(np.abs(test - ref) ** 2)
    return np.inf if err == 0 else 10 * np.log10(np.sum(np.abs(ref) ** 2) / err)


def evm_after_matched(sig, h, sps, sym, span):
    """
    EVM (dB) após o RRC casado no receptor, na melhor fase de amostragem.
    Retorna (EVM, fase). Fase ≠ 0 indica pulso deslocado em relação ao centro.
    """
    rx_full = firFilter(h / sps, sig)
    best = None
    for off in range(sps):
        rx = rx_full[off::sps][:len(sym)]
        keep = slice(span, len(rx) - span)              # descarta transitórios das bordas
        s, r = sym[:len(rx)][keep], rx[keep]
        a = np.vdot(s, r) / np.vdot(s, s)               # ganho complexo (ajuste LS)
        e = r / a - s
        evm = 10 * np.log10(np.mean(np.abs(e) ** 2) / np.mean(np.abs(s) ** 2))
        if best is None or evm < best[0]:
            best = (evm, off)
    return best


def best_schedule(x_r, x_i, h, nfft, data_bits, tw_bits, h_bits, ref, frac):
    """
    Procura o escalonamento (estágios ÷2 na FFT e na IFFT) e os bits extras de saída g
    que dão a maior SNR sem nenhum overflow. Escala nos primeiros estágios de cada bloco.
    """
    L = int(np.log2(nfft))
    best = None
    for g in range(0, data_bits - 15):
        for sf in range(0, L - g + 1):
            si = L - g - sf
            sc_f = [s < sf for s in range(L)]
            sc_i = [s < si for s in range(L)]
            yr, yi, st = ols_fxp(x_r, x_i, h, nfft, data_bits, tw_bits, h_bits, sc_f, sc_i)
            if st["ovf_fft"] + st["ovf_mul"] + st["ovf_ifft"]:
                continue
            snr = snr_db(ref, (yr + 1j * yi) / 2.0**(frac + g))
            if best is None or snr > best["snr"]:
                best = dict(snr=snr, g=g, sf=sf, si=si, sc_f=sc_f, sc_i=sc_i, yr=yr, yi=yi, st=st)
    return best


# ----------------------------------------------------------------------------
# Custo computacional (multiplicações reais por amostra complexa de saída)
# ----------------------------------------------------------------------------
def cost_table(K, sps, nffts):
    rows = [("FIR direto (sobre os zeros)", 2 * K, "-"),
            ("FIR polifásico", 2 * int(np.ceil(K / sps)), "-")]
    for n in nffts:
        if n < K:
            continue
        hop = n - K + 1
        cm = 2 * (n // 2) * int(np.log2(n)) + n          # FFT + IFFT + produto por H
        rows.append((f"Overlap-save NFFT={n}", 4 * cm / hop, f"{hop}"))
        if hop % sps == 0 and (K - 1) % sps == 0:
            ns = n // sps
            cm_rep = (ns // 2) * int(np.log2(ns)) + (n // 2) * int(np.log2(n)) + n
            rows.append((f"  + replicação de espectro (FFT de {ns})", 4 * cm_rep / hop, f"{hop}"))
    return rows


def check_spectral_replication(x_up_float, sps, nfft, K):
    """FFT_N(zeros intercalados) == repetir SpS vezes FFT_{N/SpS}(símbolos)?"""
    hop = nfft - K + 1
    if hop % sps or (K - 1) % sps:
        return None
    blk = np.pad(x_up_float, (K - 1, nfft))[hop:hop + nfft]   # 2º bloco do overlap-save
    full = np.fft.fft(blk)
    rep = np.tile(np.fft.fft(blk[0::sps]), sps)
    return np.max(np.abs(full - rep)) / np.max(np.abs(full))


# ----------------------------------------------------------------------------
# Arquivos para o RTL
# ----------------------------------------------------------------------------
def to_hex(v, bits):
    return format(int(v) & ((1 << bits) - 1), "0%dx" % ((bits + 3) // 4))


def write_mem(path, re, im, bits):
    """Uma palavra por linha: {im, re}, cada parte com `bits` bits (complemento de 2)."""
    with open(path, "w", encoding="utf-8") as f:
        for r, i in zip(re, im):
            f.write(to_hex((int(i) & ((1 << bits) - 1)) << bits | (int(r) & ((1 << bits) - 1)), 2 * bits) + "\n")


def mask_str(scale):
    return "".join("1" if s else "0" for s in reversed(scale))   # bit s = estágio s


# ----------------------------------------------------------------------------
def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--prbs-order", type=int, default=15)
    ap.add_argument("--mod-type", default="qam", choices=["qam", "pam"])
    ap.add_argument("--mod-m", type=int, default=16)
    ap.add_argument("--n-sym", type=int, default=8)
    ap.add_argument("--no-norm", action="store_true", help="níveis inteiros (sem NORM_ENERGY)")
    ap.add_argument("--sps", type=int, default=4, help="amostras por símbolo (fator de upsampling)")
    ap.add_argument("--ntaps", type=int, default=257, help="coeficientes do RRC (use ímpar)")
    ap.add_argument("--rolloff", type=float, default=0.1)
    ap.add_argument("--pulse", default="exact", choices=["exact", "pulseshape"],
                    help="exact: rrcFilterTaps no eixo exato | pulseshape: pulseShape do OptiCommPy")
    ap.add_argument("--nfft", type=int, default=0, help="0 = escolhe a de menor custo")
    ap.add_argument("--snr-target", type=float, default=60.0, help="SNR mínima do ponto fixo (dB)")
    ap.add_argument("--out", default=os.path.join(os.path.dirname(__file__), "out"))
    args = ap.parse_args()

    os.makedirs(args.out, exist_ok=True)
    rep = []
    say = lambda s="": (print(s), rep.append(s))

    is_qam = args.mod_type == "qam"
    norm = not args.no_norm
    K, sps = args.ntaps, args.sps

    # 1. Símbolos idênticos aos da FPGA ------------------------------------------
    I, Q, frac = tx_symbols(args.prbs_order, args.mod_m, args.n_sym, is_qam, norm)
    sym = (I + 1j * Q) / 2.0**frac
    h = rrc_pulse(sps, K, args.rolloff, args.pulse)
    xr = upsample(I, sps).astype(np.int64)
    xi = upsample(Q, sps).astype(np.int64)
    x_up = upsample(sym, sps)
    span = K // sps

    say("# Modelo de referência: RRC por overlap-save com FFT")
    say()
    say(f"- Fonte: réplica do TX da FPGA — PRBS{args.prbs_order}, {args.mod_m}-{args.mod_type.upper()}, "
        f"N_SYM={args.n_sym}, níveis {'normalizados Q2.%d' % frac if norm else 'inteiros'}; "
        f"{len(sym)} símbolos")
    say(f"- Filtro: RRC, roll-off {args.rolloff}, {K} coeficientes ({K / sps:.0f} símbolos), SpS = {sps}, "
        f"coeficientes via {'`rrcFilterTaps` (eixo exato)' if args.pulse == 'exact' else '`pulseShape`'}")

    # 2. Golden em ponto flutuante e qualidade do pulso ----------------------------
    g_fir = firFilter(h, x_up)
    say()
    say("## 1. Qualidade do par RRC (ponto flutuante, OptiCommPy)")
    say()
    say("| Coeficientes gerados por | Fase ótima de amostragem | EVM após RRC casado |")
    say("|---|---|---|")
    for src, lab in (("exact", "`rrcFilterTaps`, eixo t = (n − (K−1)/2)/SpS"),
                     ("pulseshape", "`pulseShape`")):
        hh = rrc_pulse(sps, K, args.rolloff, src)
        evm, off = evm_after_matched(firFilter(hh, x_up), hh, sps, sym, span)
        say(f"| {lab} | {off} | {evm:.1f} dB |")
    say()
    say(f"> O `pulseShape` monta o eixo de tempo com `linspace(-K // 2, K // 2, K)`. Em Python, "
        f"`-{K} // 2 = {-K // 2}`, então o eixo vai de {-K // 2} a {K // 2}: o pulso fica deslocado e "
        f"o passo vira {(K // 2 - (-K // 2)) / (K - 1):.5f}/SpS em vez de 1/SpS. Isso desalinha o par "
        f"transmissor/receptor (fase ótima ≠ 0) e aumenta a EVM.")

    # 3. Custo e escolha da NFFT ---------------------------------------------------
    nffts = [1 << k for k in range(int(np.ceil(np.log2(K))), int(np.ceil(np.log2(K))) + 5)]
    say()
    say("## 2. Custo por amostra de saída")
    say()
    say("| Método | Mult. reais/amostra | Amostras novas por bloco | Memória de bloco (palavras) |")
    say("|---|---|---|---|")
    rows = cost_table(K, sps, nffts)
    for name, c, hop in rows:
        mem = "-" if hop == "-" else str(2 * int(name.split("=")[1].split()[0])) if "NFFT=" in name else "-"
        say(f"| {name} | {c:.1f} | {hop} | {mem} |")
    ols = [(c, int(name.split("=")[1])) for name, c, _ in rows if name.startswith("Overlap-save")]
    nfft = args.nfft or min(ols)[1]
    L = int(np.log2(nfft))
    say()
    say(f"**NFFT: {nfft}** ({'menor custo por amostra' if not args.nfft else 'definida pelo usuário'}). "
        f"NFFTs maiores reduzem pouco o custo e aumentam memória e latência (≈ NFFT amostras).")

    g_fft = blockwiseFFTConv(x_up, h, NFFT=nfft)
    say()
    say("## 3. Conferência do algoritmo (ponto flutuante)")
    say()
    say(f"- `blockwiseFFTConv` (overlap-save, NFFT={nfft}) × `firFilter` (direto): "
        f"diferença máx. {np.max(np.abs(g_fft - g_fir)):.1e}")
    er = check_spectral_replication(x_up, sps, nfft, K)
    if er is not None:
        say(f"- Replicação de espectro: FFT_{nfft}(zeros intercalados) = FFT_{nfft // sps}(símbolos) "
            f"repetida {sps}×, diferença relativa {er:.1e}")

    # 4. Larguras e escalonamento (busca conjunta) --------------------------------
    say()
    say(f"## 4. Larguras de bits e escalonamento ({L} estágios na FFT e {L} na IFFT)")
    say()
    say("Para cada largura de dados, busca o escalonamento (÷2 nos primeiros estágios) e os bits "
        "extras de saída `g` com maior SNR e nenhum overflow. Twiddles e H[k] em 18 bits.")
    say()
    say("| Dados (bits) | ÷2 na FFT | ÷2 na IFFT | Bits extras na saída | SNR vs. OptiCommPy |")
    say("|---|---|---|---|---|")
    chosen = None
    results = {}
    for db in (16, 18, 20, 22, 24):
        b = best_schedule(xr, xi, h, nfft, db, 18, 18, g_fir, frac)
        results[db] = b
        if b is None:
            say(f"| {db} | – | – | – | overflow em todos |")
            continue
        say(f"| {db} | {b['sf']} | {b['si']} | {b['g']} | {b['snr']:.1f} dB |")
        if chosen is None and b["snr"] >= args.snr_target:
            chosen = db
    if chosen is None:
        chosen = max((d for d in results if results[d]), key=lambda d: results[d]["snr"])
    data_bits = chosen
    sch = results[data_bits]

    say()
    say(f"### Twiddles e H[k] (dados em {data_bits} bits, escalonamento acima)")
    say()
    say("| Twiddle / H[k] (bits) | SNR |")
    say("|---|---|")
    tw_bits = None
    for tb in (10, 12, 14, 16, 18):
        yr, yi, st = ols_fxp(xr, xi, h, nfft, data_bits, tb, tb, sch["sc_f"], sch["sc_i"])
        ovf = st["ovf_fft"] + st["ovf_mul"] + st["ovf_ifft"]
        snr = snr_db(g_fir, (yr + 1j * yi) / 2.0**(frac + sch["g"]))
        say(f"| {tb} | {snr:.1f} dB{' (overflow)' if ovf else ''} |")
        if tw_bits is None and not ovf and snr >= args.snr_target:
            tw_bits = tb
    tw_bits = tw_bits or 18
    h_bits = tw_bits

    # 5. Configuração final --------------------------------------------------------
    sc_f, sc_i, g = sch["sc_f"], sch["sc_i"], sch["g"]
    yr, yi, st = ols_fxp(xr, xi, h, nfft, data_bits, tw_bits, h_bits, sc_f, sc_i)
    out_frac = frac + g
    y = (yr + 1j * yi) / 2.0**out_frac
    snr = snr_db(g_fir, y)
    evm_fl, _ = evm_after_matched(g_fir, h, sps, sym, span)
    evm_fx, off = evm_after_matched(y, h, sps, sym, span)
    peak = max(np.max(np.abs(yr)), np.max(np.abs(yi))) / 2.0**out_frac
    say()
    say(f"## 5. Configuração recomendada (SNR-alvo {args.snr_target:.0f} dB)")
    say()
    say("| Parâmetro | Valor |")
    say("|---|---|")
    say(f"| NFFT | {nfft} ({L} estágios) |")
    say(f"| Amostras novas por bloco (hop) | {st['hop']} |")
    say(f"| Sobreposição descartada | {K - 1} |")
    say(f"| Dados internos | {data_bits} bits |")
    say(f"| Twiddles | {tw_bits} bits, Q1.{tw_bits - 1} |")
    say(f"| H[k] | {h_bits} bits, H = H_q · 2^-{st['e_h']} |")
    say(f"| Escalonamento FFT (bit s = estágio s) | {L}'b{mask_str(sc_f)} |")
    say(f"| Escalonamento IFFT | {L}'b{mask_str(sc_i)} |")
    say(f"| Formato da saída | Q{data_bits - out_frac}.{out_frac} ({data_bits} bits) |")
    say(f"| Pico da saída | {peak:.3f} (o formato comporta até {2 ** (data_bits - out_frac - 1)}) |")
    say(f"| SNR do ponto fixo vs. OptiCommPy | {snr:.1f} dB |")
    say(f"| EVM após RRC casado | ponto flutuante {evm_fl:.1f} dB · ponto fixo {evm_fx:.1f} dB |")
    say(f"| Overflows | {st['ovf_fft'] + st['ovf_mul'] + st['ovf_ifft']} |")
    say()
    say(f"Cada produto complexo = 4 multiplicações reais de {data_bits} × {tw_bits} bits; "
        f"{'cada uma cabe em 1 DSP48E2 (27×18)' if data_bits <= 27 and tw_bits <= 18 else 'exige mais de 1 DSP48E2'}.")

    # 6. Arquivos para o RTL -------------------------------------------------------
    wr, wi = twiddles(nfft, tw_bits)
    write_mem(os.path.join(args.out, f"tw_fft_{nfft}.mem"), wr, wi, tw_bits)
    wr, wi = twiddles(nfft, tw_bits, inverse=True)
    write_mem(os.path.join(args.out, f"tw_ifft_{nfft}.mem"), wr, wi, tw_bits)
    Hr, Hi, e_h = quantize_H(h, nfft, h_bits)
    rev = bitrev_indices(nfft)
    write_mem(os.path.join(args.out, f"h_freq_bitrev_{nfft}.mem"), Hr[rev], Hi[rev], h_bits)
    n_vec = min(len(xr), 8 * st["hop"])
    write_mem(os.path.join(args.out, "vec_in.mem"), xr[:n_vec], xi[:n_vec], 16)
    write_mem(os.path.join(args.out, "vec_out.mem"), yr[:n_vec], yi[:n_vec], data_bits)
    with open(os.path.join(args.out, "fft_filter_params.svh"), "w", encoding="utf-8") as f:
        f.write("// Gerado por model/fft_filter_ref.py — não editar à mão\n")
        f.write(f"localparam int NFFT       = {nfft};\n")
        f.write(f"localparam int NTAPS      = {K};\n")
        f.write(f"localparam int HOP        = {st['hop']};\n")
        f.write(f"localparam int SPS        = {sps};\n")
        f.write(f"localparam int IN_BITS    = 16;\n")
        f.write(f"localparam int DATA_BITS  = {data_bits};\n")
        f.write(f"localparam int TW_BITS    = {tw_bits};\n")
        f.write(f"localparam int H_BITS     = {h_bits};\n")
        f.write(f"localparam int H_SHIFT    = {e_h};\n")
        f.write(f"localparam int OUT_FRAC   = {out_frac};\n")
        f.write(f"localparam logic [{L - 1}:0] FFT_SCALE  = {L}'b{mask_str(sc_f)};\n")
        f.write(f"localparam logic [{L - 1}:0] IFFT_SCALE = {L}'b{mask_str(sc_i)};\n")
    say()
    say("## 6. Arquivos gerados")
    say()
    say(f"- `tw_fft_{nfft}.mem`, `tw_ifft_{nfft}.mem`: twiddles {{im, re}} ({tw_bits} + {tw_bits} bits)")
    say(f"- `h_freq_bitrev_{nfft}.mem`: H[k] em ordem bit-reversa {{im, re}} ({h_bits} + {h_bits} bits)")
    say("- `fft_filter_params.svh`: parâmetros para o RTL")
    say(f"- `vec_in.mem` / `vec_out.mem`: {n_vec} amostras de entrada (16 bits) e saída esperada ({data_bits} bits)")

    # 7. Figuras -------------------------------------------------------------------
    try:
        import matplotlib
        matplotlib.use("Agg")
        import matplotlib.pyplot as plt
        fig, ax = plt.subplots(1, 3, figsize=(15, 4))
        ax[0].plot((np.arange(K) - (K - 1) / 2) / sps, h)
        ax[0].set_title(f"RRC: {K} coef., roll-off {args.rolloff}"); ax[0].set_xlabel("t / Ts"); ax[0].grid(True)
        nf = 4096
        f = np.fft.fftshift(np.fft.fftfreq(nf, 1 / sps))
        for sig, lab in ((x_up, "após upsampling (imagens)"), (g_fir, "após RRC (OptiCommPy)"),
                         (y, "após RRC (ponto fixo)")):
            seg = sig[:nf * (len(sig) // nf)].reshape(-1, nf)
            psd = np.mean(np.abs(np.fft.fft(seg * np.hanning(nf), axis=1)) ** 2, axis=0)
            ax[1].plot(f, 10 * np.log10(np.fft.fftshift(psd) + 1e-30), label=lab)
        ax[1].set_title("Espectro"); ax[1].set_xlabel("f / Rs"); ax[1].legend(fontsize=8); ax[1].grid(True)
        n = min(60 * sps, len(y))
        ax[2].plot(np.real(g_fir[:n]), label="OptiCommPy")
        ax[2].plot(np.real(y[:n]), "--", label="ponto fixo")
        ax[2].plot(np.arange(0, n, sps), np.real(sym[:n // sps]), "o", ms=3, label="símbolos")
        ax[2].set_title(f"Eixo I — SNR {snr:.1f} dB"); ax[2].legend(fontsize=8); ax[2].grid(True)
        fig.tight_layout()
        fig.savefig(os.path.join(args.out, "fft_filter_ref.png"), dpi=110)
        say("- `fft_filter_ref.png`: pulso, espectro e sinal")
    except Exception as e:  # pragma: no cover
        say(f"(figuras não geradas: {e})")

    with open(os.path.join(args.out, "report.md"), "w", encoding="utf-8") as f:
        f.write("\n".join(rep) + "\n")
    print(f"\nRelatório: {os.path.join(args.out, 'report.md')}")


if __name__ == "__main__":
    main()
