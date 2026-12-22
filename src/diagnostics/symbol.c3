//---------------------------------------------------------
// diagnostics reports for symbol table
//---------------------------------------------------------
module punk;


//---------------------------------------------------------
fn void Diagnostics.report_symbol_failed_to_get_symbol_ref(Diagnostics* self, Token id) {
    Diagnostic d = {
        .severity = ERROR,
        .component = SYMBOL,
        .span = id.span,
        .message = self.format_message("failed to get symbol reference for `%s`.", id.text),
    };
    self.push(d);
}


//---------------------------------------------------------
fn void Diagnostics.report_symbol_symbol_is_not_callable(Diagnostics* self, Token id) {
    Diagnostic d = {
        .severity = ERROR,
        .component = SYMBOL,
        .span = id.span,
        .message = self.format_message("symbol `%s` is not callable.", id.text),
    };
    self.push(d);
}