// scr_cut_expr (IDE folder Story) — Step 37: the safe expression language shared by cutscenes, dialogue (Step 38) and
// quests (Step 39). Recursive-descent parser -> small node tree, compiled once per string and cached. No GML code is
// ever executed from data: only the operators below and the functions registered with story_expr_register.
//   literals   12  2.5  "text"  'text'  true  false
//   variables  $name            (run-local variables, e.g. $choice; unknown = 0)
//   operators  !  -(unary)  * /  + -  < <= > >=  == !=  &&  ||     (this precedence, parentheses, short-circuit)
//   functions  flag(k) var(k) has_item(id[, n]) level() stat(id) time_hour() quest_state(id) quest_stage(id) quest_ready(id) quest_outcome(id) rep(faction) disguised()
// A parse error logs the context and position, asserts in DEBUG, and the expression evaluates to false.
// Docs: docs/systems/cutscenes.md.

#macro EXPR_MAX_LEN    256
#macro EXPR_MAX_DEPTH  16

enum ExprNode { LIT, VAR, NOT, NEG, BIN, CALL }

/// @function story_expr_init()
/// @description Boot (before cut_init): the cache and the built-in functions.
function story_expr_init() {
    global.__expr = { cache: {}, fns: {}, parses: 0 };
    story_expr_register("flag", 1, 1, function(_a) { return story_flag_get(string(_a[0])); });
    story_expr_register("var", 1, 1, function(_a) { return story_var_get(string(_a[0])); });
    story_expr_register("has_item", 1, 2, function(_a) {
        var _n = (array_length(_a) > 1) ? _a[1] : 1;
        return inv_count_def(inv_backpack(), string(_a[0])) >= _n;
    });
    story_expr_register("level", 0, 0, function(_a) {
        var _h = actor_player_hero();
        return (_h == undefined) ? 1 : stats_level(_h);
    });
    story_expr_register("stat", 1, 1, function(_a) {
        var _h = actor_player_hero();
        var _ix = stats_index(string(_a[0]));
        return (_h == undefined || _ix < 0) ? 0 : stats_val(_h, _ix);
    });
    story_expr_register("time_hour", 0, 0, function(_a) { return clock_hour(); });
    // Step 39: registered here (cutscene conditions compile before quest_init); they run only after boot
    story_expr_register("quest_state", 1, 1, function(_a) { quest__avail_flush(); return quest_state(string(_a[0])); });
    story_expr_register("quest_stage", 1, 1, function(_a) { return quest_stage(string(_a[0])); });
    story_expr_register("quest_ready", 1, 1, function(_a) { return quest_is_ready(string(_a[0])); });
    story_expr_register("quest_outcome", 1, 1, function(_a) { return quest_outcome(string(_a[0])); });
    story_expr_register("rep", 1, 1, function(_a) { return crime_rep_value(string(_a[0])); });     // Step 52: faction standing or town reputation
    story_expr_register("disguised", 0, 0, function(_a) { return stats_disguise_strength() >= 30; });        // Step 52: true at strength >= 30
}

/// @function story_expr_register(name, min_args, max_args, fn)
/// @description Adds a function of the expression language; fn(args_array) returns a number, string or bool. Later steps
///              register their own (Step 38 `trait`, Step 42 `spell_known`, ...). Clears the cache.
function story_expr_register(_name, _min, _max, _fn) {
    global.__expr.fns[$ _name] = { min_n: _min, max_n: _max, fn: _fn };
    global.__expr.cache = {};
}

