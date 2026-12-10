# Modelo de referência — formatador de pulso RRC por FFT

Modelo em Python que define a implementação em FPGA do filtro RRC por
convolução rápida (overlap-save com FFT/IFFT). Usa o
[OptiCommPy](https://github.com/edsonportosilva/OptiCommPy) como referência
de ponto flutuante e um modelo em ponto fixo que o RTL deve reproduzir bit a bit.

## Instalação e uso

```bash
pip install OptiCommPy
cd model
python3 fft_filter_ref.py                                   # padrão: 16-QAM, SpS=4, 257 coef., roll-off 0.1
python3 fft_filter_ref.py --mod-m 256 --sps 8 --ntaps 1025  # filtro longo
python3 fft_filter_ref.py --help
```

Os resultados vão para `model/out/` (relatório `report.md`, figura, ROMs e vetores).

## Arquivos

| Arquivo | Conteúdo |
|---|---|
| `hw_tx.py` | Réplica bit a bit do TX atual (LFSR XNOR com taps lidos do RTL + modulador com Gray e `NORM_ENERGY`). `python3 hw_tx.py` confere com os valores da placa (lote 0 = `0xd875e7df`). |
| `fxp_fft.py` | FFT DIF (entrada natural → saída bit-reversa) e IFFT DIT (bit-reversa → natural) em ponto fixo: twiddles quantizados, escalonamento por estágio, arredondamento e saturação. `python3 fxp_fft.py` confere a estrutura contra o numpy. |
| `fft_filter_ref.py` | Script principal: referência OptiCommPy, overlap-save em ponto fixo, decisões de projeto e geração dos arquivos para o RTL. |

## O que o script decide

1. **Qualidade do par RRC** — EVM após o filtro casado, comparando o pulso de
   `rrcFilterTaps` no eixo exato com o de `pulseShape`.
2. **Custo por amostra** — FIR direto, FIR polifásico e overlap-save para cada NFFT
   (com e sem replicação de espectro) e a NFFT de menor custo.
3. **Larguras de bits e escalonamento** — para cada largura de dados, os estágios ÷2
   da FFT/IFFT e os bits extras de saída com maior SNR e sem overflow; depois, os
   bits de twiddle e H[k] que atingem a SNR-alvo.
4. **Arquivos para o RTL** — `tw_fft_N.mem`, `tw_ifft_N.mem`, `h_freq_bitrev_N.mem`,
   `fft_filter_params.svh`, `vec_in.mem`, `vec_out.mem`.

## Convenções que o RTL deve seguir

- FFT DIF com saída bit-reversa; H[k] armazenado em ordem bit-reversa; IFFT DIT
  com twiddles conjugados e saída natural (sem buffer de reordenação).
- Produto complexo com 4 multiplicações reais, deslocado (TW_BITS−1) bits com
  arredondamento `(x + 2^(s−1)) >> s`; W⁰ passa direto, sem multiplicar.
- Escalonamento ÷2 (com arredondamento) nos estágios marcados em `FFT_SCALE` /
  `IFFT_SCALE` (bit s = estágio s); na DIF antes do twiddle, na DIT depois da soma.
- Saturação em DATA_BITS ao fim de cada estágio e após o produto por H[k].
- Palavras `.mem`: `{im, re}`, cada parte em complemento de 2.

## Nota sobre `pulseShape` (OptiCommPy)

O eixo de tempo é montado com `np.linspace(-nFilterTaps // 2, nFilterTaps // 2, nFilterTaps)`.
Em Python, `-257 // 2 == -129` (a divisão inteira arredonda para baixo), então o eixo
vai de −129 a 128: o pulso fica deslocado meio passo e o espaçamento deixa de ser
exatamente 1/SpS (o mesmo acontece, por outro motivo, com número par de coeficientes).
O par RRC transmissor/receptor fica desalinhado; com 257 coeficientes a EVM após o
filtro casado vai de −59,6 dB (eixo exato) para −37,6 dB. Uma correção possível é
`t = (np.arange(nFilterTaps) - (nFilterTaps - 1) / 2) / SpS`.
Por isso o modelo usa `rrcFilterTaps` com o eixo exato por padrão (`--pulse exact`).

## Diferenças em relação ao OptiCommPy a lembrar no receptor

- O mapeamento Gray 2D do `modulateGray` (QAM) é diferente do mapeamento por eixo do
  `modulator.sv` (metade alta dos bits → I, metade baixa → Q). Para usar
  `demodulateGray`/BER do OptiCommPy, é preciso alinhar os mapeamentos.
- O `prbsGenerator` do OptiCommPy usa XOR e outra convenção de taps; o `lfsr_prbs.sv`
  usa XNOR. As sequências são diferentes (ambas de comprimento máximo).

## RTL da FFT (rtl/dsp/)

| Arquivo | Papel |
|---|---|
| `sdf_stream.py` | Emulador ciclo a ciclo da FFT/IFFT R2SDF: a especificação que o RTL transcreve. O autoteste confere com `fxp_fft.py` bit a bit (N = 8, 64, 256; DIF e DIT; várias máscaras de escala). |
| `gen_fft_vectors.py` | Gera `tb/vectors/<config>/` (tw.mem, in.mem, out.mem, cfg.txt) para `tb/fft_r2sdf_tb.sv`. Não depende do OptiCommPy. |

Regressão no QuestaSim (a partir de `sim/`):

```
python ../model/gen_fft_vectors.py   # só se mudar CONFIGS
python run.py --block fft_r2sdf
```
