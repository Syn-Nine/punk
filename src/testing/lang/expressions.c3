module punk::testing::lang;

fn bool run_expressions_suite() {
    CaseSpec[*] cases = {
        value_case("expressions/treasure-reward"),
        value_case("expressions/shield-damage"),
        value_case("expressions/fractional-movement"),
        value_case("expressions/reverse-direction"),
        value_case("expressions/average-points"),
        value_case("expressions/course-progress"),
        value_case("expressions/full-crates"),
        value_case("expressions/signed-quotient"),
        value_case("expressions/loose-potions"),
        value_case("expressions/cycling-frames"),
        value_case("expressions/signed-remainder"),
        value_case("expressions/square-area"),
        value_case("expressions/chained-powers"),
        value_case("expressions/chained-powers-float"),
        value_case("expressions/objective-equality"),
        value_case("expressions/affordable-dash"),
        value_case("expressions/countdown-boundary"),
        value_case("expressions/dash-requirements"),
        value_case("expressions/door-access"),
        value_case("expressions/negated-pause"),
        value_case("expressions/short-circuit-and"),
        value_case("expressions/short-circuit-or"),
        value_case("expressions/reward-grouping"),
        value_case("expressions/negative-power"),
        value_case("expressions/combined-requirements"),
        value_case("expressions/logical-branch-layout"),
        value_case("expressions/signed-exponents"),
        value_case("expressions/logical-index-operands"),

        runtime_error_case("expressions/zero-integer-divisor", "runtime error divide by zero."),
        runtime_error_case("expressions/zero-remainder-divisor", "runtime error modulus by zero."),
        runtime_error_case("expressions/taken-logical-index-fault", "list index is out of bounds."),
    };
    CompilerErrorSpec[*] compiler_errors = {
        { "division-narrowing", CHECKER, "assignment type is incompatible with target type `int`." },
        { "non-boolean-operand", CHECKER, "logical operand must have type bool." },
    };
    return run_suite("expressions", &cases, &compiler_errors);
}
