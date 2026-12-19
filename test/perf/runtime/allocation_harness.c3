// Test-only allocation markers for instrumented headless executions.
module punk;

struct PerfCountingAllocator (Allocator) {
    Allocator inner;
    int requests;
}

PerfCountingAllocator* perf_allocator;

fn void*? PerfCountingAllocator.acquire(&self, sz size, AllocInitType init, sz alignment) @dynamic {
    void* result = self.inner.acquire(size, init, alignment)!;
    self.requests++;
    return result;
}

fn void*? PerfCountingAllocator.resize(&self, void* old, sz size, sz alignment) @dynamic {
    void* result = self.inner.resize(old, size, alignment)!;
    self.requests++;
    return result;
}

fn void PerfCountingAllocator.release(&self, void* old, bool aligned) @dynamic {
    self.inner.release(old, aligned);
}

fn int perf_alloc_cli(String[] args) {
    PerfCountingAllocator tracker = { .inner = mem };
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
}

fn VmValue? perf_allocation_start(Vm* vm, VmValue[] args) {
    if (perf_allocator != null) perf_allocator.requests = 0;
    return {};
}

fn VmValue? perf_allocation_count(Vm* vm, VmValue[] args) =>
    int_value(perf_allocator == null ? 0 : perf_allocator.requests);
