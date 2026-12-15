\ SwiftForth x86_64 adapter for the installed ROCr/HSA shared library.
\ No custom C shim: this file owns allocation, loading, packet submission and
\ completion handling. ROCr still implements the underlying KFD/runtime work.
\
\ Typical use, on a single host thread with no concurrent launches:
\   count bytes-per-item gpu-open
\   elf-address elf-size gpu-kernel
\   ... fill optional fields through gpu-arguments ...
\   gpu-launch  gpu-output ...read completed results...  gpu-close
\ gpu-launch waits for completion, so callers can reuse arguments/output after
\ it returns. A timeout leaves in-flight set; the application must exit rather
\ than freeing memory which a GPU might still be using.
\
\ HSA handles are 8-byte structs. Under the x86_64 SysV ABI each passes/returns
\ in one integer register, so these bindings use ordinary SwiftForth cells.
\ HSA enum/status outputs are 32 bits and are read with L@, not cell-wide @.
\ Layout source: /opt/amd/include/hsa/hsa.h, large-model little-endian ABI.
package rdna-hsa

\ SwiftForth dlopen uses RTLD_GLOBAL. Load system libdrm first so ROCr's older
\ bundled copies cannot interpose on the Mesa symbols used by raylib.
library libdrm.so.2
library libdrm_amdgpu.so.1
library /opt/amd/lib/libhsa-runtime64.so

\ Acquire one ROCr runtime reference before enumeration or other HSA calls.
function: hsa_init ( -- e )

\ Release that reference after queues, signals, objects and buffers are gone.
function: hsa_shut_down ( -- e )

\ Convert a status into a borrowed NUL-terminated diagnostic string.
\ The second argument is the address of a pointer-sized result slot.
function: hsa_status_string ( e a -- e )

\ Visit every CPU/GPU agent; cb is a native callback pointer, a is user data.
function: hsa_iterate_agents ( cb a -- e )

\ Query an agent attribute into caller-provided storage; i selects its type.
function: hsa_agent_get_info ( h i a -- e )

\ Visit the allocation regions associated with an agent.
function: hsa_agent_iterate_regions ( h cb a -- e )

\ Query a region attribute, such as segment or allocation flags.
function: hsa_region_get_info ( h i a -- e )

\ Allocate n bytes in region h; a points to a slot receiving the CPU pointer.
function: hsa_memory_allocate ( h n a -- e )

\ Free the exact allocation pointer returned by hsa_memory_allocate.
function: hsa_memory_free ( a -- e )

\ Grant n agents access to an allocation: agent-handle array, optional flags
\ array (NULL here), then allocation pointer. CPU visibility alone is not enough.
function: hsa_amd_agents_allow_access ( n a a a -- e )

\ Register an existing host span. The returned GPU alias need not equal the
\ host pointer. Its access list grants the selected agent access directly.
function: hsa_amd_memory_lock ( a n a n a -- e )

\ Unlock the ORIGINAL host pointer, after all GPU users and views are gone.
function: hsa_amd_memory_unlock ( a -- e )

\ Wrap an in-memory ELF byte range in a reader handle returned through a slot.
\ Keep those ELF bytes alive until the reader is destroyed after loading.
function: hsa_code_object_reader_create_from_memory ( a n a -- e )

\ Release the reader; a frozen executable has its own loaded code/resources.
function: hsa_code_object_reader_destroy ( h -- e )

\ Create an executable: profile, float-rounding mode, option string or NULL,
\ then the address receiving the handle. This adapter requests BASE/default.
function: hsa_executable_create_alt ( i i a a -- e )

\ Load reader h into executable h for agent h; the last two pointers are
\ optional loader options and a loaded-object result, both NULL here.
function: hsa_executable_load_agent_code_object ( h h h a a -- e )

\ Finish loading and freeze the executable before looking up dispatch symbols.
function: hsa_executable_freeze ( h a -- e )

