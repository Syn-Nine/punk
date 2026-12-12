//-----------------------------------------------------------------------------
// diagnostics reports for symbol resolver
//-----------------------------------------------------------------------------
module punk;


//-----------------------------------------------------------------------------
fn void Diagnostics.report_resolver_attempted_to_shadow_constant(Diagnostics* self, Token token) {
    Diagnostic d = {
        .severity = ERROR,
        .component = RESOLVER,
        .span = token.span,
        .message = string::format(mem, "attempted to shadow constant in declaration `%s`.", token.text),
    };
    self.push(d);
}

//-----------------------------------------------------------------------------
fn void Diagnostics.report_resolver_attempted_to_shadow_function(Diagnostics* self, Token token) {
    Diagnostic d = {
        .severity = ERROR,
        .component = RESOLVER,
        .span = token.span,
        .message = string::format(mem, "attempted to shadow function in declaration `%s`.", token.text),
    };
    self.push(d);
}


//-----------------------------------------------------------------------------
fn void Diagnostics.report_resolver_failed_to_declare_var(Diagnostics* self, Token token) {
    Diagnostic d = {
        .severity = ERROR,
        .component = RESOLVER,
        .span = token.span,
        .message = string::format(mem, "failed to declare variable `%s`.", token.text),
    };
    self.push(d);
}



//-----------------------------------------------------------------------------
fn void Diagnostics.report_resolver_failed_to_resolve_identifier(Diagnostics* self, SourceSpan span, String name) {
    Diagnostic d = {
        .severity = ERROR,
        .component = RESOLVER,
        .span = span,
        .message = string::format(mem, "failed to resolve identifier `%s`.", name),
    };
    self.push(d);
}



//-----------------------------------------------------------------------------
fn void Diagnostics.report_resolver_unexpected_expression_kind(Diagnostics* self, Expression expr) {
    Diagnostic d = {
        .severity = ERROR,
        .component = RESOLVER,
        .span = expr.span,
        .message = string::format(mem, "unexpected expression kind `%s`.", expr.kind),
    };
    self.push(d);
}


//-----------------------------------------------------------------------------
fn void Diagnostics.report_resolver_unexpected_statement_kind(Diagnostics* self, Statement stmt) {
    Diagnostic d = {
        .severity = ERROR,
        .component = RESOLVER,
        .span = stmt.span,
        .message = string::format(mem, "unexpected statement kind `%s`.", stmt.kind),
    };
    self.push(d);
}


