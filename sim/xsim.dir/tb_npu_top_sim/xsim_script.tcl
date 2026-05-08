set_param project.enableReportConfiguration 0
load_feature core
current_fileset
xsim {tb_npu_top_sim} -autoloadwcfg -tclbatch {gui_wave.tcl}
