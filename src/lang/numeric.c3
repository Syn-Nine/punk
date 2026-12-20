module punk;
import std::math;

faultdef NUMERIC_OVERFLOW, NUMERIC_ZERO_DIVISOR, NUMERIC_ZERO_NEGATIVE_POWER;

extern fn double fmod(double x, double y);

const String INTEGER_INTERMEDIATE_OVERFLOW = "integer intermediate is outside the range of signed 64-bit arithmetic.";


//---------------------------------------------------------
fn bool fits_int(long value) @inline {
    return value >= int::min && value <= int::max;
}


//---------------------------------------------------------
fn int? checked_float_to_int(double value) {
    // The adjacent integers are exclusive bounds because the cast truncates.
    if (!(value > -2147483649.0 && value < 2147483648.0)) return NUMERIC_OVERFLOW~;
    return (int)value;
}


//---------------------------------------------------------
fn VmOp? numeric_opcode(TokenKind op) {
    switch (op) {
        case PLUS: return ADD;
        case MINUS: return SUB;
        case STAR: return MUL;
        case SLASH: return DIV;
        case HAT: return POW;
        case PERCENT: return MOD;
        default: return VM_ERROR~;
    }
}


//---------------------------------------------------------
fn long? integer_arithmetic(VmOp op, long lhs, long rhs) {
    switch (op) {
        case ADD: return lhs.overflow_add(rhs) ?? NUMERIC_OVERFLOW~!;
        case SUB: return lhs.overflow_sub(rhs) ?? NUMERIC_OVERFLOW~!;
        case MUL: return lhs.overflow_mul(rhs) ?? NUMERIC_OVERFLOW~!;
        case MOD:
            if (rhs == 0) return NUMERIC_ZERO_DIVISOR~;
            // This remainder is zero even when the corresponding quotient overflows.
            return rhs == -1 ? 0 : lhs % rhs;
        case POW:
            if (rhs < 0) {
                if (lhs == 0) return NUMERIC_ZERO_NEGATIVE_POWER~;
                if (lhs == 1) return 1;
                if (lhs == -1) return rhs % 2 == 0 ? 1 : -1;
                return 0;
            }
            long result = 1;
            while (rhs > 0) {
                if (rhs & 1) result = result.overflow_mul(lhs) ?? NUMERIC_OVERFLOW~!;
                rhs >>= 1;
                if (rhs > 0) lhs = lhs.overflow_mul(lhs) ?? NUMERIC_OVERFLOW~!;
            }
            return result;
        default: return VM_ERROR~;
    }
}


//---------------------------------------------------------
fn double? float_arithmetic(VmOp op, double lhs, double rhs) {
    switch (op) {
        case ADD: return lhs + rhs;
        case SUB: return lhs - rhs;
        case MUL: return lhs * rhs;
        case DIV: return lhs / rhs;
        case POW: return math::pow(lhs, rhs);
        case MOD: return fmod(lhs, rhs);
        default: return VM_ERROR~;
    }
}


//---------------------------------------------------------
// Comparisons keep the established float promotion for ordinary int values.
// A wider integer intermediate has no binary32 storage representation yet.
fn double comparison_float(long value) {
    return fits_int(value) ? (double)(float)value : (double)value;
}


//---------------------------------------------------------
fn int divide_by_positive_constant(int value, int divisor, int shift) @inline {
    return shift < 0 ? value / divisor : (value + (value < 0 ? divisor - 1 : 0)) >> shift;
}

fn bool? compare_integers(VmOp op, long lhs, long rhs) @inline {
    switch (op) {
        case CMP_EQ: return lhs == rhs;
        case CMP_NE: return lhs != rhs;
        case CMP_LT: return lhs < rhs;
        case CMP_LE: return lhs <= rhs;
        case CMP_GT: return lhs > rhs;
        case CMP_GE: return lhs >= rhs;
        default: return VM_ERROR~;
    }
}
