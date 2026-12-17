//-----------------------------------------------------------------------------
// diagnostics reports for ir builder
//-----------------------------------------------------------------------------
module punk;
import std::io;

//-----------------------------------------------------------------------------
fn void Diagnostics.report_irbuilder_dump_unknown_instruction(Diagnostics* self, IrInst inst) {
    Diagnostic d = {
        .severity = ERROR,
        .component = IR_BUILDER,
        .span = inst.span,
        .message = string::format(mem, "unknown instruction in IR dump `%s`.", inst.op)
    };
    self.push(d);
}


//-----------------------------------------------------------------------------
fn void Diagnostics.report_irbuilder_func_failed_bb_closed_check(Diagnostics* self, String ftn, int block) {
    Diagnostic d = {
        .severity = ERROR,
        .component = IR_BUILDER,
        .span = {},
        .message = string::format(mem, "function `%s` basic block `BB_%d` not closed.", ftn, block)
    };
    self.push(d);
}


//-----------------------------------------------------------------------------
fn void Diagnostics.report_irbuilder_func_failed_invalid_branch_jump_target(Diagnostics* self, SourceSpan span) {
    Diagnostic d = {
        .severity = ERROR,
        .component = IR_BUILDER,
        .span = span,
        .message = string::format(mem, "function verification failed for invalid branch/jump target"),
    };
    self.push(d);
}


//-----------------------------------------------------------------------------
fn void Diagnostics.report_irbuilder_func_failed_invalid_false_target(Diagnostics* self, SourceSpan span) {
    Diagnostic d = {
        .severity = ERROR,
        .component = IR_BUILDER,
        .span = span,
        .message = string::format(mem, "function verification failed for invalid false target"),
    };
    self.push(d);
}


//-----------------------------------------------------------------------------
fn void Diagnostics.report_irbuilder_func_failed_invalid_branch_condition(Diagnostics* self, SourceSpan span) {
    Diagnostic d = {
        .severity = ERROR,
        .component = IR_BUILDER,
        .span = span,
        .message = string::format(mem, "function verification failed for invalid branch condition"),
    };
    self.push(d);
}