/// @function story_expr_compile(source)
/// @description Cached parse. No log, no assert (callers decide).
/// @returns {Struct} {ok, node, error, pos (1-based character of the error)}
function story_expr_compile(_src) {
    var _X = global.__expr;
    var _key = "=" + _src;                  // a struct name must not be empty ("" is a legal, bad expression)
    var _c = _X.cache[$ _key];
    if (_c != undefined) return _c;
    _X.parses += 1;
    _c = { ok: false, node: undefined, error: "", pos: 0 };
    if (string_length(_src) > EXPR_MAX_LEN) {
        _c.error = "longer than " + string(EXPR_MAX_LEN) + " characters";
        _c.pos = EXPR_MAX_LEN + 1;
    } else {
        var _P = { src: _src, n: string_length(_src), i: 1, depth: 0, error: "", pos: 0, tk: "", tv: undefined, tp: 1 };
        expr__next(_P);
        var _node = expr__or(_P);
        if (_P.error == "" && _P.tk != "end") expr__fail(_P, "unexpected '" + string(_P.tv) + "'");
        if (_P.error == "") { _c.ok = true; _c.node = _node; }
        else { _c.error = _P.error; _c.pos = _P.pos; }
    }
    _X.cache[$ _key] = _c;
    return _c;
}

/// @function story_expr_eval(source, [vars], [context])
/// @description Evaluates an expression. A parse error logs "<context>: <error> at <pos>", asserts in DEBUG and gives false.
/// @param {String} _src
/// @param {Struct} _vars Run-local variables for $name (optional)
/// @param {String} _ctx Where it came from: file, script, command id
/// @returns {Any}
function story_expr_eval(_src, _vars = undefined, _ctx = "") {
    var _c = story_expr_compile(_src);
    if (!_c.ok) {
        var _msg = ((_ctx == "") ? "expression" : _ctx) + ": '" + _src + "': " + _c.error + " at character " + string(_c.pos);
        log_error("expr", _msg);
        assert_true(false, _msg);
        return false;
    }
    return story_expr_run(_c.node, _vars);
}

/// @function story_expr_test(source, [vars], [context])
/// @returns {Bool} The expression as a condition ("" = true). Never throws: errors count as false (and are logged).
function story_expr_test(_src, _vars = undefined, _ctx = "") {
    if (_src == "") return true;
    try { return story_expr_truth(story_expr_eval(_src, _vars, _ctx)); }
    catch (_ex) { return false; }
}

/// @function story_expr_truth(value)
/// @returns {Bool} 0, "", false and undefined are false
function story_expr_truth(_v) {
    if (is_string(_v)) return _v != "";
    if (_v == undefined) return false;
    return _v != 0;
}

/// @function story_expr_run(node, vars)
/// @returns {Any}
function story_expr_run(_n, _vars) {
    switch (_n.k) {
        case ExprNode.LIT: return _n.v;
        case ExprNode.VAR: {
            var _v = is_struct(_vars) ? _vars[$ _n.v] : undefined;
            return (_v == undefined) ? 0 : _v;
        }
        case ExprNode.NOT: return !story_expr_truth(story_expr_run(_n.a, _vars));
        case ExprNode.NEG: return -expr__num(story_expr_run(_n.a, _vars));
        case ExprNode.CALL: {
            var _args = array_create(array_length(_n.args), 0);
            for (var _i = 0; _i < array_length(_n.args); _i++) _args[_i] = story_expr_run(_n.args[_i], _vars);
            return _n.fn(_args);
        }
    }
    // binary
    var _op = _n.v;
    if (_op == "&&") return story_expr_truth(story_expr_run(_n.a, _vars)) && story_expr_truth(story_expr_run(_n.b, _vars));
    if (_op == "||") return story_expr_truth(story_expr_run(_n.a, _vars)) || story_expr_truth(story_expr_run(_n.b, _vars));
    var _a = story_expr_run(_n.a, _vars), _b = story_expr_run(_n.b, _vars);
    if (_op == "==" || _op == "!=") {
        var _same = (is_string(_a) || is_string(_b)) ? (is_string(_a) && is_string(_b) && _a == _b) : (expr__num(_a) == expr__num(_b));
        return (_op == "==") ? _same : !_same;
    }
    if (_op == "+" && is_string(_a) && is_string(_b)) return _a + _b;
    var _x = expr__num(_a), _y = expr__num(_b);
    switch (_op) {
        case "+": return _x + _y;
        case "-": return _x - _y;
        case "*": return _x * _y;
        case "/":
            if (_y == 0) { log_warn("expr", "division by zero gives 0"); return 0; }
            return _x / _y;
        case "<": return _x < _y;
        case "<=": return _x <= _y;
        case ">": return _x > _y;
        case ">=": return _x >= _y;
    }
    return 0;
}

