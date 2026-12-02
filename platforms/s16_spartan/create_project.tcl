# Creates the ISE project for the Behringer S16 (P0AJA, XC3S1400A-4FT256):
#
#   cd platforms/s16_spartan
#   xtclsh create_project.tcl          -> build/s16_spartan.xise (open it in ISE)
#   xtclsh create_project.tcl build    -> also runs the implementation up to the bit file
#   xtclsh create_project.tcl aes50 build -> build-aes50/s16_spartan_aes50.bit
#
# Needs ext/AES67 (or AES67_DIR=<checkout>), litex_soc/build/xilinx/ and
# ext/AES67/litex_soc/build/aes67_bridge_xilinx_hwptp/ (build.sh s16 generates both).

set root [file normalize [file join [file dirname [info script]] .. ..]]
set here [file normalize [file dirname [info script]]]
set aes50 [expr {[lsearch -exact $argv aes50] >= 0}]

set sources {
	ext/AES67/FPGA/FPGA_Ethernet/FPGA/ethernet_mac/miim_types.vhd
	ext/AES67/FPGA/packages/audioclks_pkg.vhd
	ext/AES67/FPGA/packages/system_cfg_pkg.vhd
	rtl/aes50/rtl/aes50_pkg.vhd
	rtl/aes50/rtl/aes50_dpram.vhd
	rtl/aes50/rtl/aes50_fifo.vhd
	rtl/aes50/rtl/aes50_uart.vhd
	rtl/aes50/rtl/aes50_aux_uart_enc.vhd
	rtl/aes50/rtl/aes50_aux_uart_dec.vhd
	rtl/aes50/rtl/aes50_clk_audio.vhd
	rtl/aes50/rtl/aes50_link_ctrl.vhd
	rtl/aes50/rtl/aes50_tx_framer.vhd
	rtl/aes50/rtl/aes50_rx_deframer.vhd
	rtl/aes50/rtl/aes50_tdm_serdes.vhd
	rtl/aes50/rtl/aes50_core.vhd
	rtl/core/audioclk.vhd
	rtl/core/audiomatrix_ram.vhd
	rtl/core/audiomatrix_ram_read.vhd
	rtl/core/audiomatrix_ram_write.vhd
	rtl/core/tdm_multichan_rx.vhd
	rtl/core/tdm_multichan_tx.vhd
	rtl/core/routing_wb.vhd
	rtl/core/aes50_rst.vhd
	rtl/core/openaudio_core.vhd
	litex_soc/build/xilinx/gateware/openaudio_soc.v
	rtl/periph/reset.vhd
	rtl/periph/spi_tx.vhd
	rtl/periph/cs2000cp_config.vhd
	rtl/periph/tdm_demux.vhd
	platforms/x32_spartan/ip/dcm1.vhd
	platforms/x32_spartan/ip/dcm2.vhd
	platforms/x32_spartan/ip/aes50_rmii_rxd.vhd
	platforms/x32_spartan/ip/aes50_rmii_txd.vhd
	platforms/x32_spartan/ip/oddr_clk.vhd
	rtl/periph/lj_stereo_tx.vhd
	consoles/s16/s16_common.vhd
	platforms/s16_spartan/s16_spartan.vhd
	platforms/s16_spartan/s16_spartan.ucf
	ext/AES67/FPGA/FPGA_Ethernet/FPGA/ethernet_mac/intel/utility.vhd
	ext/AES67/FPGA/FPGA_Ethernet/FPGA/ethernet_mac/intel/single_signal_synchronizer.vhd
	ext/AES67/FPGA/FPGA_Ethernet/FPGA/ethernet_mac/intel/mii_gmii_io.vhd
	ext/AES67/FPGA/FPGA_Ethernet/FPGA/reverse_mac.vhd
	ext/AES67/FPGA/FPGA_Ethernet/FPGA/eth_ram.vhd
	ext/AES67/FPGA/FPGA_Ethernet/FPGA/ethernet_mac/crc.vhd
	ext/AES67/FPGA/FPGA_Ethernet/FPGA/ethernet_mac/crc32.vhd
	ext/AES67/FPGA/FPGA_Ethernet/FPGA/ethernet_mac/ethernet.vhd
	ext/AES67/FPGA/FPGA_Ethernet/FPGA/ethernet_mac/ethernet_types.vhd
	ext/AES67/FPGA/FPGA_Ethernet/FPGA/ethernet_mac/framing.vhd
	ext/AES67/FPGA/FPGA_Ethernet/FPGA/ethernet_mac/framing_common.vhd
	ext/AES67/FPGA/FPGA_Ethernet/FPGA/ethernet_mac/mii_gmii.vhd
	ext/AES67/FPGA/FPGA_Ethernet/FPGA/ethernet_mac/miim.vhd
	ext/AES67/FPGA/FPGA_Ethernet/FPGA/ethernet_mac/miim_control.vhd
	ext/AES67/FPGA/FPGA_Ethernet/FPGA/ethernet_mac/miim_registers.vhd
	ext/AES67/FPGA/FPGA_Ethernet/FPGA/ethernet_mac/reset_generator.vhd
	ext/AES67/FPGA/FPGA_Ethernet/FPGA/ethernet_packet_parser.vhd
	ext/AES67/FPGA/FPGA_Ethernet/FPGA/ethernet_receive.vhd
	ext/AES67/FPGA/aes67_top.vhd
	ext/AES67/FPGA/aes67_wb_bridge.vhd
	ext/AES67/FPGA/audio_rx/rx_ringbuffer.vhd
	ext/AES67/FPGA/audio_tx/audio_tx_module.vhd
	ext/AES67/FPGA/audio_tx/tx_router.vhd
	ext/AES67/FPGA/audio_tx/tx_sample_buffer.vhd
	ext/AES67/FPGA/audio_tx/tx_transmitter.vhd
	ext/AES67/FPGA/boards/integration/aes67_openaudiofpga.vhd
	ext/AES67/FPGA/clock_ppb_meter.vhd
	ext/AES67/FPGA/eth_tx_arbiter.vhd
	ext/AES67/FPGA/ethernet_packet_aggregator.vhd
	ext/AES67/FPGA/ethernet_timestamp_mii.vhd
	ext/AES67/FPGA/ethernet_top.vhd
	ext/AES67/FPGA/litex_eth_buffer_bridge.vhd
	ext/AES67/FPGA/mii_converters.vhd
	ext/AES67/FPGA/mii_rmii/RTL/rmii_phy_if.v
	ext/AES67/FPGA/packages/wallclock_signals_pkg.vhd
	ext/AES67/FPGA/ptp/average.vhd
	ext/AES67/FPGA/ptp/ptp_module.vhd
	ext/AES67/FPGA/ptp/ptpv2_bmc.vhd
	ext/AES67/FPGA/ptp/ptpv2_controller.vhd
	ext/AES67/FPGA/ptp/ptpv2_parser.vhd
	ext/AES67/FPGA/ptp/ptpv2_sender.vhd
	ext/AES67/FPGA/ptp/ptpv2_servo.vhd
	ext/AES67/FPGA/ptp/static_ptp_conf.vhd
	ext/AES67/FPGA/ptp/wallclock.vhd
	ext/AES67/FPGA/ptp/wallclock_clk_div.vhd
	ext/AES67/FPGA/ptp/wallclock_extpll_mon.vhd
	ext/AES67/FPGA/ptp/wallclock_media_clock.vhd
	ext/AES67/FPGA/ptp/wallclock_nco.vhd
	ext/AES67/FPGA/ptp/wallclock_time.vhd
	ext/AES67/FPGA/ptp/wallclock_vcxo.vhd
	ext/AES67/FPGA/ptp/wallclock_vcxo_ctl.vhd
	ext/AES67/FPGA/ptp/wallclock_vcxo_domain.vhd
	ext/AES67/FPGA/ptp/wallclock_vcxo_pd.vhd
	ext/AES67/FPGA/ptp/wallclock_vcxo_pkg.vhd
	ext/AES67/FPGA/ptp/wallclock_vcxo_pump.vhd
	ext/AES67/FPGA/soc_top.vhd
	ext/AES67/FPGA/sysclk_pll_gen.vhd
	ext/AES67/FPGA/wb_bridge_top.vhd
	ext/AES67/FPGA/rxdv_link_detector.vhd
	ext/AES67/litex_soc/build/aes67_bridge_xilinx_hwptp/gateware/litex_soc_aes67_bridge.v
}

