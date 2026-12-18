//-----------------------------------------------------------------------------
// diagnostics reports for lexer
//-----------------------------------------------------------------------------
module punk;

//-----------------------------------------------------------------------------
fn void Diagnostics.report_lexer_unexpected_character(Diagnostics* self, SourceSpan span, char c) {
    Diagnostic d = {
        .severity = ERROR,
        .component = LEXER,
        .span = span,
        .message = string::format(mem, "unexpected character `%c`.", c)
    };
    self.push(d);
}


//-----------------------------------------------------------------------------
fn void Diagnostics.report_lexer_unexpected_end_of_file(Diagnostics* self, SourceSpan span, String help) {
    Diagnostic d = {
        .severity = ERROR,
        .component = LEXER,
        .span = span,
        .message = string::format(mem, "unexpected end of file."),
        .help = help,
    };
    self.push(d);
}


//-----------------------------------------------------------------------------
fn void Diagnostics.report_lexer_invalid_utf8_sequence_in_string_literal(Diagnostics* self, SourceSpan span) {
    Diagnostic d = {
        .severity = ERROR,
        .component = LEXER,
        .span = span,
        .message = string::format(mem, "invalid UTF-8 sequence in string literal."),
    };
    self.push(d);
}

