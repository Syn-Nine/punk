//-----------------------------------------------------------------------------
// diagnostics reports for language tester
//-----------------------------------------------------------------------------
module punk;

//-----------------------------------------------------------------------------
fn void Diagnostics.report_langtest_argument_count_mismatch(Diagnostics* self) {
    Diagnostic d = {
        .severity = ERROR,
        .component = LANG_TEST,
        .span = {},
        .message = string::format(mem, "argument count mismatch.")
    };
    self.push(d);
}


//-----------------------------------------------------------------------------
fn void Diagnostics.report_langtest_argument_type_mismatch(Diagnostics* self) {
    Diagnostic d = {
        .severity = ERROR,
        .component = LANG_TEST,
        .span = {},
        .message = string::format(mem, "argument type mismatch.")
    };
    self.push(d);
}


//-----------------------------------------------------------------------------
fn void Diagnostics.report_langtest_expect_eq_failed(Diagnostics* self, SourceSpan* span) {
    Diagnostic d = {
        .severity = ERROR,
        .component = LANG_TEST,
        .span = *span,
        .message = string::format(mem, "expect_eq test failed.")
    };
    self.push(d);
}


