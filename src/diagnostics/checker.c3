//-----------------------------------------------------------------------------
// diagnostics reports for type checker
//-----------------------------------------------------------------------------
module punk;



//-----------------------------------------------------------------------------
fn void Diagnostics.report_checker_unexpected_expression_kind(Diagnostics* self, Expression expr) {
    Diagnostic d = {
        .severity = ERROR,
        .component = CHECKER,
        .span = expr.span,
        .message = string::format(mem, "unexpected expression kind `%s`.", expr.kind),
    };
    self.push(d);
}


//-----------------------------------------------------------------------------
fn void Diagnostics.report_checker_unexpected_statement_kind(Diagnostics* self, Statement stmt) {
    Diagnostic d = {
        .severity = ERROR,
        .component = CHECKER,
        .span = stmt.span,
        .message = string::format(mem, "unexpected statement kind `%s`.", stmt.kind),
    };
    self.push(d);
}



//-----------------------------------------------------------------------------
fn void Diagnostics.report_checker_type_not_recognized(Diagnostics* self, Token token) {
    Diagnostic d = {
        .severity = ERROR,
        .component = CHECKER,
        .span = token.span,
        .message = string::format(mem, "type not recognized `%s`.", token.text),
    };
    self.push(d);
}


//-----------------------------------------------------------------------------
fn void Diagnostics.report_checker_expected_type_expression(Diagnostics* self, SourceSpan span) {
    Diagnostic d = {
        .severity = ERROR,
        .component = CHECKER,
        .span = span,
        .message = string::format(mem, "expected type expression."),
    };
    self.push(d);
}
