module punk::testing::lang;

fn SuiteResult run_objects_suite() {
    String[*] cases = {
        "review_shape_join_keeps_common_type",
        "review_copy_does_not_share_nested_shape",
        "review_object_in_list_copy",
        "review_cast_dynamic_object_value",
        "review_empty_false_and_unicode_keys",
        "review_integer_key_boundaries",
        "review_traversal_snapshots_computed_key",
        "review_equal_values_distinct_key_kinds",
        "character_literal",
        "different_shapes",
        "computed_initializer",
        "function_initializer",
        "infer_scalar_fields",
        "infer_typed_list",
        "explicit_float_field",
        "explicit_list_field",
        "explicit_dynamic_field",
        "inferred_dynamic_field",
        "inspect_dynamic_payload",
        "dot_update",
        "dot_read_copy",
        "computed_string_lookup",
        "dot_and_bracket_equivalent",
        "lookup_unknown_shape",
        "sparse_integer_keys",
        "integer_and_string_key_distinct",
        "signed_integer_keys",
        "string_key_spelling",
        "enum_key_lookup",
        "enum_dot_string_equivalent",
        "enum_keys_and_values",
        "add_known_member",
        "insert_computed_key",
        "insert_dynamic_source",
        "insert_container_copy",
        "replace_existing_member",
        "narrow_to_fixed_field",
        "whole_object_replacement",
        "shape_after_branch",
        "membership_tests_keys",
        "guard_optional_lookup",
        "conditional_insert_or_replace",
        "empty_then_insert",
        "empty_nested_collection",
        "replace_with_empty",
        "iterate_total",
        "iterate_key_kinds",
        "iterate_mixed_values",
        "iterate_replace_values",
        "iterate_build_filtered_object",
        "insert_after_iteration",
        "iterate_empty",
        "nested_position",
        "insert_nested_member",
        "list_of_objects",
        "nested_checkpoint_copy",
        "structural_equality",
        "nested_value_parameter_return",
        "market_transaction",
        "literal_and_compound_key_evaluation_order",
        "equality_is_independent_of_insertion_order",
        "factory_shape_typeof",
        "object_guard_released_by_break",
        "parallel_member_swap",
        "traversal_reads_current_member_values",
        "insert_self_captures_previous_value",
        "identity_cast_preserves_shape_and_copies_value",
        "forward_factory_and_grouped_member_targets",
        "computed_replacement_keeps_known_field_types",
    };
    RuntimeErrorSpec[*] runtime_errors = {
        { "review_missing_intermediate_path_fault", "object key does not exist." },
        { "review_wrong_kind_dynamic_contains", "object keys must be int, string, or enum." },
        { "dynamic_fixed_field_mismatch", "value is incompatible with the destination type." },
        { "runtime_field_type_mismatch", "value is incompatible with the destination type." },
        { "missing_computed_key", "object key does not exist." },
        { "reject_missing_bracket_assignment", "object key does not exist." },
        { "duplicate_enum_key", "object key already exists." },
        { "runtime_duplicate_insert", "object key already exists." },
        { "callee_mutates_traversed_object", "cannot structurally modify an object during its for loop." },
        { "dynamic_key_kind_checked", "object keys must be int, string, or enum." },
    };
    CompilerErrorSpec[*] compiler_errors = {
        { "review_compile_enum_alias_duplicate", CHECKER, "duplicate object key." },
        { "review_compile_sibling_initializer", RESOLVER, "failed to resolve identifier `hp`." },
        { "reject_field_shorthand", PARSER, "expected an explicit object field name and initializer." },
        { "duplicate_literal", CHECKER, "duplicate object key." },
        { "inferred_field_mismatch", CHECKER, "assignment type is incompatible with target type `int`." },
        { "explicit_initializer_mismatch", CHECKER, "assignment type is incompatible with target type `int`." },
        { "typed_list_field_mismatch", CHECKER, "assignment type is incompatible with target type `int`." },
        { "known_missing_dot", CHECKER, "object key does not exist." },
        { "invalid_float_key", CHECKER, "object keys must be int, string, or enum." },
        { "known_duplicate_insert", CHECKER, "duplicate object key." },
        { "insert_no_return_value", CHECKER, "function `insert` has no return type." },
        { "reject_missing_dot_assignment", CHECKER, "object key does not exist." },
        { "copy_preserves_field_constraint", CHECKER, "assignment type is incompatible with target type `int`." },
        { "replaced_shape_constraint", CHECKER, "assignment type is incompatible with target type `string`." },
        { "reject_in_expression", PARSER, "use contains() to test membership." },
        { "reject_insert_during_iteration", CHECKER, "cannot structurally modify an object during its for loop." },
        { "nested_type_mismatch", CHECKER, "assignment type is incompatible with target type `int`." },
        { "factory_shape_enforces_type", CHECKER, "assignment type is incompatible with target type `int`." },
        { "pair_rejects_list_source", CHECKER, "a two-variable for loop requires an object." },
        { "replace_during_iteration", CHECKER, "cannot structurally modify an object during its for loop." },
    };
    SuiteResult result = run_suite("objects", &cases, &runtime_errors, &compiler_errors);
    run_object_lifecycle_cases(&result);
    return result;
}

fn void run_object_lifecycle_cases(SuiteResult* result) {
    String path = "test/lang/objects-lifecycle.punk";
    TestSession session;
    defer session.diagnostics.destroy();
    session.diagnostics.file_path = path;
    session.platform.init_headless(&session.diagnostics);
    defer if (session.cart.image != null) session.cart.destroy();
    if (catch err = session.platform.load_cart(&session.cart, path)) {
        session.diagnostics.report();
        result.skipped += 6;
        return;
    }
    defer session.platform.vm.destroy();
    if (catch err = session.platform.vm.initialize_game()) {
        session.diagnostics.report();
        result.skipped += 6;
        return;
    }

    run_object_lifecycle_case(result, &session, "review_global_enum_alias_guard",
        "cannot structurally modify an object during its for loop.");
    run_object_lifecycle_case(result, &session, "review_guard_cleanup");
    run_object_lifecycle_case(result, &session, "review_parallel_type_fault",
        "value is incompatible with the destination type.");
    run_object_lifecycle_case(result, &session, "review_rollback_preserves_source_effects");
    run_object_lifecycle_case(result, &session, "review_parallel_path_fault", "object key does not exist.");
    run_object_lifecycle_case(result, &session, "review_rollback_and_continue");
}

// Inspect storage in the same VM after each error, without restarting the cart.
fn void run_object_lifecycle_case(SuiteResult* result, TestSession* session, String name, String message = "") {
    String test_name = string::tformat("objects/%s", name);
    result.cases_run++;
    fault observed = @catch(session.platform.vm.dispatch_test(test_name));
    bool passed = message.len
        ? observed == punk::VM_ERROR && has_expected_error(&session.diagnostics, VM, message)
        : !observed && !session.diagnostics.has_errors;
    if (!passed) {
        result.failures++;
        session.diagnostics.error(LANG_TEST, {}, string::format(mem, "lifecycle case %s failed.", test_name));
        session.diagnostics.report();
    }
    session.diagnostics.clear();
}