\ Find an executable symbol: executable, NUL-terminated name, agent pointer,
\ result-handle pointer. The agent argument is a pointer to a handle, not a handle.
function: hsa_executable_get_symbol_by_name ( h a a a -- e )

\ Query a symbol attribute; attribute 22 returns its 64-bit kernel object.
function: hsa_executable_symbol_get_info ( h i a -- e )

\ Unload executable code/resources after all dispatches using them complete.
function: hsa_executable_destroy ( h -- e )

\ Create a queue: agent, requested slots, type, error callback, callback data,
\ private/group segment hints, and result-pointer slot. We use SINGLE producer.
function: hsa_queue_create ( h n i a a n n a -- e )

\ Destroy a queue only when this adapter has no outstanding dispatch.
function: hsa_queue_destroy ( a -- e )

\ Atomically advance the queue write index by n and return the old index.
\ This reserves a ticket; it does not publish a valid packet or ring a doorbell.
function: hsa_queue_add_write_index_relaxed ( a n -- u )

\ Create a signal: initial value, consumer count, consumer array, result slot.
\ A zero consumer count/NULL array permits all agents to access it.
function: hsa_signal_create ( n n a a -- e )

\ Destroy a signal after no queued operation can still access its handle.
function: hsa_signal_destroy ( h -- e )

\ Release-store a signal value. Used both to reset completion and to ring the
\ queue's doorbell after all packet stores are visible.
function: hsa_signal_store_screlease ( h n -- )

\ Acquire-load a signal. Observing completion zero pairs with the dispatch's
\ release fence, so the host may then read GPU-written output.
function: hsa_signal_load_scacquire ( h -- n )

\ Scratch slot receiving a borrowed diagnostic pointer from hsa_status_string.
variable error-string

\ Consume success (zero); otherwise print ROCr's status/string and THROW -200.
\ Host helpers use this after each status-returning call. Enumeration callbacks
\ return errors to ROCr instead of throwing across the foreign callback boundary.
: check-hsa ( e -- )
   ?dup if dup . error-string hsa_status_string drop
      error-string @ ?dup if zcount type cr then
      -200 throw
   then ;

\ Selected handles survive enumeration. Callback scratch is valid only while
\ the synchronous iterate call is running; this adapter is not reentrant.
variable gpu-agent variable cpu-agent variable arg-region
variable cb-agent variable cb-region variable info

\ Agent visitor, called by ROCr rather than directly by Forth application code.
\ _PARAM_0 is the agent handle; _PARAM_1 (unused) is the user-data pointer.
\ Attribute 17 is DEVICE: CPU=0, GPU=1. Attribute 0 is NAME. Select gfx1151 by
\ runtime name, not by the host CPU's marketing name. Return zero to continue.
: (agent-cb) ( -- e )
   _param_0 cb-agent !
   cb-agent @ 17 info hsa_agent_get_info ?dup if exit then
   info l@ 0= if cb-agent @ cpu-agent ! then
   info l@ 1 = if
      cb-agent @ 0 pad hsa_agent_get_info ?dup if exit then
      pad zcount s" gfx1151" compare 0= if cb-agent @ gpu-agent ! then
   then 0 ;

\ Build the callable C-ABI trampoline passed to hsa_iterate_agents.
' (agent-cb) 0 callback: agent-cb

\ CPU-region visitor used by gpu-open. Attribute 0 is SEGMENT (GLOBAL=0);
\ attribute 1 is GLOBAL_FLAGS, whose bit 0 marks kernarg-capable memory.
\ That CPU region supplies host-accessible arguments and experimental output.
: (region-cb) ( -- e )
   _param_0 cb-region !
   cb-region @ 0 info hsa_region_get_info ?dup if exit then
   info l@ 0= if
      cb-region @ 1 info hsa_region_get_info ?dup if exit then
      info l@ 1 and if cb-region @ arg-region ! then
   then 0 ;

