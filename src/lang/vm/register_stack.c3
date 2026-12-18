//-----------------------------------------------------------------------------
// structure and utilities for the register stack
//-----------------------------------------------------------------------------
module punk;
import std::io;


//-----------------------------------------------------------------------------
// STRUCTURES
//-----------------------------------------------------------------------------

struct RegisterStack {
    VmValue* data;
    int count;
    int capacity;
}


//-----------------------------------------------------------------------------
fn void? RegisterStack.create(RegisterStack* stack) {
    // io::printn("Creating Register Stack");
    stack.ensure_capacity(1024)!;
}


//-----------------------------------------------------------------------------
fn void? RegisterStack.ensure_capacity(RegisterStack* stack, int count) {
    long req_capacity = (long)stack.count + count;
    // The VM reports capacity and allocation faults with the current source span.
    if (count < 0 || req_capacity > MAX_STACK_SIZE || req_capacity > sz::max / VmValue::size) {
        return VM_ERROR~;
    }
    if (req_capacity <= stack.capacity) return;

    int new_capacity = stack.capacity == 0 ? 1024 : stack.capacity;
    while (new_capacity < req_capacity) new_capacity *= 2;
    if (new_capacity > sz::max / VmValue::size) new_capacity = (int)req_capacity;
    stack.data = (VmValue*)alloc::realloc_try(mem, stack.data, VmValue::size * new_capacity)!;
    stack.capacity = new_capacity;
    // io::printfn("New Register Stack Capacity: %d", new_capacity);
}


//-----------------------------------------------------------------------------
fn void RegisterStack.destroy(RegisterStack* stack) {
    free(stack.data);
}