/// Strings count as 0 in arithmetic.
function expr__num(_v) {
    if (is_bool(_v)) return _v ? 1 : 0;
    return is_numeric(_v) ? _v : 0;
}

// =====================================================================================
// Tokeniser + parser. P.tk = "num" | "str" | "id" | "var" | "op" | "end"
// =====================================================================================

function expr__fail(_P, _msg) {
    if (_P.error == "") { _P.error = _msg; _P.pos = _P.tp; }
    _P.tk = "end";
    _P.i = _P.n + 1;
    return { k: ExprNode.LIT, v: false };
}

/// Character tests use ord(): GML strings are not ordered.
function expr__is_digit(_c) {
    var _o = ord(_c);
    return _o >= 48 && _o <= 57;
}

function expr__is_word(_c) {
    var _o = ord(_c);
    return (_o >= 97 && _o <= 122) || (_o >= 65 && _o <= 90) || (_o >= 48 && _o <= 57) || _o == 95;
}

function expr__word(_P) {
    var _s = "";
    while (_P.i <= _P.n && expr__is_word(string_char_at(_P.src, _P.i))) { _s += string_char_at(_P.src, _P.i); _P.i += 1; }
    return _s;
}

function expr__next(_P) {
    while (_P.i <= _P.n && string_char_at(_P.src, _P.i) == " ") _P.i += 1;
    _P.tp = _P.i;
    if (_P.i > _P.n) { _P.tk = "end"; _P.tv = "end"; return; }
    var _c = string_char_at(_P.src, _P.i);
    if (expr__is_digit(_c)) {
        var _s = "";
        var _dot = false;
        while (_P.i <= _P.n) {
            var _d = string_char_at(_P.src, _P.i);
            if (expr__is_digit(_d)) _s += _d;
            else if (_d == "." && !_dot) { _dot = true; _s += _d; }
            else break;
            _P.i += 1;
        }
        _P.tk = "num"; _P.tv = real(_s);
        return;
    }
    if (_c == "\"" || _c == "'") {
        _P.i += 1;
        var _t = "";
        while (_P.i <= _P.n && string_char_at(_P.src, _P.i) != _c) { _t += string_char_at(_P.src, _P.i); _P.i += 1; }
        if (_P.i > _P.n) { expr__fail(_P, "unterminated string"); return; }
        _P.i += 1;
        _P.tk = "str"; _P.tv = _t;
        return;
    }
    if (_c == "$") {
        _P.i += 1;
        var _vn = expr__word(_P);
        if (_vn == "") { expr__fail(_P, "'$' needs a variable name"); return; }
        _P.tk = "var"; _P.tv = _vn;
        return;
    }
    if (expr__is_word(_c)) { _P.tk = "id"; _P.tv = expr__word(_P); return; }
    var _two = string_copy(_P.src, _P.i, 2);
    if (_two == "&&" || _two == "||" || _two == "==" || _two == "!=" || _two == "<=" || _two == ">=") {
        _P.tk = "op"; _P.tv = _two; _P.i += 2;
        return;
    }
    if (_c == "!" || _c == "<" || _c == ">" || _c == "+" || _c == "-" || _c == "*" || _c == "/" || _c == "(" || _c == ")" || _c == ",") {
        _P.tk = "op"; _P.tv = _c; _P.i += 1;
        return;
    }
    expr__fail(_P, "unknown character '" + _c + "'");
}

function expr__is(_P, _op) {
    return _P.tk == "op" && _P.tv == _op;
}

function expr__bin(_op, _a, _b) {
    return { k: ExprNode.BIN, v: _op, a: _a, b: _b };
}

function expr__or(_P) {
    var _a = expr__and(_P);
    while (expr__is(_P, "||")) { expr__next(_P); _a = expr__bin("||", _a, expr__and(_P)); }
    return _a;
}

