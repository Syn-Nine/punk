//-----------------------------------------------------------------------------
// diagnostics reports for type checker
//-----------------------------------------------------------------------------
module punk;

fn void Diagnostics.report_checker_boolean_operand_required(Diagnostics* self, SourceSpan span) {
    self.push({
        .severity = ERROR,
        .component = CHECKER,
        .span = span,
        .message = "logical operand must have type bool.",
    });
}


//-----------------------------------------------------------------------------
fn void Diagnostics.report_checker_type_not_basic(Diagnostics* self, SourceSpan span, TypeKind kind) {
    Diagnostic d = {
        .severity = ERROR,
        .component = CHECKER,
        .span = span,
        .message = string::format(mem, "type kind is not a basic type `%s`.", kind),
    };
    self.push(d);
}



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
        .message = "expected type expression.",
    };
    self.push(d);
}


//-----------------------------------------------------------------------------
fn void Diagnostics.report_checker_cannot_assign_to_constant(Diagnostics* self, Token target) {
    Diagnostic d = {
        .severity = ERROR,
        .component = CHECKER,
        .span = target.span,
        .message = string::format(mem, "cannot assign to constant `%s`.", target.text),
    };
    self.push(d);
}


//-----------------------------------------------------------------------------
fn void Diagnostics.report_checker_invalid_assignment_target(Diagnostics* self, Token target) {
    Diagnostic d = {
        .severity = ERROR,
        .component = CHECKER,
        .span = target.span,
        .message = string::format(mem, "invalid assignment target `%s`.", target.text),
    };
    self.push(d);
}



//-----------------------------------------------------------------------------
fn void Diagnostics.report_checker_invalid_constant_type(Diagnostics* self, SourceSpan span) {
    Diagnostic d = {
        .severity = ERROR,
        .component = CHECKER,
        .span = span,
        .message = "invalid constant type.",
    };
    self.push(d);
}


//-----------------------------------------------------------------------------
fn void Diagnostics.report_checker_invalid_constant_initializer_type(Diagnostics* self, SourceSpan span) {
    Diagnostic d = {
        .severity = ERROR,
        .component = CHECKER,
        .span = span,
        .message = "invalid constant initializer type.",
    };
    self.push(d);
}


//-----------------------------------------------------------------------------
fn void Diagnostics.report_checker_assignment_has_incompatible_types(Diagnostics* self, SourceSpan span, String name) {
    Diagnostic d = {
        .severity = ERROR,
        .component = CHECKER,
        .span = span,
        .message = string::format(mem, "assignment type is incompatible with target type `%s`.", name),
    };
    self.push(d);
}


//-----------------------------------------------------------------------------
fn void Diagnostics.report_checker_binary_has_incompatible_types(Diagnostics* self, SourceSpan span, String lhs_name, String rhs_name) {
    Diagnostic d = {
        .severity = ERROR,
        .component = CHECKER,
        .span = span,
        .message = string::format(mem, "binary operation has incompatible types `%s` and `%s`.", lhs_name, rhs_name),
    };
    self.push(d);
}


//-----------------------------------------------------------------------------
fn void Diagnostics.report_checker_failed_to_check_identifier(Diagnostics* self, Token id) {
    Diagnostic d = {
        .severity = ERROR,
        .component = CHECKER,
        .span = id.span,
        .message = string::format(mem, "failed to check identifier `%s`.", id.text),
    };
    self.push(d);
}


//-----------------------------------------------------------------------------
fn void Diagnostics.report_checker_missing_signature(Diagnostics* self, Token id) {
    Diagnostic d = {
        .severity = ERROR,
        .component = CHECKER,
        .span = id.span,
        .message = string::format(mem, "missing function signature for `%s`.", id.text),
    };
    self.push(d);
}


//-----------------------------------------------------------------------------
fn void Diagnostics.report_checker_parameter_count_mismatch(Diagnostics* self, SourceSpan span, Token id) {
    Diagnostic d = {
        .severity = ERROR,
        .component = CHECKER,
        .span = span,
        .message = string::format(mem, "parameter count mismatch for function `%s`.", id.text),
    };
    self.push(d);
}


