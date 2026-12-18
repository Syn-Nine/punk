module punk::testing::lang;

fn bool run_constants_suite() {
    CaseSpec[*] cases = {
        value_case("constants/scalar-literals"),
        value_case("constants/earlier-constant-chain"),
        value_case("constants/grouped-initializers"),
        value_case("constants/integer-arithmetic"),
        value_case("constants/signed-remainder"),
        value_case("constants/integer-powers"),
        value_case("constants/integer-bounds"),
        value_case("constants/division-and-promotion"),
        value_case("constants/float-arithmetic"),
        value_case("constants/pi"),
        value_case("constants/utf8-concatenation"),
        value_case("constants/empty-concatenation"),
        value_case("constants/mutable-copy"),
        value_case("constants/local-name-first-handler"),
        value_case("constants/local-name-second-handler"),
        value_case("constants/logical-folding"),
        value_case("constants/logical-short-circuit"),
        value_case("constants/folded-enum-guards-index"),

        runtime_error_case("constants/folded-divisor-runtime", "runtime error divide by zero."),
        runtime_error_case("constants/nonfinite-runtime-narrowing", "float to int conversion out of range."),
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
    return run_suite("constants", &cases, &compiler_errors);
}
