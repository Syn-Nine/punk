module punk::testing::lang;

fn SuiteResult run_constants_suite() {
    String[*] cases = {
        "scalar-literals",
        "earlier-constant-chain",
        "grouped-initializers",
        "integer-arithmetic",
        "signed-remainder",
        "integer-powers",
        "integer-bounds",
        "division-and-promotion",
        "float-arithmetic",
        "pi",
        "utf8-concatenation",
        "empty-concatenation",
        "mutable-copy",
        "local-name-first-handler",
        "local-name-second-handler",
        "logical-folding",
        "logical-short-circuit",
        "folded-enum-guards-index",
    };
    RuntimeErrorSpec[*] runtime_errors = {
        { "folded-divisor-runtime", "runtime error divide by zero.", { 224, 19, 27 } },
        { "nonfinite-runtime-narrowing", "float to int conversion out of range.", { 230, 18, 16 } },
    };
    CompilerErrorSpec[*] compiler_errors = {
        { "missing-type", PARSER, "expected an explicit constant type.", { 2, 11, 6 } },
        { "missing-initializer", PARSER, "expected a constant initializer.", { 2, 21, 1 } },
        { "group-arity", PARSER, "assignment count mismatch.", { 2, 5, 18 } },
        { "dynamic-type", CHECKER, "invalid constant type.", { 2, 5, 21 } },
        { "container-type", CHECKER, "invalid constant type.", { 2, 5, 29 } },
        { "implicit-narrowing", CHECKER, "assignment type is incompatible with target type `int`.", { 2, 22, 5 } },
        { "mutable-source", CHECKER, "constant initializer requires an earlier constant.", { 3, 23, 6 } },
        { "forward-reference", RESOLVER, "failed to resolve identifier `REWARD`.", { 2, 23, 6 } },
        { "group-source-scope", RESOLVER, "failed to resolve identifier `REWARD`.", { 2, 35, 6 } },
        { "leaking-local-source", RESOLVER, "failed to resolve identifier `REWARD`.", { 6, 23, 6 } },
        { "write-constant", CHECKER, "cannot assign to constant `REWARD`.", { 3, 5, 6 } },
        { "compound-write-constant", CHECKER, "cannot assign to constant `REWARD`.", { 3, 5, 6 } },
        { "parallel-write-constant", CHECKER, "cannot assign to constant `REWARD`.", { 4, 12, 6 } },
        { "literal-overflow", CHECKER, "integer constant is outside the range of int.", { 2, 24, 13 } },
        { "addition-overflow", CHECKER, "integer constant is outside the range of int.", { 2, 24, 17 } },
        { "power-overflow", CHECKER, "integer constant is outside the range of int.", { 2, 24, 6 } },
        { "negation-overflow", CHECKER, "integer constant is outside the range of int.", { 3, 27, 1 } },
        { "remainder-by-zero", CHECKER, "integer remainder by zero in constant initializer.", { 2, 27, 1 } },
    };
    return run_suite("constants", &cases, &runtime_errors, &compiler_errors);
}