\ C-ABI trampoline passed to hsa_agent_iterate_regions.
' (region-cb) 0 callback: region-cb

\ Resource slots are zero until acquired and reset to zero after destruction.
\ queue is a CPU pointer to hsa_queue_t; completion/executable/reader/symbol
\ are opaque handles. kernel-object is the dispatch value resolved from .kd.
variable initialized variable queue variable completion
variable executable variable reader variable symbol variable kernel-object

\ output-buffer/arguments are allocation pointers, not HSA handles.
\ item-count fixes launch geometry; output-bytes fixes the readback byte range.
variable output-buffer variable arguments variable output-bytes variable item-count

\ packet points into the queue ring. packet-index is the monotonically growing
\ ticket, not the wrapped slot number. in-flight prevents unsafe teardown.
variable packet variable packet-index variable deadline variable in-flight
variable argument-bytes variable kernel-args variable kernel-y
variable grid-y
\ Handles bound through gpu-bind remain retained until explicitly unbound.
\ Raw argument writes are still supported for legacy callers, with caller
\ responsibility for any pointers written without gpu-bind.
create bindings 8192 cells allot
bindings 8192 cells erase

\ Fixed-capacity handle registry: records never move, but handles increase on
\ reuse so stale handles cannot refer to a new allocation. A view retains its
\ immediate parent. All operations belong to one serial context/host thread.
32 constant buffer-limit
8 cells constant /buffer
create buffers buffer-limit /buffer * allot
buffers buffer-limit /buffer * erase
variable next-buffer-id
\ Record cells: id, host, GPU alias, bytes, kind(1 owned/2 locked/3 view),
\ parent handle, child count, GPU access bits (read=1/write=2).
\ Zero id marks an unused slot. Registered spans default to GPU read-only.
: idle ( -- )
   in-flight @ s" outstanding GPU work" ?err ;
: context? ( -- )
   initialized @ 0= s" GPU context is not open" ?err idle ;
: buffer-record ( handle -- record )
   dup 0= s" invalid GPU buffer handle" ?err
   buffers buffer-limit /buffer * bounds do
      dup i @ = if drop i unloop exit then
   /buffer +loop drop true s" stale GPU buffer handle" ?err 0 ;
: unused-buffer ( -- record )
   buffers buffer-limit /buffer * bounds do
      i @ 0= if i unloop exit then
   /buffer +loop true s" GPU buffer registry full" ?err 0 ;
: identify-buffer ( record -- handle )
   1 next-buffer-id +! next-buffer-id @ dup rot ! ;
: release-buffer ( record -- )
   {: rec :}
   rec 6 cells + @ s" GPU buffer still has views" ?err
   rec 4 cells + @ case
      1 of rec cell+ @ hsa_memory_free check-hsa endof
      2 of rec cell+ @ hsa_amd_memory_unlock check-hsa endof
      3 of -1 rec 5 cells + @ buffer-record 6 cells + +! endof
   endcase rec /buffer erase ;
public

\ Allocate a reusable host-visible, GPU-accessible buffer, independent of the
\ output compatibility wrapper. Caller owns its handle until free/close.
: gpu-buffer ( bytes -- handle )
   context? dup 0> 0= s" invalid GPU allocation size" ?err
   unused-buffer {: bytes rec :}
   arg-region @ bytes rec cell+ hsa_memory_allocate check-hsa
   \ Record ownership before granting access, so gpu-close can recover failures.
   1 rec 4 cells + ! bytes rec 3 cells + ! 3 rec 7 cells + !
   rec identify-buffer
   rec cell+ @ rec 2 cells + !
   1 gpu-agent 0 rec cell+ @ hsa_amd_agents_allow_access check-hsa ;

