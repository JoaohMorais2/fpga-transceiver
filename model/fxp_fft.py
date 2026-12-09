"""
FFT/IFFT radix-2 em ponto fixo: o modelo "bit a bit" que o RTL deve seguir.

Arquitetura modelada (escolhida para convolução rápida, sem reordenação):
  - FFT  : DIF (decimação em frequência), entrada em ordem natural,
           saída em ordem bit-reversa.  É a ordem de uma R2SDF DIF.
  - IFFT : DIT (decimação no tempo), entrada em ordem bit-reversa,
           saída em ordem natural.  Usa twiddles conjugados.
  Com isso, FFT -> (× H em ordem bit-reversa) -> IFFT não precisa de
  nenhum buffer de reordenação.

Aritmética (deve ser reproduzida exatamente no RTL):
  - Dados complexos em inteiros com sinal de `data_bits` bits.
  - Twiddles W^k = exp(∓j2πk/N), k = 0..N/2-1, quantizados em Q1.(tw_bits-1):
        round(x * 2^(tw_bits-1)), saturado em [-2^(tw_bits-1), 2^(tw_bits-1)-1].
  - W^0 = 1 não multiplica (passa direto), evitando o erro de 1 não ser representável.
  - Produto complexo: (ar + j·ai)(wr + j·wi), 4 multiplicações reais,
    resultado deslocado (tw_bits-1) bits à direita com arredondamento.
  - Arredondamento: (x + 2^(s-1)) >> s  (meio para cima; >> aritmético).
  - Escalonamento opcional por estágio (÷2 com arredondamento): na DIF é aplicado
    na soma/diferença antes da multiplicação; na DIT, depois da soma/diferença.
  - Saturação em `data_bits` ao fim de cada estágio (contada como overflow).
"""
import numpy as np


def bitrev_indices(n):
    bits = int(np.log2(n))
    idx = np.arange(n)
    rev = np.zeros(n, dtype=np.int64)
    for b in range(bits):
        rev |= ((idx >> b) & 1) << (bits - 1 - b)
    return rev


