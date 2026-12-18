module punk;
import std::sort;
import std::math;

enum StorageWriteKind {
    REPLACE, INSERT_MEMBER, PUSH, PUSH_FRONT, INSERT_AT, ERASE_AT, POP, SORT, REVERSE, SHUFFLE,
}

struct StorageWrite {
    StorageWriteKind kind;
    VmValue value;
    VmValue index; // List position or object member key.
    TypeId member_type;
}


//---------------------------------------------------------
fn void? Vm.mutate_list(Vm* self, SourceSpan span, VmValue* slot, StorageWrite write) {
    VmList* list = self.require_list(span, *slot)!;
    sz count = list.items.len();
    switch (write.kind) {
        case PUSH:
        case PUSH_FRONT:
        case INSERT_AT:
            int index = write.kind == INSERT_AT ? self.index_int(span, write.index)! : 0;
            if (index < 0 || index > count) {
                self.diagnostics.report_vm_list_error(span,
                    index < 0 ? "negative list index." : "list insertion index is out of bounds.");
                return VM_ERROR~;
            }
            if (count >= int::max) {
                self.diagnostics.report_vm_list_error(span, "list is too large.");
                return VM_ERROR~;
            }
            TypeId child = self.image.value_types[list.type_id].child_id;
            VmValue converted = self.coerce_value(span, write.value, child)!;
            defer (catch err) converted.clear_value();
            list = self.writable_list(span, slot)!;
            if (write.kind == PUSH || index == count) {
                list.items.push(converted);
            } else {
                list.items.insert_at(index, converted);
            }
        case POP:
        case ERASE_AT:
            if (write.kind == POP && !count) {
                self.diagnostics.report_vm_list_error(span, "cannot pop from an empty list.");
                return VM_ERROR~;
            }
            int index = write.kind == POP ? (int)count - 1 : self.index_int(span, write.index)!;
            self.list_element(span, list, index)!;
            list = self.writable_list(span, slot)!;
            list.items[index].clear_value();
            list.items.remove_at(index);
        case SORT:
            self.validate_list_order(span, list)!;
            if (count > 1) {
                list = self.writable_list(span, slot)!;
                sort::mergesort(list.items.array_view(), cmp: &compare_list_items, buffer_allocator: mem);
            }
        case REVERSE:
            if (count > 1) self.writable_list(span, slot)!.items.reverse();
        case SHUFFLE:
            if (count > 1) {
                list = self.writable_list(span, slot)!;
                for (sz i = count - 1; i > 0; i--) {
                    sz j = (sz)self.random_below((ulong)i + 1);
                    VmValue value = list.items[i];
                    list.items[i] = list.items[j];
                    list.items[j] = value;
                }
            }
        default:
            self.diagnostics.report_vm_list_error(span, "invalid list mutation.");
            return VM_ERROR~;
    }
    slot.revision++;
}


//---------------------------------------------------------
fn void? Vm.validate_list_order(Vm* self, SourceSpan span, VmList* list) {
    if (!list.items.len()) return;
    bool strings = list.items[0].kind == STRING;
    foreach (item : list.items) {
        bool compatible = strings ? item.kind == STRING :
            item.kind == INT || (item.kind == FLOAT && !math::is_nan(item.data.fval));
        if (compatible) continue;
        self.diagnostics.report_vm_list_error(span, "list sort requires either all numbers without NaN or all strings.");
        return VM_ERROR~;
    }
}


//---------------------------------------------------------
fn int compare_list_items(VmValue left, VmValue right) {
    if (left.kind == STRING) return left.data.sval.text.compare_to(right.data.sval.text);
    // Preserve integer distinctions even in a mixed int/float list.
    double lhs = left.kind == INT ? (double)left.data.ival : (double)left.data.fval;
    double rhs = right.kind == INT ? (double)right.data.ival : (double)right.data.fval;
    return lhs < rhs ? -1 : (lhs > rhs ? 1 : 0);
}
