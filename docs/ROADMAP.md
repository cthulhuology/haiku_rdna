# Incremental development path

The current GGUF foundation work is broken into concrete, reviewed slices in
[GGUF_M0.md](GGUF_M0.md). It keeps ROCr initially and separates core buffer/flow/
indexing work from reductions, quantization and full-model execution.

The [M0 core compute implementation](M0_COMPUTE.md) now passes buffer/view,
registration, branch/index, masked add/scale, grid-stride loop and native 2-D
checks. Next is the validated GGUF handoff, followed by M1 typed conversions and
tensor primitives; retain `rdna_tensor.f` for M1/M2.

1. Extend the existing compute laboratory: typed values, decimal float literals,
   input buffers and bounds predicates, global loads with waits, multiply/divide,
   comparisons and structured divergent control flow. Add tests at each opcode
   boundary before exposing a word. Add tail masking before arbitrary grid sizes.
   Provide 2D indexing, time/uniform input and RGBA buffers, then a display upload
   adapter to reuse haiku's raylib window. Haiku's transcendental words need
   native ISA operations or deliberate approximations, not a GLSL compiler.
2. The first all-Forth ELF writer, ROCr allocation/loader/queue/signal adapter,
   and raylib native-haiku viewer are implemented (`elf.f`, `hsa.f`,
   `build-haiku.f`; see HAIKU.md). Extend this from the current float subset to
   the full haiku language, configurable canvas, input uniforms and typed values. Keep the stable kernel ABI and readback suite
   while changing only the host side. Emit full metadata before targeting HIP
   module loading or general external consumers.
3. Replace ROCr progressively: first retain HSA allocation and submit known AQL
   packets directly; then implement `/dev/kfd` version/topology discovery,
   process aperture setup, GPU allocation/map ioctls and DRM render-node support,
   queue creation, doorbell mapping, signal/event handling and cleanup in Forth.
   Reuse the Linux uAPI structs from installed `linux/kfd_ioctl.h`; verify sizes
   and offsets against C rather than copying magic layouts. Queue lifetime,
   GPU faults, cache coherency, interrupt completion, scratch/CWSR backing and
   reset behavior need explicit handling. Direct KFD dispatch remains future
   work; this milestone uses ROCr's queue/allocation/ELF loader implementation.
4. Begin llama.cpp integration with standalone tensor kernels: fill/copy,
   contiguous elementwise add/multiply/scale, activation, then RMSNorm and RoPE.
   Preserve ggml's shape/stride/type semantics and compare against CPU results
   using per-operation tolerances, odd shapes and quantized inputs. Add an
   opt-in ggml backend adapter only after buffer ownership and synchronization
   are stable. Avoid changing llama.cpp's normal backend until these checks pass.
5. Implement reductions and tiled GEMV, then quantized dequantize+dot kernels.
   Add LDS and barriers, tune memory placement and occupancy, then evaluate
   gfx1151 WMMA for f16/bf16 tiles. Replacing rocBLAS or hipBLASLt wholesale is
   a separate large task: layout, numerical modes, accumulation precision,
   batching, quantization formats and performance all need measured coverage.

The current project does not patch llama.cpp or replace any ROCm library.
ROCm runtime removal and general host backend coverage remain separate work from the now-implemented
all-Forth haiku host orchestration and native device instruction stream.
