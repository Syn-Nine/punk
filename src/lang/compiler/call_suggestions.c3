module punk;

const int MAX_IDENTIFIER_EDIT_DISTANCE = 3;

// Banded Levenshtein distance. Values above the limit need only report a miss.
fn int identifier_edit_distance(String source, String candidate, int limit) {
    if (source == candidate) return 0;
    int miss = limit + 1;
    if (source.len > candidate.len + limit || candidate.len > source.len + limit) return miss;

    const int CENTER = MAX_IDENTIFIER_EDIT_DISTANCE + 1;
    int[2 * CENTER + 1] previous;
    foreach (&value : &previous) *value = miss;
    for (int j = 0; j <= limit && j <= candidate.len; j++) previous[CENTER + j] = j;

    for (sz i = 1; i <= source.len; i++) {
        int[2 * CENTER + 1] current;
        foreach (&value : &current) *value = miss;
        int row_best = miss;
        for (sz j = max(0, i - limit); j <= min(candidate.len, i + limit); j++) {
            sz slot = CENTER + j - i;
            int cost = (int)i;
            if (j > 0) {
                int substitution = previous[slot] + (source[i - 1] != candidate[j - 1] ? 1 : 0);
                cost = min(substitution, min(previous[slot + 1], current[slot - 1]) + 1);
            }
            current[slot] = cost;
            row_best = min(row_best, cost);
        }
        if (row_best > limit) return miss;
        previous = current;
    }
    return min(miss, previous[CENTER + candidate.len - source.len]);
}

fn int identifier_edit_limit(String name) => name.len <= 3 ? 1 : name.len <= 8 ? 2 : MAX_IDENTIFIER_EDIT_DISTANCE;

fn String closest_identifier(String name, String[] candidates) {
    String best;
    int limit = identifier_edit_limit(name);
    foreach (candidate : candidates) {
        if (!candidate.len) continue;
        int distance = identifier_edit_distance(name, candidate, limit);
        if (distance > limit) continue;
        best = candidate;
        if (distance == 0) break;
        limit = distance - 1; // Keep the first candidate at each distance.
    }
    return best;
}

fn SymbolId SymbolTable.closest_symbol(&self, String name, bool callable, bool qualified = false) {
    int best_distance = identifier_edit_limit(name);
    bool best_needs_namespace = true;
    SymbolId closest = SYMBOL_INVALID;
    foreach (index, &symbol : self.symbols) {
        bool is_function = symbol.kind == FUNCTION || symbol.kind == FUNCTION_NATIVE;
        if (is_function != callable) continue;
        String candidate = symbol.name;
        sz separator = qualified ? -1 : candidate.rindex_of_char(':') ?? -1;
        bool needs_namespace = separator >= 0;
        if (needs_namespace) candidate = candidate[separator + 1..];
        int distance = identifier_edit_distance(name, candidate, best_distance);
        if (distance > best_distance) continue;
        // For equal distances prefer a bare spelling, then declaration order.
        if (distance == best_distance && closest != SYMBOL_INVALID &&
            (!best_needs_namespace || needs_namespace)) continue;
        if (self.lookup(symbol.name) != (SymbolId)index) continue;

        closest = (SymbolId)index;
        best_distance = distance;
        best_needs_namespace = needs_namespace;
        if (best_distance == 0 && !best_needs_namespace) break;
    }
    return closest;
}
