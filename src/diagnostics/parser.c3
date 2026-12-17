//-----------------------------------------------------------------------------
// diagnostics reports for parser
//-----------------------------------------------------------------------------
module punk;



//-----------------------------------------------------------------------------
fn void Diagnostics.report_parser_assignment_count_mismatch(Diagnostics* self, SourceSpan span) {
    Diagnostic d = {
        .severity = ERROR,
        .component = PARSER,
        .span = span,
        .message = "assignment count mismatch.",
    };
    self.push(d);
}


// todo break these into individual coded errors
//-----------------------------------------------------------------------------
fn void Diagnostics.report_parser_consume_error(Diagnostics* self, SourceSpan span, String message) {
    Diagnostic d = {
        .severity = ERROR,
        .component = PARSER,
        .span = span,
        .message = message,
    };
    self.push(d);
}


//-----------------------------------------------------------------------------
fn void Diagnostics.report_parser_expected_expression(Diagnostics* self, Token token) {
    Diagnostic d = {
        .severity = ERROR,
        .component = PARSER,
        .span = token.span,
        .message = "expected expression.",
    };
    self.push(d);
}


//-----------------------------------------------------------------------------
fn void Diagnostics.report_parser_expected_handler_kind(Diagnostics* self, Token token) {
    Diagnostic d = {
        .severity = ERROR,
        .component = PARSER,
        .span = token.span,
        .message = string::format(mem, "unexpected handler kind `%s`.", token.text),
    };
    self.push(d);
}



//-----------------------------------------------------------------------------
fn void Diagnostics.report_parser_expected_lbrace_for_handler(Diagnostics* self, Token token) {
    Diagnostic d = {
        .severity = ERROR,
        .component = PARSER,
        .span = token.span,
        .message = "expected '{' for handler.",
    };
    self.push(d);
}


//-----------------------------------------------------------------------------
fn void Diagnostics.report_parser_invalid_statement_in_global(Diagnostics* self, SourceSpan span) {
    Diagnostic d = {
        .severity = ERROR,
        .component = PARSER,
        .span = span,
        .message = "invalid statement in global namespace.",
    };
    self.push(d);
}

