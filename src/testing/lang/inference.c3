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
        { "reject-a-non-boolean-dynamic-condition", "expected a bool operand." },
        { "reject-incompatible-dynamic-assignment", "value is incompatible with the destination type." },
        { "dynamic-while-condition", "expected a bool operand." },
        { "dynamic-ternary-condition", "expected a bool operand." },
        { "inferred-dynamic-list-element-fault", "value is incompatible with the destination type." },
    };
    CompilerErrorSpec[*] compiler_errors = {
        { "reject-a-change-of-representation", CHECKER, "assignment type is incompatible with target type `int`." },
        { "require-an-inference-source", PARSER, "auto requires an initializer." },
        { "reject-a-different-inferred-type", CHECKER, "assignment type is incompatible with target type `string`." },
        { "reject-a-typekind-declaration", PARSER, "TypeKind is not a user-declarable type." },
        { "out-of-range-integer-in-type-inspection", COMPILER, "integer literal is outside the range of int." },
        { "scalar-type-argument", CHECKER, "only list types accept an element type." },
        { "nested-scalar-type-argument", CHECKER, "only list types accept an element type." },
        { "auto-type-inspection", CHECKER, "auto cannot store a type inspection result." },
        { "dynamic-type-inspection", CHECKER, "assignment type is incompatible with target type `var`." },
        { "predicate-arity", CHECKER, "parameter count mismatch for function `is_list`." },
        { "inferred-list-element-mismatch", CHECKER, "assignment type is incompatible with target type `int`." },
    };
    return run_suite("inference", &cases, &runtime_errors, &compiler_errors);
}
