module punk::testing::lang;

fn SuiteResult run_expressions_suite() {
    String[*] cases = {
        "treasure-reward",
        "shield-damage",
        "fractional-movement",
        "reverse-direction",
        "average-points",
        "course-progress",
        "full-crates",
        "signed-quotient",
        "loose-potions",
        "cycling-frames",
        "signed-remainder",
        "square-area",
        "chained-powers",
        "chained-powers-float",
        "objective-equality",
        "affordable-dash",
        "countdown-boundary",
        "dash-requirements",
        "door-access",
        "negated-pause",
        "short-circuit-and",
        "short-circuit-or",
        "reward-grouping",
        "negative-power",
        "combined-requirements",
        "logical-branch-layout",
        "signed-exponents",
        "logical-index-operands",
        "multiplicative-remainder-grouping",
        "remainder-multiplication-grouping",
        "division-remainder-grouping",
        "remainder-division-grouping",
        "multiplicative-chain",
        "remainder-additive-and-unary",
        "remainder-cast-and-power",
        "remainder-conditional-and-range",
        "remainder-constant-parity",
    };
    RuntimeErrorSpec[*] runtime_errors = {
        { "zero-integer-divisor", "runtime error divide by zero." },
        { "zero-remainder-divisor", "runtime error modulus by zero." },
        { "taken-logical-index-fault", "list index is out of bounds." },
    };
    CompilerErrorSpec[*] compiler_errors = {
        { "division-narrowing", CHECKER, "assignment type is incompatible with target type `int`." },
        { "non-boolean-operand", CHECKER, "logical operand must have type bool." },
        { "integer-literal-overflow", COMPILER, "integer literal is outside the range of int." },
        { "single-ampersand", PARSER, "'&' marks a reference and cannot be used as a binary operator." },
        { "single-pipe", LEXER, "unexpected character `|`." },
    };
    return run_suite("expressions", &cases, &runtime_errors, &compiler_errors);
}
