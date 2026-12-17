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
