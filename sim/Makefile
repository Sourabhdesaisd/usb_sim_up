XRUN          ?= xrun
TEST          ?= usb_phy_reset_clock_mode_test
SEED          ?= 1
USB_RANDOM_PKTS ?= 500
XRUN_TIMESCALE ?= 1ns/1ps
LOG           ?= $(TEST).log

.PHONY: help run compile clean regression
help:
	@echo "make run TEST=<uvm_test_class> SEED=<seed>"
	@echo "make regression"
	@echo "Default random packets per speed: $(USB_RANDOM_PKTS)"

run:
	$(XRUN) -64bit -uvm -sv -access +rwc -coverage all -timescale $(XRUN_TIMESCALE) -f filelist.f -top tb_top \
	  +UVM_TESTNAME=$(TEST) -svseed $(SEED) +USB_RANDOM_PKTS=$(USB_RANDOM_PKTS) -l $(LOG)

compile:
	$(XRUN) -64bit -uvm -sv -access +rwc -coverage all -timescale $(XRUN_TIMESCALE) -f filelist.f -top tb_top -elaborate -l compile.log

regression:
	python3 run_regression.py

clean:
	rm -rf xcelium.d INCA_libs cov_work *.log *.shm *.key *.history *.diag *.err