\ Register borrowed host storage without taking ownership of its mapping.
\ The owner MUST keep it mapped until this handle is freed. Avoid overlapping
\ registrations; derive checked views from a single registered owner instead.
\ GPU access is declared read-only; owned buffers supply checked outputs.
\ No CPU reads/writes are allowed during dispatch (coarse-grained contract).
: gpu-lock ( host bytes -- handle )
   context? unused-buffer {: host bytes rec :}
   host 0> 0= bytes 0> 0= or s" invalid host span" ?err
   host bytes + host u< s" host span overflow" ?err
   buffers buffer-limit /buffer * bounds do
      i @ if i 4 cells + @ 3 <> if
         host i cell+ @ i 3 cells + @ + u<
         i cell+ @ host bytes + u< and s" overlapping GPU registration" ?err
      then then
   /buffer +loop
   host bytes gpu-agent 1 rec 2 cells + hsa_amd_memory_lock check-hsa
   host rec cell+ ! bytes rec 3 cells + ! 2 rec 4 cells + ! 1 rec 7 cells + !
   rec identify-buffer ;

\ Make an offset/length view, retaining its parent. Subtraction avoids an
\ offset+length overflow; zero-byte views are valid but cannot bind FP32 data.
: gpu-view ( parent offset bytes -- handle )
   context? unused-buffer >r 2 pick buffer-record r>
   {: parent offset bytes owner rec :}
   offset 0< bytes 0< or s" negative GPU view range" ?err
   offset owner 3 cells + @ > s" GPU view offset outside buffer" ?err
   bytes owner 3 cells + @ offset - > s" GPU view outside buffer" ?err
   owner cell+ @ offset + rec cell+ !
   owner 2 cells + @ offset + rec 2 cells + !
   bytes rec 3 cells + ! 3 rec 4 cells + ! parent rec 5 cells + !
   owner 7 cells + @ rec 7 cells + !
   1 owner 6 cells + +! rec identify-buffer ;

\ Release a buffer or view. A parent with live views cannot be released.
: gpu-free ( handle -- )
   context? dup {: handle :}
   bindings 8192 cells bounds do
      handle i @ = s" GPU buffer is still bound to kernargs" ?err
   cell +loop buffer-record release-buffer ;

\ Clear a pointer slot and release its binding before freeing/replacing data.
: gpu-unbind ( argument-offset -- )
   context? dup 0< over 7 and or s" unaligned pointer argument" ?err
   dup argument-bytes @ 8 - > s" pointer argument outside kernargs" ?err
   dup 8 / cells bindings + 0 swap ! arguments @ + 0 swap ! ;

\ Borrow CPU/GPU ranges between launches; never assume these addresses equal
\ for locked memory. Raw pointers become invalid when the handle is released.
: gpu-host ( handle -- address bytes )
   context? buffer-record dup cell+ @ swap 3 cells + @ ;
: gpu-address ( handle -- address bytes )
   context? buffer-record dup 2 cells + @ swap 3 cells + @ ;

\ Declared device access, inherited by views. Borrowed registrations are inputs
\ in M0; only owned buffers may be outputs through the checked compute layer.
: gpu-access ( handle -- bits ) context? buffer-record 7 cells + @ ;

\ Bind a live buffer/view's GPU address into an aligned u64 kernarg field.
\ This checks argument bounds; the kernel-specific layer must validate its
\ access span, layout and alias policy. Unbind before freeing a bound handle.
: gpu-bind ( handle argument-offset -- )
   context? {: handle offset :}
   offset 0< offset 7 and or s" unaligned pointer argument" ?err
   argument-bytes @ 8 < offset argument-bytes @ 8 - > or
      s" pointer argument outside kernargs" ?err
   handle gpu-address drop arguments @ offset + !
   handle bindings offset 8 / cells + ! ;

\ Query the actual allocation size, distinct from a kernel's declared size.
: gpu-argument-bytes ( -- bytes ) argument-bytes @ ;

\ Return the host-accessible output byte range. Read after gpu-launch returns;
\ the range belongs to this adapter and becomes invalid after gpu-close.
: gpu-output ( -- address bytes ) output-buffer @ output-bytes @ ;