//-----------------------------------------------------------------------------
fn void Diagnostics.report_checker_function_has_no_return_type(Diagnostics* self, Token id) {
    Diagnostic d = {
        .severity = ERROR,
        .component = CHECKER,
        .span = id.span,
        .message = string::format(mem, "function `%s` has no return type.", id.text),
    };
    self.push(d);
}


//-----------------------------------------------------------------------------
fn void Diagnostics.report_checker_expected_argument_type(Diagnostics* self, SourceSpan span, String name) {
    Diagnostic d = {
        .severity = ERROR,
        .component = CHECKER,
        .span = span,
        .message = string::format(mem, "expected argument type `%s`.", name),
    };
    self.push(d);
}


// todo break these into individual coded errors
//-----------------------------------------------------------------------------
fn void Diagnostics.report_checker_const_eval_error(Diagnostics* self, SourceSpan span, String message) {
    self.push({
        .severity = ERROR,
        .component = CHECKER,
        .span = span,
        .message = message,
    });
}

//-----------------------------------------------------------------------------
fn void Diagnostics.report_checker_condition_not_bool(Diagnostics* self, SourceSpan span) {
    self.push({
        .severity = ERROR,
        .component = CHECKER,
        .span = span,
        .message = "condition must have type bool.",
    });
}


//-----------------------------------------------------------------------------
fn void Diagnostics.report_checker_ternary_branch_types(Diagnostics* self, SourceSpan span, String then_type, String else_type) {
    self.push({
        .severity = ERROR,
        .component = CHECKER,
        .span = span,
        .message = string::format(mem, "ternary branches have incompatible types `%s` and `%s`.", then_type, else_type),
    });
}


//-----------------------------------------------------------------------------
fn void Diagnostics.report_checker_invalid_cast(Diagnostics* self, SourceSpan span, String from, String to) {
    self.push({
        .severity = ERROR,
        .component = CHECKER,
        .span = span,
        .message = string::format(mem, "cannot cast `%s` to `%s`.", from, to),
    });
}


//-----------------------------------------------------------------------------
fn void Diagnostics.report_checker_cannot_index_type(Diagnostics* self, SourceSpan span) {
    self.push({
        .severity = ERROR,
        .component = CHECKER,
        .span = span,
        .message = "cannot index type.",
    });
}


//-----------------------------------------------------------------------------
fn void Diagnostics.report_checker_string_index_must_be_type_int(Diagnostics* self, SourceSpan span) {
    self.push({
        .severity = ERROR,
        .component = CHECKER,
        .span = span,
        .message = "string index must be an integer type.",
    });
}


//-----------------------------------------------------------------------------
fn void Diagnostics.report_checker_expression_not_writeable(Diagnostics* self, SourceSpan span) {
    self.push({
        .severity = ERROR,
        .component = CHECKER,
        .span = span,
        .message = "expression is not writeable.",
    });
}

//-----------------------------------------------------------------------------
fn void Diagnostics.report_checker_enum_requires_initializer(Diagnostics* self, SourceSpan span) {
    self.push({
        .severity = ERROR,
    .component = CHECKER,
    .span = span,
    .message = "enum declarations require an initializer."
    });
}


//-----------------------------------------------------------------------------
fn void Diagnostics.report_checker_expected_numeric_negation(Diagnostics* self, SourceSpan span) {
    self.push({
        .severity = ERROR,
    .component = CHECKER,
    .span = span,
    .message = "negation requires a numeric operand."
    });
}


// todo - break these into individual error reports
//-----------------------------------------------------------------------------
fn void Diagnostics.report_checker_list_error(Diagnostics* self, SourceSpan span, String message) {
    self.push({ .severity = ERROR, .component = CHECKER, .span = span, .message = message });
}


// todo - break these into individual error reports
//-----------------------------------------------------------------------------
fn void Diagnostics.report_checker_loop_error(Diagnostics* self, SourceSpan span, String message) {
    self.push({ .severity = ERROR, .component = CHECKER, .span = span, .message = message });
}
