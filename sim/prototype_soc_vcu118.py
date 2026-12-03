# ----------------------------------------------------------------------
# Copyright (c) 2024 VIRTUS-UFCG. All rights reserved
# VIRTUS-UFCG Confidential Proprietary
# ----------------------------------------------------------------------
from migen import *
from migen.genlib.resetsync import AsyncResetSynchronizer

from litex.gen import *

from litex_boards.platforms import xilinx_vcu118 # <--- MODIFICADO: xilinx_vcu118

from litex.soc.interconnect import wishbone # <--- ADICIONADO: Import para o barramento Wishbone
from litex.soc.cores.clock import *
from litex.soc.integration.soc_core import *
from litex.soc.integration.builder import *
from litex.soc.cores.led import LedChaser

from litedram.modules import EDY4016A # <--- MODIFICADO: Memória da VCU118
from litedram.phy import usddrphy

from litepcie.phy.usppciephy import USPPCIEPHY
from litepcie.software import generate_litepcie_software

import sys
import argparse

from migen import *
from litex.soc.interconnect import wishbone

from litex.build.generic_platform import *
from litex.build.sim              import SimPlatform
from litex.build.sim.config       import SimConfig

from litex.soc.integration.common   import *
from litex.soc.integration.soc_core import *
from litex.soc.integration.builder  import *
from litex.soc.integration.soc      import *

from litex.soc.cores.bitbang import *
from litex.soc.cores.gpio    import GPIOTristate
from litex.soc.cores.cpu     import CPUS
from litex.soc.cores.video   import VideoGenericPHY

from litedram           import modules as litedram_modules
from litedram.modules   import parse_spd_hexdump
from litedram.phy.model import sdram_module_nphases, get_sdram_phy_settings
from litedram.phy.model import SDRAMPHYModel

from liteeth.common             import *
from liteeth.phy.gmii           import LiteEthPHYGMII
from liteeth.phy.xgmii          import LiteEthPHYXGMII
from liteeth.phy.model          import LiteEthPHYModel
from liteeth.mac                import LiteEthMAC
from liteeth.core.arp           import LiteEthARP
from liteeth.core.ip            import LiteEthIP
from liteeth.core.udp           import LiteEthUDP
from liteeth.core.icmp          import LiteEthICMP
from liteeth.core               import LiteEthUDPIPCore
from liteeth.frontend.etherbone import LiteEthEtherbone

# LFSRWBTop -----------------------------------------------------------------------------------------
class LFSRWBTop(Module):
    """Wrapper para o acelerador 'lfsr_wb_top' escrito em SystemVerilog para FPGA."""
    def __init__(self, platform, clk_signal, data_width=32, addr_width=32, prbs_order=7,
                 mod_type="qam", mod_m=16, n_sym=8, sym_width=16, frac_bits=0,
                 norm_energy=False):
        self.bus = wishbone.Interface(
            data_width=data_width,
            adr_width=addr_width
        )
        self.err_o = Signal()
        self.comb += self.bus.err.eq(self.err_o)  # Acesso fora do mapa -> Bus Error

        # Saídas de símbolos (futuro DAC / ILA)
        self.sym_valid = Signal()
        self.sym_i     = Signal(n_sym * sym_width)
        self.sym_q     = Signal(n_sym * sym_width)

        # Energia média unitária: ponto fixo Q2.(SYM_WIDTH-2) (Q2.14 para 16 bits)
        if norm_energy:
            frac_bits = sym_width - 2

        # Reset ativo baixo para os IPs SystemVerilog (rst_i / i_rst_n)
        rst_n = Signal()
        self.comb += rst_n.eq(~ResetSignal())

        # Instancia o módulo SystemVerilog Top (lfsr_wb_top)
        self.specials += Instance("lfsr_wb_top",
            # Parâmetros
            p_PRBS_ORDER=prbs_order,
            p_ADDR_WIDTH=addr_width,
            p_DATA_WIDTH=data_width,
            p_WB_BYTE_ADDR=0,
            p_MOD_TYPE=mod_type,
            p_M=mod_m,
            p_N_SYM=n_sym,
            p_SYM_WIDTH=sym_width,
            p_FRAC_BITS=frac_bits,
            p_NORM_ENERGY = int(norm_energy),

            # Conecta explicitamente o clock do domínio sys da FPGA
            i_i_clk=clk_signal,
            i_rst_i=rst_n,

            # Conecta a interface Wishbone
            i_adr_i=self.bus.adr,
            i_dat_i=self.bus.dat_w,
            o_dat_o=self.bus.dat_r,
            i_sel_i=self.bus.sel,
            i_we_i=self.bus.we,
            i_stb_i=self.bus.stb,
            i_cyc_i=self.bus.cyc,
            o_ack_o=self.bus.ack,
            o_err_o=self.err_o,

            # Símbolos do modulador
            o_o_sym_valid=self.sym_valid,
            o_o_sym_i=self.sym_i,
            o_o_sym_q=self.sym_q,
        )

        # Adicionar arquivos fonte SystemVerilog do LFSR PRBS
        # Caminhos relativos a sim/ (fontes únicas em ../rtl; sim/rtl foi removida)
        platform.add_source("../rtl/lfsr_wb_top.sv", language="systemverilog")
        platform.add_source("../rtl/bus/wb_slave.sv", language="systemverilog")
        platform.add_source("../rtl/tx/lfsr_top.sv", language="systemverilog")
        platform.add_source("../rtl/bus/register_bank.sv", language="systemverilog")
        platform.add_source("../rtl/tx/lfsr_prbs.sv", language="systemverilog")
        platform.add_source("../rtl/tx/modulator.sv", language="systemverilog")
        platform.add_source("../rtl/tx/tx_top.sv", language="systemverilog")

