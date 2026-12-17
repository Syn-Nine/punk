//-----------------------------------------------------------------------------
// diagnostics reports for compiler
//-----------------------------------------------------------------------------
module punk;


//-----------------------------------------------------------------------------
fn void Diagnostics.report_compiler_module_is_empty(Diagnostics* self) {
    Diagnostic d = {
        .severity = WARNING,
        .component = COMPILER,
        .span = {},
        .message = string::format(mem, "module is empty."),
    };
    self.push(d);
}


//-----------------------------------------------------------------------------
fn void Diagnostics.report_compiler_cannot_coerce_types(Diagnostics* self, SourceSpan span, String src, String dst) {
    Diagnostic d = {
        .severity = WARNING,
        .component = COMPILER,
        .span = span,
        .message = string::format(mem, "cannot coerce type from `%s` to `%s`.", src, dst),
    };
    self.push(d);
}


//-----------------------------------------------------------------------------
fn void Diagnostics.report_compiler_cannot_make_default_value(Diagnostics* self, SourceSpan span) {
    Diagnostic d = {
        .severity = WARNING,
        .component = COMPILER,
        .span = span,
        .message = string::format(mem, "cannot make default value for type."),
    };
    self.push(d);
}


//-----------------------------------------------------------------------------
fn void Diagnostics.report_compiler_unexpected_binary_kind(Diagnostics* self, Token token) {
    Diagnostic d = {
        .severity = ERROR,
        .component = COMPILER,
        .span = token.span,
        .message = string::format(mem, "unexpected binary token kind `%s`.", token.kind),
    };
    self.push(d);
}


//-----------------------------------------------------------------------------
fn void Diagnostics.report_compiler_unexpected_expression_kind(Diagnostics* self, Expression expr) {
    Diagnostic d = {
        .severity = ERROR,
        .component = COMPILER,
        .span = expr.span,
        .message = string::format(mem, "unexpected expression kind `%s`.", expr.kind),
    };
    self.push(d);
}


//-----------------------------------------------------------------------------
fn void Diagnostics.report_compiler_unexpected_statement_kind(Diagnostics* self, Statement stmt) {
    Diagnostic d = {
        .severity = ERROR,
        .component = COMPILER,
        .span = stmt.span,
        .message = string::format(mem, "unexpected statement kind `%s`.", stmt.kind),
    };
    self.push(d);
}


//-----------------------------------------------------------------------------
fn void Diagnostics.report_compiler_unexpected_unary_kind(Diagnostics* self, Token token) {
    Diagnostic d = {
        .severity = ERROR,
        .component = COMPILER,
        .span = token.span,
        .message = string::format(mem, "unexpected unary token kind `%s`.", token.kind),
    };
    self.push(d);
}


//-----------------------------------------------------------------------------
fn void Diagnostics.report_compiler_unexpected_value_kind(Diagnostics* self, Token token) {
    Diagnostic d = {
        .severity = ERROR,
        .component = COMPILER,
        .span = token.span,
        .message = string::format(mem, "unexpected value token kind `%s`.", token.kind),
    };
    self.push(d);
}


//-----------------------------------------------------------------------------
fn void Diagnostics.report_compiler_unknown_function_definition(Diagnostics* self, Token id) {
    Diagnostic d = {
        .severity = ERROR,
        .component = COMPILER,
        .span = id.span,
        .message = string::format(mem, "unknown function definition `%s`.", id.text),
    };
    self.push(d);
}


//-----------------------------------------------------------------------------
fn void Diagnostics.report_compiler_unexpected_ir_type_kind(Diagnostics* self, SourceSpan span, TypeKind kind) {
    Diagnostic d = {
        .severity = ERROR,
        .component = COMPILER,
        .span = span,
        .message = string::format(mem, "unexpected IR type kind `%s`.", kind),
    };
    self.push(d);
}


//-----------------------------------------------------------------------------
fn void Diagnostics.report_compiler_unexpected_storage_location_kind(Diagnostics* self, SourceSpan span, StorageKind kind) {
    Diagnostic d = {
        .severity = ERROR,
        .component = COMPILER,
        .span = span,
        .message = string::format(mem, "unexpected storage location kind `%s`.", kind),
    };
    self.push(d);
}



//-----------------------------------------------------------------------------
fn void Diagnostics.report_compiler_storage_root_doesnt_match_frame_root(Diagnostics* self, SourceSpan span, int frame_root, int active_frame_root) {
    Diagnostic d = {
        .severity = ERROR,
        .component = COMPILER,
        .span = span,
        .message = string::format(mem, "storage frame root %d doesn't match active frame root %d.", frame_root, active_frame_root),
    };
    self.push(d);
}



//-----------------------------------------------------------------------------
fn void Diagnostics.report_compiler_invalid_constant_location(Diagnostics* self, SourceSpan span) {
    Diagnostic d = {
        .severity = ERROR,
        .component = COMPILER,
        .span = span,
        .message = "invalid constant location.",
    };
    self.push(d);
}



//-----------------------------------------------------------------------------
fn void Diagnostics.report_compiler_invalid_constant_value_kind(Diagnostics* self, SourceSpan span) {
    Diagnostic d = {
        .severity = ERROR,
        .component = COMPILER,
        .span = span,
        .message = "invalid constant valud kind.",
    };
    self.push(d);
}