function expr__and(_P) {
    var _a = expr__eq(_P);
    while (expr__is(_P, "&&")) { expr__next(_P); _a = expr__bin("&&", _a, expr__eq(_P)); }
    return _a;
}

function expr__eq(_P) {
    var _a = expr__rel(_P);
    while (expr__is(_P, "==") || expr__is(_P, "!=")) { var _op = _P.tv; expr__next(_P); _a = expr__bin(_op, _a, expr__rel(_P)); }
    return _a;
}

function expr__rel(_P) {
    var _a = expr__add(_P);
    while (expr__is(_P, "<") || expr__is(_P, "<=") || expr__is(_P, ">") || expr__is(_P, ">=")) {
        var _op = _P.tv;
        expr__next(_P);
        _a = expr__bin(_op, _a, expr__add(_P));
    }
    return _a;
}

function expr__add(_P) {
    var _a = expr__mul(_P);
    while (expr__is(_P, "+") || expr__is(_P, "-")) { var _op = _P.tv; expr__next(_P); _a = expr__bin(_op, _a, expr__mul(_P)); }
    return _a;
}

function expr__mul(_P) {
    var _a = expr__unary(_P);
    while (expr__is(_P, "*") || expr__is(_P, "/")) { var _op = _P.tv; expr__next(_P); _a = expr__bin(_op, _a, expr__unary(_P)); }
    return _a;
}

/// Every nesting level (parentheses, unary chains, call arguments) passes here: one depth guard.
function expr__unary(_P) {
    _P.depth += 1;
    if (_P.depth > EXPR_MAX_DEPTH) return expr__fail(_P, "nested deeper than " + string(EXPR_MAX_DEPTH));
    var _out;
    if (expr__is(_P, "!")) { expr__next(_P); _out = { k: ExprNode.NOT, a: expr__unary(_P) }; }
    else if (expr__is(_P, "-")) { expr__next(_P); _out = { k: ExprNode.NEG, a: expr__unary(_P) }; }
    else _out = expr__primary(_P);
    _P.depth -= 1;
    return _out;
}

function expr__primary(_P) {
    if (_P.tk == "num" || _P.tk == "str") {
        var _lit = { k: ExprNode.LIT, v: _P.tv };
        expr__next(_P);
        return _lit;
    }
    if (_P.tk == "var") {
        var _var = { k: ExprNode.VAR, v: _P.tv };
        expr__next(_P);
        return _var;
    }
    if (expr__is(_P, "(")) {
        expr__next(_P);
        var _in = expr__or(_P);
        if (!expr__is(_P, ")")) return expr__fail(_P, "missing ')'");
        expr__next(_P);
        return _in;
    }
    if (_P.tk != "id") return expr__fail(_P, (_P.tk == "end") ? "unexpected end" : "unexpected '" + string(_P.tv) + "'");
    var _name = _P.tv;
    if (_name == "true" || _name == "false") {
        expr__next(_P);
        return { k: ExprNode.LIT, v: (_name == "true") };
    }
    var _F = global.__expr.fns[$ _name];
    if (_F == undefined) return expr__fail(_P, "unknown function or word '" + _name + "'");
    var _at = _P.tp;
    expr__next(_P);
    if (!expr__is(_P, "(")) return expr__fail(_P, "'" + _name + "' needs ()");
    expr__next(_P);
    var _args = [];
    if (!expr__is(_P, ")")) {
        while (_P.error == "") {
            array_push(_args, expr__or(_P));
            if (!expr__is(_P, ",")) break;
            expr__next(_P);
        }
    }
    if (!expr__is(_P, ")")) return expr__fail(_P, "missing ')'");
    if (array_length(_args) < _F.min_n || array_length(_args) > _F.max_n) {
        _P.tp = _at;
        return expr__fail(_P, "'" + _name + "' takes " + string(_F.min_n) + ((_F.max_n != _F.min_n) ? ".." + string(_F.max_n) : "") + " argument(s)");
    }
    expr__next(_P);
    return { k: ExprNode.CALL, fn: _F.fn, args: _args };
}