# CRG ----------------------------------------------------------------------------------------------

class _CRG(LiteXModule):
    def __init__(self, platform, sys_clk_freq):
        self.rst       = Signal()
        self.cd_sys    = ClockDomain()
        self.cd_sys4x  = ClockDomain()
        self.cd_pll4x  = ClockDomain()
        self.cd_idelay = ClockDomain()

        self.pll = pll = USMMCM(speedgrade=-2)
        self.comb += pll.reset.eq(platform.request("cpu_reset") | self.rst) 
        pll.register_clkin(platform.request("clk125"), 125e6)
        pll.create_clkout(self.cd_pll4x, sys_clk_freq*4, buf=None, with_reset=False)
        pll.create_clkout(self.cd_idelay, 500e6)
        platform.add_false_path_constraints(self.cd_sys.clk, pll.clkin)

        self.specials += [
            Instance("BUFGCE_DIV",
                p_BUFGCE_DIVIDE=4,
                i_CE=1, i_I=self.cd_pll4x.clk, o_O=self.cd_sys.clk),
            Instance("BUFGCE",
                i_CE=1, i_I=self.cd_pll4x.clk, o_O=self.cd_sys4x.clk),
        ]

        self.idelayctrl = USIDELAYCTRL(cd_ref=self.cd_idelay, cd_sys=self.cd_sys)

# BaseSoC ------------------------------------------------------------------------------------------

class BaseSoC(SoCCore):
    def __init__(self, sys_clk_freq=125e6, with_led_chaser=True, with_lfsr=False, lfsr_params={}, **kwargs):
        platform = xilinx_vcu118.Platform() 

        # SoCCore 
        SoCCore.__init__(self, platform, sys_clk_freq, ident="LiteX SoC on VCU118 with LFSR PRBS", **kwargs)

        # CRG 
        self.crg = _CRG(platform, sys_clk_freq)

        # DDR4 SDRAM
        if not self.integrated_main_ram_size:
            self.ddrphy = usddrphy.USPDDRPHY(platform.request("ddram"),
                memtype          = "DDR4",
                sys_clk_freq     = sys_clk_freq,
                iodelay_clk_freq = 500e6)
            self.add_sdram("sdram",
                phy           = self.ddrphy,
                module        = EDY4016A(sys_clk_freq, "1:4"), 
                size          = 0x40000000,                    
                l2_cache_size = kwargs.get("l2_size", 8192)
            )

        # Integração do LFSRWBTop no SoC
        if with_lfsr:
            self.lfsr_wb_top = LFSRWBTop(platform, clk_signal=self.crg.cd_sys.clk, **lfsr_params)
            self.bus.add_slave(
                name="lfsr_wb_top",
                slave=self.lfsr_wb_top.bus,
                region=SoCRegion(
                    origin=0x80000000, 
                    size=0x100,
                    cached=False # Crucial para IPs controlados por registradores (Memory-Mapped)
                )
            )

        # Leds 
        if with_led_chaser:
            self.leds = LedChaser(
                pads         = platform.request_all("user_led"),
                sys_clk_freq = sys_clk_freq)

# Build --------------------------------------------------------------------------------------------

def main():
    from litex.build.parser import LiteXArgumentParser
    parser = LiteXArgumentParser(platform=xilinx_vcu118.Platform, description="LiteX SoC on VCU118 with LFSR PRBS.") 
    parser.add_target_argument("--sys-clk-freq", default=125e6, type=float, help="System clock frequency.")
    parser.add_target_argument("--with-lfsr",    action="store_true",       help="Enable LFSR PRBS custom peripheral.")
    parser.add_target_argument("--prbs-order",   default=7,  type=int,      help="Ordem do PRBS.")
    parser.add_target_argument("--mod-type",     default="qam",             help="Modulação: qam ou pam.")
    parser.add_target_argument("--mod-m",        default=16, type=int,      help="Ordem M da modulação.")
    parser.add_target_argument("--n-sym",        default=8,  type=int,      help="Símbolos paralelos por ciclo.")
    parser.add_target_argument("--norm-energy",  action="store_true",       help="Constelação com energia média unitária (Q2.14).")
    args = parser.parse_args()

    soc = BaseSoC(
        sys_clk_freq = args.sys_clk_freq,
        with_lfsr    = args.with_lfsr,
        lfsr_params  = dict(prbs_order=args.prbs_order, mod_type=args.mod_type,
                            mod_m=args.mod_m, n_sym=args.n_sym,
                            norm_energy=args.norm_energy),
        **parser.soc_argdict
    )
    
    builder = Builder(soc, **parser.builder_argdict)
    if args.build:
        builder.build(**parser.toolchain_argdict)

    if args.load:
        prog = soc.platform.create_programmer()
        prog.load_bitstream(builder.get_bitstream_filename(mode="sram"))

if __name__ == "__main__":
    main()