\ Borrow kernargs between launches (96 bytes with gpu-open). Byte 0 holds output
\ pointer. Native haiku uses the extended layout documented in HAIKU.md.
\ The older integer kernel declares only the first 8 bytes of this allocation.
: gpu-arguments ( -- address ) arguments @ ;

\ Drop a loaded executable and any reader left by an interrupted load sequence.
\ Keep the queue and allocations so gpu-kernel can replace code between frames.
\ Call only when no dispatch using the old kernel is in flight.
: unload-kernel
   idle 0 kernel-object ! 0 kernel-args ! 0 kernel-y !
   executable @ ?dup if hsa_executable_destroy check-hsa 0 executable ! then
   reader @ ?dup if hsa_code_object_reader_destroy check-hsa 0 reader ! then ;

\ Release all acquired resources after successful completion. Zero checks make
\ normal repeated close calls harmless. An in-flight/timeout state refuses
\ teardown: its buffers and signal may still be referenced by the device.
: gpu-close
   in-flight @ s" outstanding GPU work: exit the process instead of freeing buffers" ?err
   completion @ ?dup if hsa_signal_destroy check-hsa 0 completion ! then
   queue @ ?dup if hsa_queue_destroy check-hsa 0 queue ! then
   unload-kernel
   arguments @ ?dup if hsa_memory_free check-hsa 0 arguments ! then
   output-buffer @ ?dup if hsa_memory_free check-hsa 0 output-buffer ! then
   \ Views can be nested; repeatedly release leaves before their parents.
   buffer-limit 0 do
      buffers buffer-limit /buffer * bounds do
         i @ if i 6 cells + @ 0= if i release-buffer then then
      /buffer +loop
   loop
   bindings 8192 cells erase
   0 argument-bytes !
   initialized @ if hsa_shut_down check-hsa 0 initialized ! then ;

\ Open just the serial runtime and a caller-sized kernarg allocation. The
\ region guarantees >=16-byte alignment; M0 kernels require at most 16.
\ Pair even a partially failed open with gpu-close (unless work timed out).
: gpu-context-open ( kernarg-bytes -- )
   initialized @ s" GPU adapter already open" ?err
   dup 8 65537 within 0= s" kernarg allocation must be 8..65536 bytes" ?err
   argument-bytes !
   bindings 8192 cells erase
   hsa_init check-hsa true initialized !
   0 cpu-agent ! 0 gpu-agent ! 0 arg-region !
   agent-cb 0 hsa_iterate_agents check-hsa
   cpu-agent @ 0= gpu-agent @ 0= or s" CPU or gfx1151 HSA agent missing" ?err
   cpu-agent @ region-cb 0 hsa_agent_iterate_regions check-hsa
   arg-region @ 0= s" kernarg allocation region missing" ?err
   arg-region @ argument-bytes @ arguments hsa_memory_allocate check-hsa
   arguments @ 15 and s" kernarg allocation is not 16-byte aligned" ?err
   1 gpu-agent 0 arguments @ hsa_amd_agents_allow_access check-hsa
   arguments @ argument-bytes @ erase
   32 item-count ! 1 grid-y !
   gpu-agent @ 64 1 0 0 0 0 queue hsa_queue_create check-hsa
   1 0 0 completion hsa_signal_create check-hsa ;

\ Compatibility preset: one output, 96-byte args, exact wave32 grid.
: gpu-open ( count bytes-per-item -- )
   over 0> over 0> and 0= s" invalid output dimensions" ?err
   over 32 mod s" item count must be a multiple of 32" ?err
   over 268435456 > s" item count too large" ?err
   {: count stride :}
   stride 1073741824 count / > s" output too large" ?err
   96 gpu-context-open count item-count ! count stride * output-bytes !
   arg-region @ output-bytes @ output-buffer hsa_memory_allocate check-hsa
   1 gpu-agent 0 output-buffer @ hsa_amd_agents_allow_access check-hsa
   output-buffer @ arguments @ ! ;

