module punk::testing::lang;
import std::io;

fn bool run_math_suite() {
    CaseSpec[*] cases = {
        value_case("math/basic"),
        value_case("math/numeric-separators"),
        value_case("math/modulus"),
        value_case("math/power-cast-and-typed-list"),
    };
    io::printn("Pending math fixtures: test/lang/pending/math-natives.punk requires the native math library.");
    return run_suite("math", &cases);
}