if {$aes50} {
	# openaudio_core still depends on the AES67 configuration types, but the
	# AES67 datapath and generated bridge are not part of this image.
	set last_common [expr {[lsearch -exact $sources platforms/s16_spartan/s16_spartan.ucf] - 1}]
	set sources [lrange $sources 0 $last_common]
	set project_name s16_spartan_aes50
	set build_dir [file join $here build-aes50]
	file mkdir $build_dir
	set src [open [file join $here s16_spartan.ucf] r]
	set dst [open [file join $build_dir $project_name.ucf] w]
	while {[gets $src line] >= 0 && ![string match {# AES67-only timing*} $line]} {
		puts $dst $line
	}
	close $src
	close $dst
	lappend sources [file join $build_dir $project_name.ucf]
} else {
	set project_name s16_spartan
	set build_dir [file join $here build]
}

# the AES67 checkout can be somewhere else (e.g. inside a VM): AES67_DIR=<path>
if {[info exists ::env(AES67_DIR)]} {
	set mapped {}
	foreach f $sources {
		if {[string match "ext/AES67/*" $f]} {
			lappend mapped [file join $::env(AES67_DIR) [string range $f 10 end]]
		} else {
			lappend mapped $f
		}
	}
	set sources $mapped
}

set missing {}
foreach f $sources {
	if {![file exists [file join $root $f]]} { lappend missing $f }
}
if {[llength $missing] > 0} {
	error "create_project.tcl: [llength $missing] sources are missing, first: [lindex $missing 0]"
}

file mkdir $build_dir
cd $build_dir

if {[file exists $project_name.xise]} {
	project open $project_name.xise
} else {
	project new $project_name.xise
	project set family "Spartan3A and Spartan3AN"
	project set device xc3s1400a
	project set package ft256
	project set speed -4
	project set top_level_module_type "HDL"
	project set synthesis_tool "XST (VHDL/Verilog)"
	project set "Preferred Language" "VHDL"

	foreach f $sources {
		xfile add [file join $root $f]
	}
	project set top "rtl" "s16_spartan"
	if {$aes50} {
		project set "Generics, Parameters" "G_AES50=true" -process "Synthesize - XST"
	}

	project set "Optimization Effort" "High" -process "Synthesize - XST"
	project set "Max Fanout" "100000" -process "Synthesize - XST"
	project set "Perform Timing-Driven Packing and Placement" "true" -process "Map"
	project set "Unused IOB Pins" "Float" -process "Generate Programming File"
	project set "Drive Done Pin High" "true" -process "Generate Programming File"
	project set "Enable Internal Done Pipe" "true" -process "Generate Programming File"
	project set "UserID Code (8 Digit Hexadecimal)" "0x0F3216A0" -process "Generate Programming File"
}

if {[lsearch -exact $argv build] >= 0} {
	process run "Generate Programming File"
}

project close