\ Replace the kernel between completed launches. The ELF must match this
\ adapter's wave32 geometry, argument capacity, and zero scratch/LDS contract.
\ Freeze the executable, resolve experiment.kd, then retain its kernel object.
\ The reader is discarded after loading, so ELF storage may then be reused.
: gpu-kernel ( elf-address elf-size -- )
   context? {: address bytes :}
   \ This loader accepts our fixed-layout gfx1151 ELF, not arbitrary ELF files.
   bytes 512 < s" truncated native code object" ?err
   address l@ $464c457f <> s" invalid native ELF" ?err
   address 48 + l@ $4a <> s" code object is not gfx1151" ?err
   address 448 + l@ address 452 + l@ or s" scratch/LDS unsupported" ?err
   address 500 + l@ dup $84 $100 or invert and
      swap $84 and $84 <> or s" unsupported system register configuration" ?err
   address 504 + w@ $408 <> s" unsupported wave/kernarg configuration" ?err
   address 456 + l@ argument-bytes @ > s" kernarg allocation too small" ?err
   unload-kernel
   address 456 + l@ kernel-args !
   address 500 + l@ $100 and kernel-y !
   address bytes
   reader hsa_code_object_reader_create_from_memory check-hsa
   0 0 0 executable hsa_executable_create_alt check-hsa
   executable @ gpu-agent @ reader @ 0 0 hsa_executable_load_agent_code_object check-hsa
   executable @ 0 hsa_executable_freeze check-hsa
   executable @ z" experiment.kd" gpu-agent symbol hsa_executable_get_symbol_by_name check-hsa
   symbol @ 22 kernel-object hsa_executable_symbol_get_info check-hsa
   reader @ hsa_code_object_reader_destroy check-hsa 0 reader ! ;

