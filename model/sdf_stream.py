"""
Emulador ciclo a ciclo da FFT/IFFT R2SDF (Radix-2 Single-path Delay Feedback).

É a especificação de comportamento do RTL (rtl/dsp/fft_sdf_stage.sv e
rtl/dsp/fft_r2sdf.sv): cada estágio processa UMA amostra por i_valid, com um
contador e uma linha de atraso de D amostras. O RTL é a transcrição desta lógica.

Estágio s (D = N >> (s+1) na DIF; D = 1 << s na DIT), contador c = 0..2D-1, j = c mod D:
  fase 0 (c <  D): saída = mem[j] (diferença do grupo anterior, se já houver);
                   mem[j] <- entrada (primeiro operando "a").
  fase 1 (c >= D): a = mem[j], b = entrada.
      DIF: s = a+b, d = a-b, (÷2 se SCALE), saída = sat(s),
           mem[j] <- sat(d · W^(j·2^s))
      DIT: t = b · W^(j·N/(2D)), s = a+t, d = a-t, (÷2 se SCALE),
           saída = sat(s), mem[j] <- sat(d)
  W^0 não multiplica. A ordem das amostras na saída de cada estágio é a mesma
  ordem do vetor em fxp_fft (somas do grupo e, D amostras depois, as diferenças).

Cada estágio atrasa a saída em D amostras; a FFT inteira atrasa N-1 amostras.
Para esvaziar o pipeline, alimenta-se mais N amostras (zeros) no fim.
"""
import numpy as np
from fxp_fft import twiddles, rshift_round, fft_dif, ifft_dit


def _sat(v, bits):
    hi, lo = (1 << (bits - 1)) - 1, -(1 << (bits - 1))
    return max(lo, min(hi, v))


def _cmul(ar, ai, wr, wi, tw_bits, bypass):
    if bypass:
        return ar, ai
    pr = rshift_round(ar * wr - ai * wi, tw_bits - 1)
    pi = rshift_round(ar * wi + ai * wr, tw_bits - 1)
    return pr, pi


class SdfStage:
    def __init__(self, n, s, data_bits, tw_bits, scale, dit):
        self.n, self.s, self.db, self.tb, self.scale, self.dit = n, s, data_bits, tw_bits, scale, dit
        self.D = (1 << s) if dit else (n >> (s + 1))
        self.step = n // (2 * self.D) if dit else (1 << s)
        self.wr, self.wi = twiddles(n, tw_bits, inverse=dit)
        self.mem = [(0, 0)] * self.D
        self.c = 0
        self.primed = False

    def push(self, xr, xi):
        """Uma amostra válida de entrada. Retorna (valid, re, im) da saída."""
        D, j = self.D, self.c % self.D
        if self.c < D:                                   # fase 0
            out = (self.primed,) + self.mem[j]
            self.mem[j] = (xr, xi)
        else:                                            # fase 1
            ar, ai = self.mem[j]
            k = j * self.step
            if self.dit:
                br, bi = _cmul(xr, xi, self.wr[k], self.wi[k], self.tb, k == 0)
            else:
                br, bi = xr, xi
            sr, si, dr, di = ar + br, ai + bi, ar - br, ai - bi
            if self.scale:
                sr, si, dr, di = (rshift_round(v, 1) for v in (sr, si, dr, di))
            if not self.dit:
                dr, di = _cmul(dr, di, self.wr[k], self.wi[k], self.tb, k == 0)
            out = (True, _sat(sr, self.db), _sat(si, self.db))
            self.mem[j] = (_sat(dr, self.db), _sat(di, self.db))
            if self.c == 2 * D - 1:
                self.primed = True
        self.c = (self.c + 1) % (2 * D)
        return out


class SdfFFT:
    def __init__(self, n, data_bits, tw_bits, scale_mask, dit):
        L = int(np.log2(n))
        self.stages = [SdfStage(n, s, data_bits, tw_bits, bool((scale_mask >> s) & 1), dit)
                       for s in range(L)]

    def run(self, xr, xi):
        """Alimenta a sequência (mais N zeros para esvaziar) e devolve a saída válida."""
        n = 1 << len(self.stages)
        out_r, out_i = [], []
        for r, i in zip(list(xr) + [0] * n, list(xi) + [0] * n):
            v, a, b = True, int(r), int(i)
            for st in self.stages:
                v, a, b = st.push(a, b)
                if not v:
                    break
            if v:
                out_r.append(a)
                out_i.append(b)
        m = len(xr)
        return np.array(out_r[:m], dtype=np.int64), np.array(out_i[:m], dtype=np.int64)


def selftest():
    rng = np.random.default_rng(7)
    for n in (8, 64, 256):
        L = int(np.log2(n))
        for dit in (False, True):
            for mask in (0, (1 << L) - 1, (1 << (L // 2)) - 1):
                db, tb = 18, 12
                blocks = 3
                amp = 1 << (db - 3 if mask == (1 << L) - 1 else db - 3 - (L - bin(mask).count("1")))
                amp = max(amp, 4)
                xr = rng.integers(-amp, amp, n * blocks)
                xi = rng.integers(-amp, amp, n * blocks)
                yr, yi = SdfFFT(n, db, tb, mask, dit).run(xr, xi)
                sc = [bool((mask >> s) & 1) for s in range(L)]
                f = ifft_dit if dit else fft_dif
                rr, ri, _ = f(xr.reshape(blocks, n), xi.reshape(blocks, n), db, tb, sc)
                ok = np.array_equal(yr, rr.reshape(-1)) and np.array_equal(yi, ri.reshape(-1))
                print(f"N={n:4d} {'DIT' if dit else 'DIF'} escala={mask:0{L}b}: "
                      f"{'idêntico ao fxp_fft' if ok else 'DIFERENTE'}")
                assert ok
    print("sdf_stream: emulação ciclo a ciclo confere com o modelo bit a bit")


if __name__ == "__main__":
    selftest()
