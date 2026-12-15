SF ?= sf
CC ?= cc
PYTHON ?= python3
ROCM ?= /opt/amd
RDNA_CORE = rdna_asm.f rdna_stack.f rdna_kernel.f shader_source.f

CFLAGS ?= -O2 -g -Wall -Wextra -Werror

# Production programs compile from SwiftForth sources only. C/Python/LLVM
# remain explicit test-oracle dependencies, never part of this default build.
PROGRAMS = rdna35 rdna-run haiku-rdna rdna-list
TEST_PROGRAMS = test-m0-compute test-m0-runtime dispatch test-hsa glsl-reference elf-test salon-check salon-reference math-kernel complex-kernel glsl-dump
all: $(PROGRAMS)
native: all

rdna35: build.f rdna35.f $(RDNA_CORE) elf.f
	$(SF) build.f
	mv -f rdna35.next rdna35

rdna-run: build-run.f shader_source.f hsa.f
	$(SF) build-run.f
	mv -f rdna-run.next rdna-run

dispatch: tests/oracles/dispatch.c
	$(CC) -std=c11 $(CFLAGS) -I$(ROCM)/include $< -L$(ROCM)/lib -Wl,-rpath,$(ROCM)/lib -lhsa-runtime64 -o $@

build:
	mkdir -p build

build/%.bin: examples/%.forth rdna35 | build
	./rdna35 $< $@

build/%.co: examples/%.forth rdna35 | build
	./rdna35 --elf $< $@

examples: build/ramp.co build/constant.co build/gradient.co build/checker.co

test: rdna35
	$(PYTHON) tests/test.py

oracle: rdna35
	$(PYTHON) tests/test.py --oracle

gpu-test: rdna35 dispatch
	$(PYTHON) tests/test.py --gpu

run: rdna-run build/ramp.co
	./rdna-run build/ramp.co 256 build/ramp.u32

# Preserve audit reports/images in build/ and unrelated editor/recovery files.
clean: clean-tests
	rm -f $(PROGRAMS) $(addsuffix .next,$(PROGRAMS))

clean-tests:
	rm -f $(TEST_PROGRAMS)
	rm -rf __pycache__ tests/__pycache__ tests/oracles/__pycache__ tools/__pycache__

# Explicit opt-in only; this deletes recorded audit evidence and rendered images.
clean-results:
	rm -rf build

# The original independent C runtime adapter is available for cross-checks.
legacy-oracles: dispatch

.SECONDARY:

.PHONY: all native examples test oracle gpu-test run clean clean-tests clean-results legacy-oracles

# All-SwiftForth native haiku path. Requires sibling raylib.f / ffi.f bindings.
haiku-rdna: haiku_slideshow.f rdna_control.f rdna_random.f haiku_state.f rdna_complex.f shader_language.f build-haiku.f haiku-rdna.f rdna_math.f rdna35.f $(RDNA_CORE) elf.f hsa.f
	$(SF) build-haiku.f
	mv -f haiku-rdna.next haiku-rdna

test-hsa: test-hsa.f rdna35.f $(RDNA_CORE) elf.f hsa.f
	$(SF) test-hsa.f

forth-gpu-test: test-hsa
	./test-hsa

glsl-reference: tests/reference_options.f tests/glsl-reference.f ../haiku/haiku.f ../haiku/glsl_emit.f
	$(SF) tests/glsl-reference.f

haiku-test: haiku-rdna glsl-reference
	$(PYTHON) tests/haiku_test.py

haiku-run: haiku-rdna
	./haiku-rdna ../haiku/salon/minimal.forth

.PHONY: forth-gpu-test haiku-test haiku-run

# Corpus inventory and real native-compiler sweep; render mode adds a test oracle.
SALON_AUDIT_FLAGS ?=

salon-check: rdna_control.f rdna_random.f haiku_state.f rdna_complex.f shader_language.f tools/salon-check.f rdna35.f $(RDNA_CORE) rdna_math.f haiku-rdna.f
	$(SF) tools/salon-check.f

salon-reference: tests/reference_options.f tools/salon-reference.f ../haiku/haiku.f ../haiku/glsl_emit.f
	$(SF) tools/salon-reference.f

salon-audit: salon-check
	$(PYTHON) tools/test_salon_audit.py
	$(PYTHON) tools/salon_audit.py $(SALON_AUDIT_FLAGS)

salon-audit-render: salon-check salon-reference haiku-rdna
	$(PYTHON) tools/test_salon_audit.py
	$(PYTHON) tools/salon_audit.py --render $(SALON_AUDIT_FLAGS)

.PHONY: salon-audit salon-audit-render

math-test: dispatch
	$(PYTHON) tests/math_test.py

math-gpu-test: dispatch
	$(PYTHON) tests/math_test.py --gpu

.PHONY: math-test math-gpu-test

# Focused comparison/logic matrix on the real GPU; LLVM remains a test oracle.
.PHONY: comparison-test
comparison-test: dispatch
	python3 tests/math_test.py --comparisons-only

.PHONY: transcendental-test
transcendental-test: dispatch
	$(PYTHON) tests/transcendental_test.py

.PHONY: trig-test
trig-test: dispatch
	$(PYTHON) tests/trig_test.py

.PHONY: language-test
language-test:
	$(PYTHON) tests/language_test.py

.PHONY: complex-test
complex-test: dispatch
	$(PYTHON) tests/complex_test.py

.PHONY: features-test
features-test: haiku-rdna salon-reference
	$(PYTHON) tests/features_test.py

# Interactive native slideshow integration tests (GPU and display required).
slideshow-test: haiku-rdna
	$(PYTHON) tests/slideshow_test.py

.PHONY: slideshow-test

# Real GPU/oracle checks at matching rectangular sizes and a live X11 resize.
resolution-test: haiku-rdna glsl-reference
	$(PYTHON) tests/resolution_test.py

.PHONY: resolution-test

# Optional Python verification of the all-Forth integer CLI against CPU/Python.
native-cli-test: rdna35 rdna-run
	$(PYTHON) tests/native_cli_test.py

.PHONY: native-cli-test

# CPU-only native shader annotation/disassembly. No GPU runtime or LLVM at run time.
rdna-list: build-list.f rdna_disasm.f shader_listing.f shader_language.f haiku-rdna.f rdna_math.f rdna_complex.f rdna_control.f rdna_random.f haiku_state.f $(RDNA_CORE)
	$(SF) build-list.f
	mv -f rdna-list.next rdna-list

listing-test: rdna-list
	$(PYTHON) tests/listing_test.py

.PHONY: listing-test

# Native M0-A buffer ownership, registration, kernargs and 2-D descriptor gate.
test-m0-runtime: test-m0-runtime.f rdna_asm.f elf.f hsa.f | build
	$(SF) test-m0-runtime.f

m0-runtime-test: test-m0-runtime
	./test-m0-runtime

.PHONY: m0-runtime-test

test-m0-compute: test-m0-compute.f rdna_asm.f rdna_scalar.f rdna_flow.f rdna_compute.f elf.f hsa.f
	$(SF) test-m0-compute.f

m0-compute-test: test-m0-compute
	./test-m0-compute

m0-test: m0-runtime-test m0-compute-test

.PHONY: m0-compute-test m0-test

# LLVM/Python are optional independent verification, never production inputs.
m0-oracle:
	$(PYTHON) tests/m0_test.py

.PHONY: m0-oracle

m0-examples: tools/m0-dump.f rdna_compute.f rdna_scalar.f rdna_flow.f rdna_disasm.f elf.f hsa.f | build
	$(SF) tools/m0-dump.f

.PHONY: m0-examples