def twiddles(n, tw_bits, inverse=False):
    """Twiddles quantizados (inteiros) W^k, k = 0..n/2-1."""
    k = np.arange(n // 2)
    sign = 1.0 if inverse else -1.0
    w = np.exp(sign * 2j * np.pi * k / n)
    full = 1 << (tw_bits - 1)
    wr = np.clip(np.round(w.real * full), -full, full - 1).astype(np.int64)
    wi = np.clip(np.round(w.imag * full), -full, full - 1).astype(np.int64)
    return wr, wi


def rshift_round(x, s):
    if s <= 0:
        return x
    return (x + (1 << (s - 1))) >> s


class Sat:
    """Saturação em n bits com contagem de eventos."""
    def __init__(self, bits):
        self.hi = (1 << (bits - 1)) - 1
        self.lo = -(1 << (bits - 1))
        self.count = 0

    def __call__(self, x):
        over = (x > self.hi) | (x < self.lo)
        self.count += int(over.sum())
        return np.clip(x, self.lo, self.hi)


def _cmul(ar, ai, wr, wi, tw_bits, bypass):
    """Produto complexo arredondado; posições com bypass (W^0) passam direto."""
    pr = rshift_round(ar * wr - ai * wi, tw_bits - 1)
    pi = rshift_round(ar * wi + ai * wr, tw_bits - 1)
    pr = np.where(bypass, ar, pr)
    pi = np.where(bypass, ai, pi)
    return pr, pi


def fft_dif(xr, xi, data_bits, tw_bits, scale, sat=None):
    """
    FFT DIF em ponto fixo. xr, xi: inteiros [..., N] em ordem natural.
    scale: lista de bool (um por estágio). Retorna saída em ordem bit-reversa.
    """
    xr = np.array(xr, dtype=np.int64)
    xi = np.array(xi, dtype=np.int64)
    n = xr.shape[-1]
    stages = int(np.log2(n))
    wr_t, wi_t = twiddles(n, tw_bits)
    sat = sat or Sat(data_bits)
    for s in range(stages):
        span = n >> (s + 1)
        shp = xr.shape[:-1] + (n // (2 * span), 2, span)
        r = xr.reshape(shp)
        i = xi.reshape(shp)
        ar, br = r[..., 0, :], r[..., 1, :]
        ai, bi = i[..., 0, :], i[..., 1, :]
        sr, si = ar + br, ai + bi
        dr, di = ar - br, ai - bi
        if scale[s]:
            sr, si = rshift_round(sr, 1), rshift_round(si, 1)
            dr, di = rshift_round(dr, 1), rshift_round(di, 1)
        k = np.arange(span) * (1 << s)                 # expoente do twiddle
        dr, di = _cmul(dr, di, wr_t[k], wi_t[k], tw_bits, k == 0)
        out_r = np.stack([sat(sr), sat(dr)], axis=-2)
        out_i = np.stack([sat(si), sat(di)], axis=-2)
        xr = out_r.reshape(xr.shape)
        xi = out_i.reshape(xi.shape)
    return xr, xi, sat


def ifft_dit(xr, xi, data_bits, tw_bits, scale, sat=None):
    """
    IFFT DIT (não normalizada) em ponto fixo. Entrada em ordem bit-reversa,
    saída em ordem natural. scale: lista de bool (um por estágio).
    """
    xr = np.array(xr, dtype=np.int64)
    xi = np.array(xi, dtype=np.int64)
    n = xr.shape[-1]
    stages = int(np.log2(n))
    wr_t, wi_t = twiddles(n, tw_bits, inverse=True)
    sat = sat or Sat(data_bits)
    for s in range(stages):
        span = 1 << s
        shp = xr.shape[:-1] + (n // (2 * span), 2, span)
        r = xr.reshape(shp)
        i = xi.reshape(shp)
        ar, br = r[..., 0, :], r[..., 1, :]
        ai, bi = i[..., 0, :], i[..., 1, :]
        k = np.arange(span) * (n // (2 * span))
        tr, ti = _cmul(br, bi, wr_t[k], wi_t[k], tw_bits, k == 0)
        sr, si = ar + tr, ai + ti
        dr, di = ar - tr, ai - ti
        if scale[s]:
            sr, si = rshift_round(sr, 1), rshift_round(si, 1)
            dr, di = rshift_round(dr, 1), rshift_round(di, 1)
        out_r = np.stack([sat(sr), sat(dr)], axis=-2)
        out_i = np.stack([sat(si), sat(di)], axis=-2)
        xr = out_r.reshape(xr.shape)
        xi = out_i.reshape(xi.shape)
    return xr, xi, sat


def selftest():
    """Confere a estrutura (ordem bit-reversa, twiddles) contra o numpy."""
    rng = np.random.default_rng(1)
    for n in (8, 64, 512):
        x = rng.standard_normal(n) + 1j * rng.standard_normal(n)
        big = 1 << 40                                   # quase ponto flutuante
        xr = np.round(x.real * 2**20).astype(np.int64)
        xi = np.round(x.imag * 2**20).astype(np.int64)
        yr, yi, _ = fft_dif(xr, xi, 62, 30, [False] * int(np.log2(n)))
        Y = (yr + 1j * yi) / 2**20
        ref = np.fft.fft(x)[bitrev_indices(n)]
        e1 = np.max(np.abs(Y - ref)) / np.max(np.abs(ref))
        zr, zi, _ = ifft_dit(yr, yi, 62, 30, [False] * int(np.log2(n)))
        z = (zr + 1j * zi) / 2**20 / n
        e2 = np.max(np.abs(z - x)) / np.max(np.abs(x))
        print(f"N={n:4d}: erro FFT DIF vs numpy = {e1:.1e} | ida e volta = {e2:.1e}")
        assert e1 < 1e-6 and e2 < 1e-6
    print("fxp_fft: estrutura OK")


if __name__ == "__main__":
    selftest()
