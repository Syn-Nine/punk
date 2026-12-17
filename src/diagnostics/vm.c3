//-----------------------------------------------------------------------------
// diagnostics reports for bytecode image
//-----------------------------------------------------------------------------
module punk;
import std::io;


//-----------------------------------------------------------------------------
fn void Diagnostics.report_vm_boolean_operand_required(Diagnostics* self, SourceSpan span) {
    self.push({
        .severity = ERROR,
        .component = VM,
        .span = span,
        .message = "expected a bool operand.",
    });
}


//-----------------------------------------------------------------------------
fn void Diagnostics.report_vm_invalid_comparison(Diagnostics* self, SourceSpan span) {
    self.push({
        .severity = ERROR,
        .component = VM,
        .span = span,
        .message = "incompatible comparison operands.",
    });
}


//-----------------------------------------------------------------------------
fn void Diagnostics.report_vm_cannot_compare_equality_of_floats(Diagnostics* self, SourceSpan span) {
    self.push({
        .severity = ERROR,
        .component = VM,
        .span = span,
        .message = "cannot compare equality of float values.",
    });
}


//-----------------------------------------------------------------------------
fn void Diagnostics.report_vm_dump_unknown_instruction(Diagnostics* self, VmOp inst) {
    self.push({
        .severity = ERROR,
        .component = VM,
        .span = {},
        .message = string::format(mem, "unknown instruction in image dump `%s`.", inst)
    });
}


//-----------------------------------------------------------------------------
fn void Diagnostics.report_vm_invalid_argument_range(Diagnostics* self, SourceSpan span) {
    Diagnostic d = {
        .severity = ERROR,
        .component = VM,
        .span = span,
        .message = string::format(mem, "invalid argument range.")
    };
    self.push(d);
}


//-----------------------------------------------------------------------------
fn void Diagnostics.report_vm_invalid_frame_ptr(Diagnostics* self) {
    Diagnostic d = {
        .severity = ERROR,
        .component = VM,
        .span = {},
        .message = string::format(mem, "invalid VM frame pointer.")
    };
    self.push(d);
}


//-----------------------------------------------------------------------------
fn void Diagnostics.report_vm_invalid_register_address(Diagnostics* self, int idx, int capacity) {
    Diagnostic d = {
        .severity = ERROR,
        .component = VM,
        .span = {},
        .message = string::format(mem, "invalid VM register address=%d, capacity=%d.", idx, capacity)
    };
    self.push(d);
}


//-----------------------------------------------------------------------------
fn void Diagnostics.report_vm_invalid_global_address(Diagnostics* self, int idx, int capacity) {
    Diagnostic d = {
        .severity = ERROR,
        .component = VM,
        .span = {},
        .message = string::format(mem, "invalid VM global address=%d, capacity=%d.", idx, capacity)
    };
    self.push(d);
}


//-----------------------------------------------------------------------------
fn void Diagnostics.report_vm_unrecognized_inst_in_executive(Diagnostics* self, VmInst inst) {
    Diagnostic d = {
        .severity = ERROR,
        .component = VM,
        .span = {},
        .message = string::format(mem, "unrecognized instruction in VM Executive `%s`.", inst.op)
    };
    self.push(d);
}


//-----------------------------------------------------------------------------
fn void Diagnostics.report_vm_string_concat_expected_two_strings(Diagnostics* self, SourceSpan span) {
    self.push({
        .severity = ERROR,
        .component = VM,
        .span = span,
        .message = string::format(mem, "string concatenation expected two strings."),
    });
}


//-----------------------------------------------------------------------------
fn void Diagnostics.report_vm_negation_requires_numeric_operand(Diagnostics* self, SourceSpan span) {
    self.push({
        .severity = ERROR,
        .component = VM,
        .span = span,
        .message = "negation requires a numeric operand.",
    });
}


//-----------------------------------------------------------------------------
fn void Diagnostics.report_vm_runtime_string_too_large(Diagnostics* self, SourceSpan span) {
    self.push({
        .severity = ERROR,
        .component = VM,
        .span = span,
        .message = "runtime string too large.",
    });
}


//-----------------------------------------------------------------------------
fn void Diagnostics.report_vm_failed_to_allocate_runtime_string(Diagnostics* self, SourceSpan span) {
    self.push({
        .severity = ERROR,
        .component = VM,
        .span = span,
        .message = "failed to allocate runtime string.",
    });
}


//-----------------------------------------------------------------------------
fn void Diagnostics.report_vm_runtime_divide_by_zero(Diagnostics* self, SourceSpan* span) {
    self.push({
        .severity = ERROR,
        .component = VM,
        .span = *span,
        .message = "runtime error divide by zero.",
    });
}


//-----------------------------------------------------------------------------
fn void Diagnostics.report_vm_runtime_modulus_by_zero(Diagnostics* self, SourceSpan span) {
    self.push({
        .severity = ERROR,
        .component = VM,
        .span = span,
        .message = "runtime error modulus by zero.",
    });
}
