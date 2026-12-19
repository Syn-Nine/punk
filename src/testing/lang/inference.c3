module punk::testing::lang;

fn SuiteResult run_inference_suite() {
    String[*] cases = {
        "declare-the-units-of-a-game-rule",
        "infer-a-checkpoint-count",
        "infer-a-typed-inventory",
        "represent-different-reward-kinds",
        "store-heterogeneous-event-payloads",
        "infer-from-a-dynamic-source",
        "compare-fixed-and-dynamic-storage",
        "distinguish-typed-and-mixed-lists",
        "print-a-type-during-debugging",
        "dispatch-a-reward-by-runtime-kind",
        "recognize-numeric-and-collection-payloads",
        "guard-a-dynamic-score-update",
        "nested-type-inspection-does-not-execute",
        "grouped-inference-and-shadowing",
        "function-and-conditional-types",
        "dynamic-predicates-and-conditions",
        "inferred-dynamic-list-elements",
        "type-inspection-in-constant",
        "signed-integer-bounds-in-type-inspection",
        "inferred-nested-list-coercion",
    };
    RuntimeErrorSpec[*] runtime_errors = {
        { "reject-a-non-boolean-dynamic-condition", "expected a bool operand.", { 103, 8, 5 } },
        { "reject-incompatible-dynamic-assignment", "value is incompatible with the destination type.", { 111, 13, 6 } },
        { "dynamic-while-condition", "expected a bool operand.", { 205, 11, 4 } },
        { "dynamic-ternary-condition", "expected a bool operand.", { 212, 18, 8 } },
        { "inferred-dynamic-list-element-fault", "value is incompatible with the destination type.", { 218, 17, 6 } },
    };
    CompilerErrorSpec[*] compiler_errors = {
        { "reject-a-change-of-representation", CHECKER, "assignment type is incompatible with target type `int`.", { 3, 13, 4 } },
        { "require-an-inference-source", PARSER, "auto requires an initializer.", { 2, 5, 4 } },
        { "reject-a-different-inferred-type", CHECKER, "assignment type is incompatible with target type `string`.", { 3, 13, 1 } },
        { "reject-a-typekind-declaration", PARSER, "TypeKind is not a user-declarable type.", { 3, 5, 8 } },
        { "out-of-range-integer-in-type-inspection", COMPILER, "integer literal is outside the range of int.", { 2, 18, 10 } },
        { "scalar-type-argument", CHECKER, "only list types accept an element type.", { 2, 24, 11 } },
        { "nested-scalar-type-argument", CHECKER, "only list types accept an element type.", { 2, 31, 11 } },
        { "auto-type-inspection", CHECKER, "auto cannot store a type inspection result.", { 1, 54, 9 } },
        { "dynamic-type-inspection", CHECKER, "assignment type is incompatible with target type `var`.", { 1, 56, 9 } },
        { "predicate-arity", CHECKER, "parameter count mismatch for function `is_list`.", { 1, 51, 7 } },
        { "inferred-list-element-mismatch", CHECKER, "assignment type is incompatible with target type `int`.", { 4, 15, 5 } },
    };
    return run_suite("inference", &cases, &runtime_errors, &compiler_errors);
}
