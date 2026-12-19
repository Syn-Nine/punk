// Test-only allocation markers for instrumented headless executions.
module punk;
import std::collections;

struct PerfCountingAllocator (Allocator) {
    Allocator inner;
    int requests;
    HashMap{usz, sz} sizes;
    sz live_bytes;
    sz baseline_bytes;
    sz peak_bytes;
}

PerfCountingAllocator* perf_allocator;

fn void*? PerfCountingAllocator.acquire(&self, sz size, AllocInitType init, sz alignment) @dynamic {
    void* result = self.inner.acquire(size, init, alignment)!;
    self.requests++;
    self.track(result, size);
    return result;
}

fn void*? PerfCountingAllocator.resize(&self, void* old, sz size, sz alignment) @dynamic {
    usz old_key = (usz)old;
    void* result = self.inner.resize(old, size, alignment)!;
    self.requests++;
    self.forget(old_key);
    self.track(result, size);
    return result;
}

fn void PerfCountingAllocator.release(&self, void* old, bool aligned) @dynamic {
    self.forget((usz)old);
    self.inner.release(old, aligned);
}

fn void PerfCountingAllocator.track(&self, void* ptr, sz size) {
    if (ptr == null) return;
    self.sizes.set((usz)ptr, size);
    self.live_bytes += size;
    sz additional = self.live_bytes - self.baseline_bytes;
    if (additional > self.peak_bytes) self.peak_bytes = additional;
}

fn void PerfCountingAllocator.forget(&self, usz key) {
    if (try size = self.sizes.get(key)) {
        self.sizes.remove(key);
        self.live_bytes -= size;
    }
}

fn int perf_alloc_cli(String[] args) {
    PerfCountingAllocator tracker = { .inner = mem };
    // Keep tracker storage outside the measured allocator.
    tracker.sizes.init(tracker.inner);
    defer tracker.sizes.free();
    perf_allocator = &tracker;
    defer perf_allocator = null;
    int status = 0;
    mem::@scoped(&tracker) {
        status = run_headless_cli(args);
    };
    return status;
}

fn void Compiler.register_perf_allocation_natives(Compiler* self) {
    self.register_builtin("perf::allocation_start", {}, TYPE_INVALID, &perf_allocation_start);
    self.register_builtin("perf::allocation_count", {}, self.checker.basic_types.type_int, &perf_allocation_count);
    self.register_builtin("perf::peak_live_bytes", {}, self.checker.basic_types.type_int, &perf_peak_live_bytes);
}

fn VmValue? perf_allocation_start(Vm* vm, VmValue[] args) {
    if (perf_allocator != null) {
        perf_allocator.requests = 0;
        perf_allocator.baseline_bytes = perf_allocator.live_bytes;
        perf_allocator.peak_bytes = 0;
    }
    return {};
}

fn VmValue? perf_allocation_count(Vm* vm, VmValue[] args) =>
    int_value(perf_allocator == null ? 0 : perf_allocator.requests);

fn VmValue? perf_peak_live_bytes(Vm* vm, VmValue[] args) {
    sz peak = perf_allocator == null ? 0 : perf_allocator.peak_bytes;
    if (peak > int::max) return vm.native_error("benchmark peak live bytes exceed the sample range.");
    return int_value((int)peak);
}
