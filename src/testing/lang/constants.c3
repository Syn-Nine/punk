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
        { "folded-divisor-runtime", "runtime error divide by zero." },
        { "nonfinite-runtime-narrowing", "float to int conversion out of range." },
    };
    CompilerErrorSpec[*] compiler_errors = {
        { "missing-type", PARSER, "expected an explicit constant type." },
        { "missing-initializer", PARSER, "expected a constant initializer." },
        { "group-arity", PARSER, "assignment count mismatch." },
        { "dynamic-type", CHECKER, "invalid constant type." },
        { "container-type", CHECKER, "invalid constant type." },
        { "implicit-narrowing", CHECKER, "assignment type is incompatible with target type `int`." },
        { "mutable-source", CHECKER, "constant initializer requires an earlier constant." },
        { "forward-reference", RESOLVER, "failed to resolve identifier `REWARD`." },
        { "group-source-scope", RESOLVER, "failed to resolve identifier `REWARD`." },
        { "leaking-local-source", RESOLVER, "failed to resolve identifier `REWARD`." },
        { "write-constant", CHECKER, "cannot assign to constant `REWARD`." },
        { "compound-write-constant", CHECKER, "cannot assign to constant `REWARD`." },
        { "parallel-write-constant", CHECKER, "cannot assign to constant `REWARD`." },
        { "literal-overflow", CHECKER, "integer constant is outside the range of int." },
        { "addition-overflow", CHECKER, "integer constant is outside the range of int." },
        { "power-overflow", CHECKER, "integer constant is outside the range of int." },
        { "negation-overflow", CHECKER, "integer constant is outside the range of int." },
        { "remainder-by-zero", CHECKER, "integer remainder by zero in constant initializer." },
    };
    return run_suite("constants", &cases, &runtime_errors, &compiler_errors);
}