\ Submit one configured wave32-grid dispatch and wait until its output is host-visible.
\ The producer is a single host thread; each call completes before the next.
\ This serial contract keeps the ring from filling and permits one reused signal.
\
\ hsa_queue_t offsets, in bytes (x86_64 large model):
\    8 base_address: pointer to the packet ring
\   16 doorbell_signal: 64-bit signal handle managed by ROCr
\   24 size: uint32 power-of-two slot count (not bytes)
\
\ Each hsa_kernel_dispatch_packet_t occupies exactly 64 bytes:
\    0 header:u16       2 setup:u16 (grid dimension count)
\    4 workgroup_x:u16  6 workgroup_y:u16  8 workgroup_z:u16
\   10 reserved:u16   12 grid_x:u32      16 grid_y:u32  20 grid_z:u32
\   24 private_bytes:u32                28 group_bytes:u32
\   32 kernel_object:u64                40 kernarg_address:pointer
\   48 reserved:u64                     56 completion_signal:u64
: gpu-launch
   context?
   executable @ 0= s" no native kernel loaded" ?err
   kernel-object @ 0= s" kernel load did not complete" ?err
   grid-y @ 1 > kernel-y @ 0= and s" kernel does not enable workgroup Y" ?err

   \ Mark memory as potentially busy before submission. Reset the completion
   \ signal to one; the packet processor decrements it when this dispatch ends.
   1 in-flight ! completion @ 1 hsa_signal_store_screlease

   \ Reserve one monotonically numbered ticket. Relaxed reservation is enough:
   \ visibility of packet contents comes from the later publication/doorbell.
   queue @ 1 hsa_queue_add_write_index_relaxed packet-index !

   \ slot = ticket & (queue.size - 1); packet = queue.base_address + slot*64.
   \ L@ reads the 32-bit size, @ reads the 64-bit ring pointer. Use the runtime's
   \ actual slot count, which may differ from the requested 64.
   packet-index @ queue @ 24 + l@ 1- and 64 * queue @ 8 + @ + packet !

   \ Keep header/setup untouched while building the body. ROCr initializes free
   \ slot headers as INVALID=1, and the consumer invalidates processed packets.
   \ Clearing the entire packet would expose type 0 (VENDOR_SPECIFIC) too early.
   \ Body zeroes provide the reserved fields and zero scratch/LDS byte counts.
   packet @ 4 + 60 erase

   \ Workgroup geometry is 32x1x1, written as three uint16 fields.
   \ A workgroup is one wave; the compiler forms gid = group_id*32 + local_id.
   32 packet @ 4 + w! 1 packet @ 6 + w! 1 packet @ 8 + w!

   \ Grid geometry is physical X x Y x 1, written as uint32 fields.
   \ gpu-open presets Y=1; gpu-dispatch provides explicit physical dimensions.
   item-count @ packet @ 12 + l! grid-y @ packet @ 16 + l! 1 packet @ 20 + l!

   \ kernel-object is ROCr's resolved dispatch object, not the ELF file address
   \ or raw instruction pointer. Kernarg points to our allocated argument block.
   kernel-object @ packet @ 32 + ! arguments @ packet @ 40 + !

   \ Completion is a handle copied into the packet, not a CPU pointer to a cell.
   completion @ packet @ 56 + !

   \ Publish the complete packet with one aligned 32-bit store at byte zero:
   \   low 16 bits (header) = $1402
   \     type=KERNEL_DISPATCH (2) in bits 0..7
   \     barrier bit 8=0 (host already serializes launches)
   \     acquire scope=SYSTEM (2) << 9 = $0400
   \     release scope=SYSTEM (2) << 11 = $1000
   \   high 16 bits (setup) = 1, or 2 when the descriptor enables Y
   \ Together: $00011402 (1-D) or $00021402 (2-D). SYSTEM fences make
   \ arguments visible before
   \ kernel execution and GPU output visible before completion is reported.
   \ On x86_64 an aligned L! is atomic and stores preserve program order. This
   \ supplies release publication here; a weak-memory port needs a real release
   \ primitive. Do not move this store ahead of packet body initialization.
   $00011402 kernel-y @ if $10000 + then packet @ l!

   \ Ring the queue-managed doorbell with the unwrapped ticket, not slot or
   \ ticket+1. The SINGLE queue requires monotonically increasing doorbell values.
   \ This release call follows publication of every field the GPU will consume.
   queue @ 16 + @ packet-index @ hsa_signal_store_screlease

   \ Poll with acquire semantics until the completion decrement reaches zero.
   \ COUNTER is milliseconds; 1 MS yields between polls. The ten-second deadline
   \ is a host wait limit, not cancellation of GPU work. On timeout ?ERR throws
   \ while in-flight stays true, deliberately preventing gpu-close from freeing
   \ potentially live resources. The turnkey caller exits the process on error.
   counter 10000 + deadline !
   begin completion @ hsa_signal_load_scacquire while
      counter deadline @ > s" GPU completion timeout" ?err 1 ms
   repeat 0 in-flight ! ;

\ Explicit physical geometry, independent of buffer allocation. Kernels must
\ mask logical bounds before input loads as well as stores. X is rounded by
\ the caller; zero dimensions are a checked host no-op. One wave/workgroup.
\ Y>1 requires the descriptor's Y system ID, incoming s3 (X remains s2).
: gpu-dispatch ( physical-x physical-y -- )
   context? {: x y :}
   x 0< y 0< or x $ffffffff > or y $ffffffff > or
      s" invalid GPU grid" ?err
   x 0= y 0= or if exit then
   x 31 and s" physical X grid must be a multiple of 32" ?err
   y 1 > kernel-y @ 0= and s" kernel does not enable workgroup Y" ?err
   x item-count ! y grid-y ! gpu-launch ;
end-package
